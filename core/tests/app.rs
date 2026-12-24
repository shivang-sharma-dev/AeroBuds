//! The core as the Mac app uses it: through the C ABI, against simulated Nord Buds 3 Pro.

use std::ffi::{c_char, CStr, CString};

use buds_core::{ffi::*, sim::Sim};
use serde_json::{json, Value};

fn take(p: *mut c_char) -> String {
    let s = unsafe { CStr::from_ptr(p) }.to_str().unwrap().to_string();
    qb_str_free(p);
    s
}

struct App { d: *mut QBDriver, sim: Sim, now: u64, wake: Option<u64>, state: Value, log: Vec<String>, sent: usize, chunk: usize }

impl App {
    fn new(chunk: usize) -> App {
        let mut a = App { d: qb_driver_new(), sim: Sim::default(), now: 1, wake: None, state: Value::Null, log: vec![], sent: 0, chunk };
        a.connect();
        a
    }
    fn connect(&mut self) {
        let (n, s) = (CString::new("OnePlus Nord Buds 3 Pro").unwrap(), CString::new(r#"{"caseLevel":55}"#).unwrap());
        let r = take(qb_driver_connected(self.d, self.now, n.as_ptr(), s.as_ptr()));
        self.apply(r);
        self.settle();
    }
    fn apply(&mut self, r: String) {
        let v: Value = serde_json::from_str(&r).unwrap();
        assert!(v.get("fault").is_none(), "{v}");
        self.wake = v["nextWake"].as_u64();
        if v.get("state").is_some() { self.state = v["state"].clone(); }
        for l in v["log"].as_array().unwrap() { self.log.push(format!("{} {}", l["dir"].as_str().unwrap(), l["text"].as_str().unwrap())); }
        for s in v["send"].as_array().unwrap() {
            self.sent += 1;
            let reply = self.sim.write(&buds_core::driver::unhex(s.as_str().unwrap()));
            for c in reply.chunks(self.chunk) {
                let r = take(qb_driver_on_bytes(self.d, self.now, 1_800_000_000, c.as_ptr(), c.len()));
                self.apply(r);
            }
        }
    }
    /// Runs the clock through every wake that is due within 10 s.
    fn settle(&mut self) {
        let end = self.now + 10_000;
        for _ in 0..500 {
            let Some(w) = self.wake.filter(|w| *w <= end) else { return };
            self.now = self.now.max(w);
            let r = take(qb_driver_tick(self.d, self.now));
            self.apply(r);
        }
        panic!("the driver never went idle");
    }
    fn cmd(&mut self, v: Value) {
        let c = CString::new(v.to_string()).unwrap();
        let r = take(qb_driver_command(self.d, self.now, c.as_ptr()));
        self.apply(r);
        self.settle();
    }
}
impl Drop for App { fn drop(&mut self) { qb_driver_free(self.d); } }

#[test]
fn connects_and_shows_every_row_of_the_nord_buds_3_pro() {
    for chunk in [1024, 7, 1] {
        let a = App::new(chunk);
        let s = &a.state;
        assert_eq!(s["connected"], true);
        assert_eq!(s["model"], "OnePlus Nord Buds 3 Pro");
        assert_eq!(s["left"], json!({ "level": 84, "charging": false, "place": "ear" }));
        assert_eq!(s["box"]["level"], 62);
        assert_eq!(s["noise"]["current"], "ANC-Smart");
        assert_eq!(s["noise"]["modes"].as_array().unwrap().len(), 6);
        for k in ["game", "dual", "wear", "personalAnc", "bass"] {
            assert_eq!(s[k]["shown"], true, "{k}");
            assert!(s[k]["on"].is_boolean(), "{k} is a real boolean");
        }
        assert_eq!(s["bassLevel"], 2);
        assert_eq!(s["eq"]["presets"], json!([{"id":3,"label":"Balanced"},{"id":4,"label":"Serenade"},{"id":5,"label":"Bass"}]));
        assert_eq!(s["gestures"]["rows"].as_array().unwrap().len(), 4);
        assert_eq!(s["firmware"], "118.118.101");
        // These buds cannot manage other devices: no button for it.
        assert_eq!(s["devices"]["manage"], false);
    }
}

#[test]
fn every_noise_mode_takes_and_reads_back() {
    let mut a = App::new(1024);
    for m in ["Off", "Transparency", "ANC-Light", "ANC-Medium", "ANC-Deep", "ANC-Smart"] {
        a.cmd(json!({ "c": "anc", "mode": m }));
        assert_eq!(a.state["noise"]["current"], m);
        assert_eq!(a.state["noise"]["pending"], Value::Null);
    }
}

#[test]
fn a_mode_changed_on_the_bud_shows_after_a_refresh() {
    let mut a = App::new(1024);
    a.sim.anc = 8;
    a.cmd(json!({ "c": "refresh" }));
    assert_eq!(a.state["noise"]["current"], "Transparency");
}

#[test]
fn switches_bass_and_eq() {
    let mut a = App::new(1024);
    a.cmd(json!({ "c": "lowLatency", "on": true }));
    assert_eq!((&a.state["game"]["on"], &a.state["game"]["busy"]), (&json!(true), &json!(false)));
    a.cmd(json!({ "c": "dual", "on": false }));
    assert_eq!(a.state["dual"]["on"], false);
    a.cmd(json!({ "c": "features", "list": [[4, false]] }));
    assert_eq!(a.state["wear"]["on"], false);
    a.cmd(json!({ "c": "bassWave", "on": false }));
    assert_eq!(a.state["bass"]["on"], false);
    a.cmd(json!({ "c": "bassLevel", "level": -4, "band": 0 }));
    assert_eq!((a.state["bassLevel"].as_i64(), a.sim.bass), (Some(-4), -4));
    a.cmd(json!({ "c": "eqBuiltIn", "id": 5 }));
    assert_eq!(a.state["eq"]["current"], 5);
    a.cmd(json!({ "c": "eqCreate", "preset": { "id": 0, "name": "Mine", "freqs": a.state["eq"]["freqs"], "gains": [1,2,3,-1,-2,-6], "tag": [-6, 6] } }));
    let c = a.state["eq"]["custom"][0].clone();
    assert_eq!((&c["name"], &c["gains"], &c["selected"]), (&json!("Mine"), &json!([1,2,3,-1,-2,-6]), &json!(true)));
    a.cmd(json!({ "c": "eqDelete", "preset": c }));
    assert_eq!(a.state["eq"]["custom"], json!([]));
}

#[test]
fn hold_cycle_uses_the_models_own_bits() {
    let mut a = App::new(1024);
    // Slots from models.json: ANC 1, Off 0, Transparency 2. The first app had ANC and Transparency swapped.
    let h = a.state["gestures"]["hold"].clone();
    assert_eq!(h["min"], 2);
    let of = |l: &str| h["choices"].as_array().unwrap().iter().find(|c| c["label"] == l).unwrap().clone();
    assert_eq!((of("ANC")["bit"].as_u64(), of("Off")["bit"].as_u64(), of("Transparency")["bit"].as_u64()), (Some(1), Some(0), Some(2)));
    assert_eq!((&of("ANC")["on"], &of("Off")["on"]), (&json!(true), &json!(false)));
    a.cmd(json!({ "c": "holdCycle", "mask": 0b011 }));
    assert_eq!(a.sim.hold, 0b011);
    // One mode is no cycle, and bit 9 is no mode: neither is sent.
    let before = a.sent;
    a.cmd(json!({ "c": "holdCycle", "mask": 0b010 }));
    a.cmd(json!({ "c": "holdCycle", "mask": 0x203 }));
    assert_eq!((a.sent, a.sim.hold), (before, 0b011));
}

#[test]
fn a_gesture_changes_one_slot_only() {
    let mut a = App::new(1024);
    let before = a.sim.keys.clone();
    a.cmd(json!({ "c": "gesture", "dev": 1, "act": 2, "fn": 1 }));
    let changed: Vec<_> = before.iter().zip(&a.sim.keys).filter(|(x, y)| x != y).collect();
    assert_eq!(changed, [(&[1, 1, 2, 6], &[1, 1, 2, 1])]);
    assert_eq!(a.state["gestures"]["rows"][1]["left"], 1);
}

#[test]
fn reconnects_many_times() {
    let mut a = App::new(64);
    for _ in 0..200 {
        let r = take(qb_driver_disconnected(a.d, a.now));
        a.apply(r);
        assert_eq!(a.state["connected"], false);
        a.connect();
        assert_eq!(a.state["noise"]["current"], "ANC-Smart");
    }
}

/// Random and mutated frames, split at random places: the core must never fault, stall or give invalid JSON.
#[test]
fn survives_garbage() {
    let mut x = 0x9E37_79B9_7F4A_7C15u64;
    let mut rnd = move || { x ^= x << 13; x ^= x >> 7; x ^= x << 17; x };
    let rounds = std::env::var("FUZZ").ok().and_then(|v| v.parse().ok()).unwrap_or(40_000);
    let cmds: Vec<u16> = (0x8100..0x8138).chain(0x8400..0x8436).chain(0x0500..0x051E).chain([0x0204, 0x8200, 0x8205, 0x812F, 0x0204, 0x0204]).collect();
    let mut a = App::new(1024);
    for i in 0..rounds {
        let n = (rnd() % 48) as usize;
        let mut p: Vec<u8> = (0..n).map(|_| if rnd() % 3 == 0 { rnd() as u8 } else { (rnd() % 8) as u8 }).collect();
        if rnd() % 2 == 0 && n > 0 { p[0] = 0; }
        let mut f = buds_core::types::build_packet(cmds[(rnd() % cmds.len() as u64) as usize], rnd() as u8, &p);
        match rnd() % 8 { 0 => { let k = rnd() as usize % f.len(); f[k] = rnd() as u8; } 1 => { let k = rnd() as usize % f.len(); f.truncate(k); } _ => {} }
        a.now += rnd() % 400;
        for c in f.chunks(1 + (rnd() % 20) as usize) {
            let v: Value = serde_json::from_str(&take(qb_driver_on_bytes(a.d, a.now, 1, c.as_ptr(), c.len()))).unwrap();
            assert!(v.get("fault").is_none(), "round {i}: {v}\nframe {f:02X?}");
        }
        let v: Value = serde_json::from_str(&take(qb_driver_tick(a.d, a.now))).unwrap();
        assert!(v.get("fault").is_none(), "round {i}: {v}");
        if i % 2000 == 1999 { let _ = take(qb_driver_disconnected(a.d, a.now)); a.sim = Sim::default(); a.connect(); }
    }
}

#[test]
fn bad_input_from_the_shell_is_harmless() {
    let a = App::new(1024);
    for c in ["", "{", "null", "[]", r#"{"c":"nope"}"#, r#"{"c":"anc","mode":"Bogus"}"#, r#"{"c":"gesture"}"#, r#"{"c":"holdCycle","mask":-1}"#] {
        let c = CString::new(c).unwrap();
        let v: Value = serde_json::from_str(&take(qb_driver_command(a.d, a.now, c.as_ptr()))).unwrap();
        assert!(v.get("fault").is_none());
    }
    assert!(qb_driver_tick(std::ptr::null_mut(), 0) as usize != 0);
}

/// Writes a sample for the app's self test: `STATE_OUT=... cargo test sample_state`.
#[test]
fn sample_state() {
    if let Ok(p) = std::env::var("STATE_OUT") { std::fs::write(p, serde_json::to_string_pretty(&App::new(1024).state).unwrap()).unwrap(); }
}
