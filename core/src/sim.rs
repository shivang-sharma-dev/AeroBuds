//! Simulated OnePlus Nord Buds 3 Pro: answers the frames the driver sends, with the command bitmap and switch list of a
//! real capture (report 50 in `testdata/row_fixtures.json`). For the tests, and the app's `--demo` and `--selftest`.
//! It copies the formats this project knows. It cannot show what real firmware does beyond them.

use std::collections::BTreeMap;

use crate::protocol::Framer;
use crate::types::{build_packet, cmd_of, payload_of, seq_of, Preset, EQ_CREATE, EQ_DELETE};

const COMMANDS: &str = "0100 0101 0102 0103 0104 0105 0106 0107 0108 0109 010B 010C 010D 010F 0112 0114 0118 011A 011C 011E \
011F 0121 0122 0124 0125 0127 0205 0400 0401 0402 0403 0404 0405 0406 0408 040B 040D 040F 0411 0412 0413 0415 0416 0417 0418 \
041B 041C 041D 041F 0420 0F00 0F03 0F04 EF02";

pub struct Sim {
    framer: Framer,
    pub switches: BTreeMap<u8, u8>,
    /// The mode as the buds report it (not the bit that sets it).
    pub anc: u8,
    pub hold: u32,
    pub eq: u8,
    pub custom: Vec<Preset>,
    pub bass: i8,
    pub keys: Vec<[u8; 4]>,
    pub finding: bool,
}

impl Default for Sim {
    fn default() -> Self {
        Sim {
            framer: Framer::default(),
            switches: BTreeMap::from([(0x04, 1), (0x0B, 0), (0x0C, 1), (0x11, 1), (0x18, 0), (0x06, 0), (0x1B, 0), (0x1D, 1)]),
            anc: 7, hold: 0b110, eq: 3, custom: vec![], bass: 2,
            keys: vec![[1, 1, 1, 1], [1, 1, 2, 6], [1, 1, 3, 5], [1, 1, 4, 8], [1, 1, 6, 0],
                [2, 1, 1, 1], [2, 1, 2, 6], [2, 1, 3, 3], [2, 1, 4, 8], [2, 1, 6, 0], [4, 6, 2, 0x1D], [4, 6, 6, 0x1C]],
            finding: false,
        }
    }
}

fn bitmap() -> Vec<u8> {
    let has: Vec<u16> = COMMANDS.split_whitespace().filter_map(|h| u16::from_str_radix(h, 16).ok()).collect();
    let mut out = vec![0u8; 10];
    for (bit, cmds) in crate::msg::BITS.iter().enumerate() {
        if !cmds.is_empty() && cmds.iter().all(|c| has.contains(c)) { out[1 + bit / 8] |= 1 << (bit % 8); }
    }
    out
}

impl Sim {
    /// Bytes the app wrote; the bytes the buds send back.
    pub fn write(&mut self, data: &[u8]) -> Vec<u8> {
        self.framer.push(data).iter().flat_map(|f| {
            let (cmd, seq, p) = (cmd_of(f), seq_of(f), payload_of(f).to_vec());
            let mut out = self.reply(cmd, &p).map_or(vec![], |r| build_packet(cmd | 0x8000, seq, &r));
            // Game mode is confirmed by a push.
            if let (0x0403, [6, v]) = (cmd, &p[..]) { out.extend(build_packet(0x0204, 0, &[5, *v])); }
            out
        }).collect()
    }

