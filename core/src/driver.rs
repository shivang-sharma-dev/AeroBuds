//! What every brand driver shares: the effects it gives the shell, and [`BudsDriver`], the interface the shells use.
//! A shell holds one driver for each brand and gives each link to the driver of its brand (docs/CORE-API.md).

use std::any::Any;

use serde_json::{json, Value};

use crate::model::Common;
use crate::types::HearingEv;

/// What the shell does for the driver, in order.
pub enum Effect {
    /// Write these bytes to the socket.
    Send(Vec<u8>),
    /// One packet log line: "TX", "RX", "DISCARDED RX" or "NOTE" (words only, no bytes).
    Log { dir: &'static str, bytes: Vec<u8>, human: Option<String> },
    /// The state changed: show it.
    State,
    /// A hearing profile reply or push, for the hearing page (OPPO).
    Hearing(HearingEv),
    /// Store this setting (`Value::Null` removes it).
    Save(&'static str, Value),
    /// The init sequence is done.
    Ready,
    /// Find phone (realme, model flag `findPhone`): true rings the phone, false stops it.
    FindPhone(bool),
    /// The all-zero wear push came: the lid closes and the link drops next. The shell does not reconnect then.
    LidClose,
    /// The link gave no case level, or 0: the shell can read one outside the link ([`BudsDriver::case_stand_in`]).
    CaseUnknown,
    /// Fall detection (switch `16` on): a wear report set the fall flag. The shell tells the user.
    Fallen,
    /// A bud gesture fired (OPPO push `0x0204 F1`): the side (1 left, 2 right), the gesture as the buds report it
    /// (0 single, 2 double, 3 triple, 4 hold, 7 and 8 slide) and the function it ran. The Android app uses it to
    /// tell which gesture sent the voice assistant command ("Open app").
    Gesture { side: u8, act: u8, func: u8 },
    /// The buds sent no byte within [`SILENT_AFTER_MS`] of the link opening: the service has no protocol behind it.
    /// The shell ends the link and tries another service. Once for each link.
    Silent,
}

/// How long a new link may stay without any byte from the buds. The buds answer the first frame in under a second.
pub const SILENT_AFTER_MS: u64 = 8000;

/// The brands that have a driver.
#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
pub enum Brand {
    /// OPPO, OnePlus and realme: `oppo::driver`.
    Oppo,
}

/// The OPPO control services. 079A first: the one Buds 4 answers. 1107 for other models.
pub const OPPO_SERVICES: [u128; 2] = [0x0000079A_D102_11E1_9B23_00025B00A5A5, 0x00001107_D102_11E1_9B23_00025B00A5A5];

/// Plain SPP: the OPPO fallback for some realme buds (issue #49).
pub const PLAIN_SPP: u128 = 0x00001101_0000_1000_8000_00805F9B34FB;

impl Brand {
    /// Every brand supported in Aero Buds.
    pub const ALL: [Brand; 1] = [Brand::Oppo];

    /// A new driver for this brand. The OPPO driver starts with the default settings.
    pub fn driver(self) -> Box<dyn BudsDriver> {
        match self {
            Brand::Oppo => Box::new(Watched::new(crate::oppo::driver::Driver::new(Default::default()))),
        }
    }

    /// The brand's name in the shells and in JSON.
    pub fn id(self) -> &'static str {
        match self {
            Brand::Oppo => "oppo",
        }
    }

    /// The brand with this id.
    pub fn from_id(id: &str) -> Option<Brand> {
        Self::ALL.into_iter().find(|b| b.id() == id)
    }

    /// This brand's control services in the system's cached service list.
    fn owns(self, u: u128) -> bool {
        match self {
            Brand::Oppo => OPPO_SERVICES.contains(&u),
        }
    }

    /// A name that only this brand's buds have.
    fn named(self, _name: &str) -> bool {
        false
    }

    /// The brand of buds from the services the system lists for them and their name.
    pub fn detect(services: &[u128], name: &str) -> Option<Brand> {
        Self::ALL.into_iter().find(|b| services.iter().any(|&u| b.owns(u)) || b.named(name))
    }

    /// The services a connect tries, in order, from the ones the buds list (`offered`, empty when unknown).
    pub fn services(self, offered: &[u128]) -> Vec<u128> {
        match self {
            Brand::Oppo => {
                let plain_only = !offered.is_empty() && !offered.iter().any(|u| OPPO_SERVICES.contains(u));
                OPPO_SERVICES.into_iter().chain(plain_only.then_some(PLAIN_SPP)).collect()
            }
        }
    }
}

/// A driver with a silent-link watch: it gives [`Effect::Silent`] when no byte arrives within [`SILENT_AFTER_MS`]
/// after `connected`. One watch for every brand; the drivers do not know it. `as_any_mut` gives the inner driver.
pub struct Watched<D: BudsDriver> {
    inner: D,
    /// The time the link is silent, until the first byte arrives.
    deadline: Option<u64>,
}

impl<D: BudsDriver> Watched<D> {
    pub fn new(inner: D) -> Self { Watched { inner, deadline: None } }

