//! What the Mac app shows, as one flat JSON object. Every rule about rows, options and labels lives here, where the
//! tests can reach it: the Swift side only draws. Switch values are real JSON booleans.
//!
//! The gesture `fn` bytes and option bits are measured (QuickBuds `gesture_logic.rs`, OPPO-PROTOCOL.md section 15).
//! Never derive new ones.

use serde_json::{json, Value};

use crate::driver::Effect;
use crate::feature_sync::ToastKind;
use crate::oppo::driver::{Cmd, Driver, Notice, Snapshot, Status};
use crate::oppo::types::{eq_builtins, eq_max_custom, eq_model_freqs, feature_name, FEATURE_BASSWAVE, FEATURE_DUAL, FEATURE_PERSONAL_NOISE};
use crate::profile::Profile;

const FEATURE_WEAR: u8 = 0x04;
/// The noise cycle on a held bud.
const FN_NOISE: u8 = 0x08;
const ACT_HOLD: u8 = 4;

/// (title, `act`, the model's gesture ids for this row).
const GESTURES: [(&str, u8, &[i64]); 6] = [
    ("Single tap", 1, &[1, 16]),
    ("Double tap", 2, &[2, 17]),
    ("Triple tap", 3, &[3, 18]),
    ("Slide", 5, &[5]),
    ("Press and hold", ACT_HOLD, &[4]),
    ("Extra-long hold", 6, &[6]),
];
/// The gesture ids of the hold's noise cycle.
const HOLD_CYCLE: [i64; 3] = [11, 20, 27];

/// (label, `fn`, option bit), in the vendor app's order.
const ACTIONS: [(&str, u8, i64); 11] = [
    ("None", 0x00, 512),
    ("Play / pause", 0x01, 4),
    ("Previous track", 0x05, 32),
    ("Next track", 0x06, 64),
    ("Voice assistant", 0x03, 1),
    ("Volume up", 0x0B, 8),
    ("Volume down", 0x0C, 16),
    ("Volume", 0x07, 1024),
    ("Change track", 0x0A, 2048),
    ("Switch device", 0x0D, 4096),
    ("Game mode", 0x11, 8192),
];

/// (gesture, what it does, model id) while on a call.
const CALLS: [(&str, &str, i64); 4] = [
    ("Single tap", "Answer / end", 32),
    ("Double tap", "Answer / end", 29),
    ("Double tap", "Decline", 33),
    ("Long hold", "Decline", 31),
];

fn mode_label(m: &str) -> &str {
    match m {
        "ANC-Light" => "Light",
        "ANC-Medium" => "Medium",
        "ANC-Deep" => "Deep",
        "ANC-Smart" => "Smart",
        other => other,
    }
}

fn eq_label(key: &str) -> String {
    match key {
        "eq_nature_balance" => return "Balanced".into(),
        "eq_clear_vocals" => return "Serenade".into(),
        _ => {}
    }
    let words = key.trim_start_matches("eq_").replace('_', " ");
    let mut c = words.chars();
    c.next().map_or(String::new(), |f| f.to_uppercase().collect::<String>() + c.as_str())
}

fn switch(s: &Snapshot, id: u8) -> bool { s.features.iter().any(|&(i, v)| i == id && v == 1) }

fn mac(m: &[u8; 6]) -> String { m.iter().map(|b| format!("{b:02X}")).collect::<Vec<_>>().join(":") }