    fn reply(&mut self, cmd: u16, p: &[u8]) -> Option<Vec<u8>> {
        Some(match cmd {
            0x0100 => bitmap(),
            0x0103 => vec![0, 0x14, 0x44, 0x06],
            0x0200 => vec![0, 2, 2, 1],
            0x0105 => [&[0, 3][..], b"1,2,118,2,2,118,3,2,101"].concat(),
            0x0106 => vec![0, 3, 1, 84, 2, 79, 3, 62],
            0x0109 => vec![0, 3, 1, 3, 2, 3, 3, 4],
            0x010C => match p {
                [1, ..] => vec![0, 1, 1, (1u16 << self.anc) as u8, ((1u16 << self.anc) >> 8) as u8],
                [2, t, ..] => vec![0, 2, *t, self.hold as u8],
                _ => vec![0, 4, 1, 1 << 5],
            },
            0x010D => {
                let on: Vec<u8> = p.iter().skip(1).filter_map(|id| self.switches.get(id).map(|v| [*id, *v])).flatten().collect();
                [&[0, (on.len() / 2) as u8][..], &on].concat()
            }
            0x0108 => [&[0, self.keys.len() as u8][..], &self.keys.concat()].concat(),
            0x010F => vec![0, self.eq],
            0x0122 => {
                let mut out = vec![0, self.custom.len() as u8];
                for c in &self.custom {
                    out.extend([(c.id == self.eq) as u8, c.tag[0], c.tag[1], c.id, c.name.len() as u8]);
                    out.extend(c.name.as_bytes());
                    out.push(c.freqs.len() as u8);
                    for (f, g) in c.freqs.iter().zip(&c.gains) { out.extend(f.to_le_bytes()); out.push(*g as u8); }
                }
                out
            }
            0x0124 => vec![0, 0xFB, 5, self.bass as u8],
            0x0114 => vec![0, 2],
            0x0112 => {
                let dev = |last: u8, state: u8, flags: u8, name: &str| [&[last, 0x55, 0x44, 0x33, 0x22, 0x11, 0, state, flags, name.len() as u8][..], name.as_bytes()].concat();
                [vec![0, 2], dev(1, 2, 1, "MacBook Air"), dev(2, 2, 0, "Phone")].concat()
            }
            0x0403 => { if let [id, v] = p { self.switches.insert(*id, *v); } vec![0] }
            0x0404 => {
                match p {
                    // Off and Transparency are set with one bit and reported with another.
                    [1, 1, bits @ ..] => {
                        let bit = bits.iter().rev().fold(0u32, |v, &b| v << 8 | b as u32).trailing_zeros() as u8;
                        self.anc = match bit { 0 => 3, 2 => 8, b => b.min(15) };
                    }
                    [2, _, m, ..] => self.hold = *m as u32,
                    _ => {}
                }
                vec![0]
            }
            0x0406 => { self.eq = *p.first()?; vec![0] }
            0x041B => { self.bass = *p.get(2)? as i8; vec![0] }
            0x0418 => {
                let (action, id, n) = (*p.first()?, *p.get(3)?, *p.get(4)? as usize);
                let bands = p.get(6 + n..).unwrap_or(&[]);
                let mut c = Preset { id, name: String::from_utf8_lossy(p.get(5..5 + n)?).into_owned(), tag: [p[1], p[2]], selected: true,
                    freqs: bands.chunks_exact(3).map(|b| u16::from_le_bytes([b[0], b[1]])).collect(),
                    gains: bands.chunks_exact(3).map(|b| b[2] as i8).collect() };
                match action {
                    EQ_CREATE => { c.id = (100..).find(|i| !self.custom.iter().any(|x| x.id == *i))?; self.eq = c.id; self.custom.push(c); }
                    EQ_DELETE => { self.custom.retain(|x| x.id != id); if self.eq == id { self.eq = 3; } }
                    _ => { self.eq = id; if let Some(x) = self.custom.iter_mut().find(|x| x.id == id) { *x = c; } }
                }
                vec![0]
            }
            0x0401 => { self.keys = p.get(1..)?.chunks_exact(4).map(|c| [c[0], c[1], c[2], c[3]]).collect(); vec![0] }
            0x0400 => { self.finding = p.first() == Some(&1); vec![0] }
            c if c & 0xFF00 == 0x0400 => vec![0],
            _ => return None,
        })
    }
}