    fn watch(&mut self, now: u64, mut out: Vec<Effect>) -> Vec<Effect> {
        if self.deadline.is_some_and(|d| now >= d) {
            self.deadline = None;
            out.push(Effect::Log { dir: "NOTE", bytes: Vec::new(),
                human: Some(format!("No byte from the buds in {} s: the link is silent", SILENT_AFTER_MS / 1000)) });
            out.push(Effect::Silent);
        }
        out
    }
}

impl<D: BudsDriver + 'static> BudsDriver for Watched<D> {
    fn brand(&self) -> Brand { self.inner.brand() }
    fn connected(&mut self, now: u64, name: String) -> Vec<Effect> {
        self.deadline = Some(now + SILENT_AFTER_MS);
        self.inner.connected(now, name)
    }
    fn on_bytes(&mut self, now: u64, unix: u32, data: &[u8]) -> Vec<Effect> {
        if !data.is_empty() { self.deadline = None; }
        self.inner.on_bytes(now, unix, data)
    }
    fn command(&mut self, now: u64, cmd: &Value) -> Option<Vec<Effect>> { self.inner.command(now, cmd) }
    fn tick(&mut self, now: u64) -> Vec<Effect> {
        let out = self.inner.tick(now);
        self.watch(now, out)
    }
    fn disconnected(&mut self, now: u64) -> Vec<Effect> {
        self.deadline = None;
        self.inner.disconnected(now)
    }
    fn next_wake(&self) -> Option<u64> { [self.inner.next_wake(), self.deadline].into_iter().flatten().min() }
    fn common(&self) -> Common { self.inner.common() }
    fn app_state(&self) -> Value { self.inner.app_state() }
    fn case_stand_in(&mut self, now: u64, level: u8, charging: bool) -> Vec<Effect> { self.inner.case_stand_in(now, level, charging) }
    fn as_any_mut(&mut self) -> &mut dyn Any { self.inner.as_any_mut() }
}

/// A UUID as text: "0000079A-D102-11E1-9B23-00025B00A5A5", any case, dashes optional.
pub fn parse_uuid(t: &str) -> Option<u128> {
    let hex: String = t.chars().filter(|c| *c != '-').collect();
    if hex.len() != 32 { return None; }
    u128::from_str_radix(&hex, 16).ok()
}

/// A UUID as Android and Windows write it: upper case with dashes.
pub fn uuid_text(u: u128) -> String {
    let h = format!("{u:032X}");
    format!("{}-{}-{}-{}-{}", &h[..8], &h[8..12], &h[12..16], &h[16..20], &h[20..])
}

/// One brand's driver, as the shells use it. A driver does no I/O and never reads a clock or a file.
/// Every input returns the effects for the shell, in order.
pub trait BudsDriver: Send {
    fn brand(&self) -> Brand;
    /// The shell opened the link to buds named `name`. The init sequence starts.
    fn connected(&mut self, now: u64, name: String) -> Vec<Effect>;
    /// Bytes from the socket. `unix`: the wall clock in seconds, for the drivers that send it.
    fn on_bytes(&mut self, now: u64, unix: u32, data: &[u8]) -> Vec<Effect>;
    /// A UI command as JSON (`{"c": <name>, ...}`). None: the brand has no such command, or a field is missing.
    fn command(&mut self, now: u64, cmd: &Value) -> Option<Vec<Effect>>;
    /// The clock. The shell calls it at [`next_wake`](Self::next_wake) or sooner.
    fn tick(&mut self, now: u64) -> Vec<Effect>;
    /// The link is gone.
    fn disconnected(&mut self, now: u64) -> Vec<Effect>;
    /// The time of the next [`tick`](Self::tick); None: no tick is due.
    fn next_wake(&self) -> Option<u64>;
    /// The brand-neutral state.
    fn common(&self) -> Common;
    /// The state as the Android app reads it (`RustDriver.kt`): the shared keys and the brand's own keys.
    fn app_state(&self) -> Value;
    /// A case level the phone read outside the link (the BLE advertisement). Only a driver that asks for one
    /// ([`Effect::CaseUnknown`]) uses it.
    fn case_stand_in(&mut self, _now: u64, _level: u8, _charging: bool) -> Vec<Effect> { Vec::new() }
    /// The concrete driver, for the brand's own settings.
    fn as_any_mut(&mut self) -> &mut dyn Any;
}

pub fn hex(b: &[u8]) -> String { b.iter().map(|x| format!("{x:02X}")).collect() }

pub fn unhex(t: &str) -> Vec<u8> {
    let t: Vec<u8> = t.bytes().filter(u8::is_ascii_hexdigit).collect();
    t.chunks_exact(2).filter_map(|c| u8::from_str_radix(std::str::from_utf8(c).ok()?, 16).ok()).collect()
}

fn floats(v: &[f32]) -> Vec<Value> { v.iter().map(|&f| json!(f)).collect() }