/// The hold cycle's choices: the model's top-level noise modes, each with its bit in the mask (the mode's `slot`).
fn hold_choices(p: &Profile) -> Vec<(&'static str, u8)> {
    let mut out: Vec<(&'static str, u8)> = Vec::new();
    for m in p.anc_modes().into_iter().flatten() {
        if m["decideByEarDevice"].as_bool().unwrap_or(false) { continue; }
        let (Some(mode), Some(slot)) = (m["mode"].as_i64(), m["slot"].as_u64().filter(|&s| s < 32)) else { continue };
        let label = match mode { 1 => "Off", 2 => "Transparency", 3 => "ANC low", 4 => "ANC high", 5 | 7 | 8 => "ANC", 10 => "Adaptive", _ => continue };
        if !out.iter().any(|x| x.0 == label) { out.push((label, slot as u8)); }
    }
    out
}

/// The hold cycle, for models where one cycle serves both buds.
fn hold_type(p: &Profile) -> Option<u8> { p.hold_types().first().copied().filter(|_| p.hold_types().len() == 1) }

fn hold_min(p: &Profile) -> u32 {
    p.gestures().into_iter().flatten()
        .find(|g| g["gesture"].as_i64().is_some_and(|a| HOLD_CYCLE.contains(&a)))
        .and_then(|g| g["minSelected"].as_u64()).filter(|&n| n > 0)
        .map_or(if p.brand() == "OnePlus" || p.hold_mask() != 0 { 2 } else { 1 }, |n| n as u32)
}

/// What gesture `act` does on bud `dev`. None: not read, or not a slot these buds have.
fn bound(s: &Snapshot, dev: u8, act: u8) -> Option<u8> {
    s.keyfn.as_ref()?.iter().find(|e| e[0] == dev && e[2] == act && e[1] != crate::types::BUTTON_ON_CALL).map(|e| e[3])
}

fn gestures(s: &Snapshot, p: &Profile) -> Value {
    let spec: Vec<&Value> = p.gestures().into_iter().flatten().collect();
    let find = |ids: &[i64]| spec.iter().find(|g| g["gesture"].as_i64().is_some_and(|a| ids.contains(&a))).copied();
    let fn_of = |fun: u8| match fun { 0x05 if p.old_track_bytes() => 0x04, 0x06 if p.old_track_bytes() => 0x05, f => f };
    let rows: Vec<Value> = GESTURES.iter().filter_map(|&(title, act, ids)| {
        let mask = find(ids)?["options"].as_i64().unwrap_or(0);
        let mut options: Vec<(u8, String)> = ACTIONS.iter().filter(|a| mask & a.2 != 0).map(|a| (fn_of(a.1), a.0.to_string())).collect();
        if options.is_empty() { return None; }
        let (l, r) = (bound(s, 1, act), bound(s, 2, act));
        // A binding the model's list lacks still shows, so a picker always has its current value.
        for f in [l, r].into_iter().flatten() {
            if !options.iter().any(|o| o.0 == f) {
                let name = if f == FN_NOISE { "Noise control".into() }
                    else { ACTIONS.iter().find(|a| fn_of(a.1) == f).map_or(format!("Other ({f:02X})"), |a| a.0.to_string()) };
                options.push((f, name));
            }
        }
        Some(json!({ "act": act, "title": title, "left": l, "right": r,
            "options": options.into_iter().map(|(f, label)| json!({ "fn": f, "label": label })).collect::<Vec<_>>() }))
    }).collect();
    let hold = (|| {
        find(&HOLD_CYCLE)?;
        let t = hold_type(p)?;
        let mask = s.hold_masks.iter().find(|x| x.0 == t)?.1;
        let choices = hold_choices(p);
        if choices.is_empty() { return None; }
        let active = [1, 2].iter().any(|&d| bound(s, d, ACT_HOLD) == Some(FN_NOISE));
        Some(json!({ "min": hold_min(p), "active": active,
            "choices": choices.iter().map(|&(label, bit)| json!({ "bit": bit, "label": label, "on": mask >> bit & 1 == 1 })).collect::<Vec<_>>() }))
    })();
    let calls: Vec<Value> = CALLS.iter()
        .filter(|c| p.call_gestures().into_iter().flatten().any(|g| g["gesture"].as_i64() == Some(c.2)))
        .map(|c| json!({ "gesture": c.0, "action": c.1 })).collect();
    json!({ "read": s.keyfn.is_some(), "rows": rows, "hold": hold, "calls": calls })
}

fn notice_text(n: &Notice) -> String {
    let name = match n.key {
        0x06 | 0x28 => "Game mode",
        FEATURE_WEAR => "Wear detection",
        FEATURE_DUAL => "Dual connection",
        FEATURE_BASSWAVE => "BassWave",
        FEATURE_PERSONAL_NOISE => "Personalized ANC",
        k => feature_name(k).unwrap_or("That setting"),
    };
    let what = match n.kind {
        ToastKind::RefusedMissing => "isn't supported by these earbuds",
        ToastKind::RefusedNow => "can't be changed right now",
        ToastKind::NotChanged => "didn't change",
        ToastKind::NoAnswer => "didn't get an answer from the earbuds",
    };
    format!("{name} {what}.")
}

/// The whole state for the Mac app.
pub fn state(d: &Driver) -> Value {
    let (c, s) = (d.common(), d.snapshot());
    let p = Profile(s.model);
    let has = |k: &str| c.features.contains(k);
    let place = |i: usize| match s.wear[i] { Some(2 | 3 | 7) => "ear", Some(0 | 4) => "case", Some(1 | 5) => "out", _ => "unknown" };
    let cell = |i: usize| json!({ "level": s.battery[i].map(|b| b.0.min(100)), "charging": s.battery[i].is_some_and(|b| b.1),
        "place": if i < 2 { place(i) } else { "unknown" } });
    let sw = |shown: bool, on: bool, id: u8| json!({ "shown": shown, "on": on, "busy": s.busy.contains(&id) });
    let game = crate::oppo::driver::game_id(s);
    let modes: Vec<Value> = c.noise_modes.iter().map(|m| json!({ "id": m, "label": mode_label(m) })).collect();
    let name = if s.name.is_empty() { p.name().to_string() } else { s.name.clone() };
    json!({
        "connected": s.status == Status::On,
        "name": name,
        "model": p.name(),
        "firmware": s.firmware,
        "left": cell(0), "right": cell(1), "box": cell(2),
        "noise": { "shown": has("anc") && !modes.is_empty(), "modes": modes, "current": s.anc, "pending": s.anc_pending },
        "game": sw(has("game"), s.low_latency == Some(true), game),
        "dual": sw(has("dual"), switch(s, FEATURE_DUAL), FEATURE_DUAL),
        "wear": sw(has("wear"), switch(s, FEATURE_WEAR), FEATURE_WEAR),
        "personalAnc": sw(has("personalAnc"), switch(s, FEATURE_PERSONAL_NOISE), FEATURE_PERSONAL_NOISE),
        "bass": sw(has("bassWave"), s.bass_on == Some(true), FEATURE_BASSWAVE),
        "bassLevel": s.bass_level.unwrap_or(0).clamp(-5, 5),
        "find": has("find"),
        "eq": {
            "shown": has("eq"),
            "current": s.eq_current,
            "presets": if has("eqPresets") { eq_builtins(s.model, s.firmware.as_deref()).into_iter()
                .map(|(id, k)| json!({ "id": id, "label": eq_label(k) })).collect::<Vec<_>>() } else { vec![] },
            "custom": s.eq_custom.iter().map(|x| json!({ "id": x.id, "name": x.name, "freqs": x.freqs, "gains": x.gains,
                "tag": x.tag, "selected": s.eq_current.map_or(x.selected, |cur| cur == x.id) })).collect::<Vec<_>>(),
            "canCreate": has("eqCustom") && s.eq_custom.len() < eq_max_custom(s.model),
            "freqs": eq_model_freqs(s.model),
        },
        "controls": has("controls"),
        "gestures": gestures(s, &p),
        "devices": {
            "manage": has("dualManage"), "forget": has("dualForget"), "priority": has("dualPriority"),
            "preferred": s.preferred.as_ref().map(mac),
            "list": s.devices.iter().map(|x| json!({ "mac": mac(&x.mac), "name": x.name, "connected": x.connected, "thisDevice": x.this_device })).collect::<Vec<_>>(),
        },
        "notice": s.notice.map(|n| json!({ "seq": n.seq, "text": notice_text(&n) })),
        "needsEar": s.anc_refused,
    })
}

/// The Mac app's own commands, on top of `app_json::command`. None: not one of these.
///  - `refresh`: the panel opened. Buds such as the Nord Buds 3 Pro push only wear and battery, so a mode picked by a
///    gesture on the bud shows only after a read.
///  - `holdCycle {mask}`: binds both holds to the noise cycle and writes which modes it visits. A mask below the
///    model's minimum, or with a bit the model lacks, is not sent.
pub fn commands(d: &Driver, v: &Value) -> Option<Vec<Cmd>> {
    let s = d.snapshot();
    let p = Profile(s.model);
    match v["c"].as_str()? {
        "refresh" => Some(if s.anc_pending.is_some() { vec![] } else { vec![Cmd::AncRead, Cmd::StatusRead, Cmd::BatteryRead] }),
        "holdCycle" => {
            let mask = v["mask"].as_u64().and_then(|m| u32::try_from(m).ok()).unwrap_or(0);
            let allowed = hold_choices(&p).iter().fold(0u32, |m, c| m | 1 << c.1);
            let Some(t) = hold_type(&p).filter(|_| mask & !allowed == 0 && mask.count_ones() >= hold_min(&p)) else { return Some(vec![]) };
            Some(vec![Cmd::Gestures(vec![[1, ACT_HOLD, FN_NOISE], [2, ACT_HOLD, FN_NOISE]]), Cmd::HoldModes(mask, t)])
        }
        _ => None,
    }
}

fn hex(b: &[u8]) -> String { b.iter().map(|x| format!("{x:02X}")).collect() }

/// One call's result for the shell, as one object: what to write, what to log, what to show.
pub fn step(d: &Driver, effects: Vec<Effect>, next_wake: Option<u64>) -> Value {
    let (mut send, mut log, mut changed) = (Vec::new(), Vec::new(), false);
    let mut out = json!({});
    for e in effects {
        match e {
            Effect::Send(b) => send.push(hex(&b)),
            Effect::Log { dir, bytes, human } => {
                let text: String = human.unwrap_or_else(|| hex(&bytes)).chars().take(240).collect();
                log.push(json!({ "dir": dir, "text": text }));
            }
            Effect::State => changed = true,
            Effect::Save("case_level", v) => out["saveCase"] = v,
            Effect::Save("product_id", v) => out["saveProduct"] = v,
            Effect::Ready => { out["ready"] = true.into(); changed = true; }
            Effect::LidClose => out["lidClosed"] = true.into(),
            Effect::Silent => out["silent"] = true.into(),
            Effect::Save(..) | Effect::Hearing(_) | Effect::FindPhone(_) | Effect::CaseUnknown | Effect::Fallen | Effect::Gesture { .. } => {}
        }
    }
    out["send"] = send.into();
    out["log"] = log.into();
    out["nextWake"] = next_wake.into();
    if changed { out["state"] = state(d); }
    out
}