/// The effects as a JSON array, in order. `send` and `log` carry hex bytes.
pub fn effects_json(effects: Vec<Effect>) -> String {
    let list: Vec<Value> = effects.into_iter().map(|e| match e {
        Effect::Send(p) => json!({ "send": hex(&p) }),
        Effect::Log { dir, bytes, human } => json!({ "log": dir, "hex": hex(&bytes), "human": human }),
        Effect::State => json!({ "state": true }),
        Effect::Save(k, v) => json!({ "save": k, "value": v }),
        Effect::Ready => json!({ "ready": true }),
        Effect::FindPhone(on) => json!({ "findPhone": on }),
        Effect::LidClose => json!({ "lidClose": true }),
        Effect::CaseUnknown => json!({ "caseUnknown": true }),
        Effect::Fallen => json!({ "fallen": true }),
        Effect::Silent => json!({ "silent": true }),
        Effect::Gesture { side, act, func } => json!({ "gesture": { "side": side, "act": act, "func": func } }),
        Effect::Hearing(h) => json!({ "hearing": match h {
            HearingEv::Status(kind, st) => json!({ "t": "status", "kind": kind, "status": st }),
            HearingEv::Refused(st) => json!({ "t": "refused", "status": st }),
            HearingEv::EarScan(uid, d) => json!({ "t": "earScan", "uid": uid, "hex": hex(&d) }),
            HearingEv::Filter(uid, en, c) => json!({ "t": "filter", "uid": uid, "enhance": en,
                "curves": c.map(|(fs, l, r)| json!({ "fs": fs, "left": floats(&l), "right": floats(&r) })) }),
            HearingEv::ScanCurves(uid, (fs, l, r)) => json!({ "t": "scanCurves", "uid": uid, "fs": fs, "left": floats(&l), "right": floats(&r) }),
            HearingEv::Active(uid, name, v) => json!({ "t": "active", "uid": uid, "name": name, "values": v }),
            HearingEv::ActiveScan(uid, d) => json!({ "t": "activeScan", "uid": uid, "hex": hex(&d) }),
        } }),
    }).collect();
    Value::Array(list).to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn brand_from_services_and_name() {
        assert_eq!(Brand::detect(&[OPPO_SERVICES[0]], "OnePlus Buds 4"), Some(Brand::Oppo));
        assert_eq!(Brand::detect(&[PLAIN_SPP], "realme Buds T100"), None);
        assert_eq!(Brand::from_id("oppo"), Some(Brand::Oppo));
        assert_eq!(Brand::from_id("sony"), None);
    }

    #[test]
    fn services_of_a_connect() {
        assert_eq!(Brand::Oppo.services(&[]), OPPO_SERVICES.to_vec());
        assert_eq!(Brand::Oppo.services(&[OPPO_SERVICES[1]]), OPPO_SERVICES.to_vec());
        assert_eq!(Brand::Oppo.services(&[PLAIN_SPP]), vec![OPPO_SERVICES[0], OPPO_SERVICES[1], PLAIN_SPP]);
    }

    fn silent(e: &[Effect]) -> usize { e.iter().filter(|e| matches!(e, Effect::Silent)).count() }

    #[test]
    fn a_silent_link_is_reported_once() {
        let mut d = Brand::Oppo.driver();
        d.connected(100, "X".into());
        assert!(d.next_wake().is_some_and(|t| t <= 100 + SILENT_AFTER_MS));
        assert_eq!(silent(&d.tick(100 + SILENT_AFTER_MS - 1)), 0);
        assert_eq!(silent(&d.tick(100 + SILENT_AFTER_MS)), 1);
        assert_eq!(silent(&d.tick(100 + SILENT_AFTER_MS + 500)), 0);
    }

    #[test]
    fn a_byte_from_the_buds_ends_the_watch() {
        let mut d = Brand::Oppo.driver();
        d.connected(0, "X".into());
        d.on_bytes(1000, 0, &[0xAA]);
        assert_eq!(silent(&d.tick(SILENT_AFTER_MS + 1)), 0);
    }

    #[test]
    fn a_new_link_restarts_the_watch_and_a_drop_clears_it() {
        let mut d = Brand::Oppo.driver();
        d.connected(0, "X".into());
        d.disconnected(10);
        assert_eq!(silent(&d.tick(SILENT_AFTER_MS + 1)), 0);
        d.connected(20_000, "X".into());
        assert_eq!(silent(&d.tick(20_000 + SILENT_AFTER_MS)), 1);
    }

    #[test]
    fn the_watch_keeps_the_inner_driver_reachable() {
        let mut d = Brand::Oppo.driver();
        assert!(d.as_any_mut().downcast_mut::<crate::oppo::driver::Driver>().is_some());
    }

    #[test]
    fn uuid_text_round_trip() {
        assert_eq!(uuid_text(OPPO_SERVICES[0]), "0000079A-D102-11E1-9B23-00025B00A5A5");
        assert_eq!(parse_uuid(&uuid_text(PLAIN_SPP)), Some(PLAIN_SPP));
        assert_eq!(parse_uuid("xyz"), None);
    }

    #[test]
    fn effects_carry_hex_frames() {
        let t = effects_json(vec![Effect::Send(vec![0xAA, 0x07]), Effect::Ready]);
        assert_eq!(t, r#"[{"send":"AA07"},{"ready":true}]"#);
    }
}
