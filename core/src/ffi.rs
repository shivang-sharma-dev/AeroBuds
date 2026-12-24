//! The C ABI for the Mac app. Three rules keep it from taking the app down:
//!  1. Every call runs inside `catch_unwind`: a bug in the core gives a `fault` the app recovers from, never an abort.
//!  2. After a fault the driver is replaced, so no half-changed state lives on.
//!  3. One thread owns the driver (the app's link thread). Nothing here is shared.

use std::ffi::{c_char, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::slice;

use serde_json::{json, Value};

use crate::driver::{Brand, BudsDriver, Effect, OPPO_SERVICES, PLAIN_SPP};
use crate::oppo::driver::{Driver, Settings};
use crate::sim::Sim;

pub struct QBDriver { inner: Box<dyn BudsDriver>, settings: Settings }

impl QBDriver {
    fn fresh(settings: Settings) -> QBDriver {
        let mut d = QBDriver { inner: Brand::Oppo.driver(), settings };
        let s = d.settings.clone();
        d.oppo().set_settings(s);
        d
    }
    fn oppo(&mut self) -> &mut Driver { self.inner.as_any_mut().downcast_mut::<Driver>().expect("the OPPO driver") }
}

fn give(s: String) -> *mut c_char { CString::new(s.replace('\0', "")).unwrap_or_default().into_raw() }

fn text<'a>(p: *const c_char) -> &'a str {
    if p.is_null() { "" } else { unsafe { CStr::from_ptr(p) }.to_str().unwrap_or("") }
}

fn run(p: *mut QBDriver, f: impl FnOnce(&mut QBDriver) -> Vec<Effect>) -> *mut c_char {
    let Some(d) = (unsafe { p.as_mut() }) else { return give("{}".into()) };
    let done = catch_unwind(AssertUnwindSafe(|| {
        let effects = f(d);
        let wake = d.inner.next_wake();
        crate::ui::step(d.oppo(), effects, wake).to_string()
    }));
    give(done.unwrap_or_else(|e| {
        let why = e.downcast_ref::<&str>().map(|s| s.to_string()).or_else(|| e.downcast_ref::<String>().cloned()).unwrap_or_default();
        let settings = d.settings.clone();
        // The old driver may be half-changed: replace it, and do not let its drop unwind across the boundary.
        if let Ok(fresh) = catch_unwind(|| QBDriver::fresh(settings)) {
            let old = std::mem::replace(d, fresh);
            let _ = catch_unwind(AssertUnwindSafe(|| drop(old)));
        }
        json!({ "fault": format!("core fault: {why}") }).to_string()
    }))
}

#[no_mangle]
pub extern "C" fn qb_driver_new() -> *mut QBDriver { Box::into_raw(Box::new(QBDriver::fresh(Settings::default()))) }

#[no_mangle]
pub extern "C" fn qb_driver_free(p: *mut QBDriver) {
    if !p.is_null() { let _ = catch_unwind(AssertUnwindSafe(|| drop(unsafe { Box::from_raw(p) }))); }
}

/// The link opened. `settings`: `{"caseLevel": 80, "productId": "064414"}`, both optional.
#[no_mangle]
pub extern "C" fn qb_driver_connected(p: *mut QBDriver, now_ms: u64, name: *const c_char, settings: *const c_char) -> *mut c_char {
    let (name, settings) = (text(name).to_string(), text(settings).to_string());
    run(p, move |d| {
        let v: Value = serde_json::from_str(&settings).unwrap_or_default();
        let s = Settings {
            product_id: v["productId"].as_str().map(Into::into),
            case_level: v["caseLevel"].as_u64().filter(|l| (1..=100).contains(l)).map(|l| l as u8),
            ..Default::default()
        };
        d.settings = s.clone();
        d.oppo().set_settings(s);
        d.inner.connected(now_ms, name)
    })
}

#[no_mangle]
pub extern "C" fn qb_driver_on_bytes(p: *mut QBDriver, now_ms: u64, unix_s: u32, data: *const u8, len: usize) -> *mut c_char {
    let bytes: &[u8] = if data.is_null() || len == 0 { &[] } else { unsafe { slice::from_raw_parts(data, len) } };
    run(p, |d| d.inner.on_bytes(now_ms, unix_s, bytes))
}

#[no_mangle]
pub extern "C" fn qb_driver_command(p: *mut QBDriver, now_ms: u64, cmd: *const c_char) -> *mut c_char {
    let v: Value = serde_json::from_str(text(cmd)).unwrap_or_default();
    run(p, |d| {
        if let Some(list) = crate::ui::commands(d.oppo(), &v) {
            return list.into_iter().flat_map(|c| d.oppo().command(now_ms, c)).collect();
        }
        d.inner.command(now_ms, &v).unwrap_or_default()
    })
}

#[no_mangle]
pub extern "C" fn qb_driver_tick(p: *mut QBDriver, now_ms: u64) -> *mut c_char { run(p, |d| d.inner.tick(now_ms)) }

#[no_mangle]
pub extern "C" fn qb_driver_disconnected(p: *mut QBDriver, now_ms: u64) -> *mut c_char { run(p, |d| d.inner.disconnected(now_ms)) }

#[no_mangle]
pub extern "C" fn qb_str_free(s: *mut c_char) { if !s.is_null() { drop(unsafe { CString::from_raw(s) }); } }

/// The two vendor service UUIDs, 16 bytes each, big-endian.
#[no_mangle]
pub extern "C" fn qb_oppo_vendor_uuids(out: *mut u8) {
    if out.is_null() { return; }
    let out = unsafe { slice::from_raw_parts_mut(out, 32) };
    out[..16].copy_from_slice(&OPPO_SERVICES[0].to_be_bytes());
    out[16..].copy_from_slice(&OPPO_SERVICES[1].to_be_bytes());
}

#[no_mangle]
pub extern "C" fn qb_plain_spp_uuid(out: *mut u8) {
    if !out.is_null() { unsafe { slice::from_raw_parts_mut(out, 16) }.copy_from_slice(&PLAIN_SPP.to_be_bytes()); }
}

/// Earbuds this app speaks to: the vendor service is in the system's list, or the name is a known model's.
#[no_mangle]
pub extern "C" fn qb_is_supported(name: *const c_char, uuids_16be: *const u8, count: usize) -> bool {
    let list: &[u8] = if uuids_16be.is_null() || count == 0 { &[] } else { unsafe { slice::from_raw_parts(uuids_16be, count * 16) } };
    list.chunks_exact(16).any(|c| c.try_into().is_ok_and(|b| OPPO_SERVICES.contains(&u128::from_be_bytes(b))))
        || crate::types::is_known_name(text(name))
}

// --- Simulated earbuds (`--demo`, `--selftest`) ---

#[no_mangle]
pub extern "C" fn qb_sim_new() -> *mut Sim { Box::into_raw(Box::new(Sim::default())) }

/// Gives the frames the app wrote; returns the reply bytes as hex.
#[no_mangle]
pub extern "C" fn qb_sim_write(p: *mut Sim, data: *const u8, len: usize) -> *mut c_char {
    let Some(sim) = (unsafe { p.as_mut() }) else { return give(String::new()) };
    if data.is_null() || len == 0 { return give(String::new()); }
    let out = sim.write(unsafe { slice::from_raw_parts(data, len) });
    give(out.iter().map(|b| format!("{b:02X}")).collect())
}

#[no_mangle]
pub extern "C" fn qb_sim_free(p: *mut Sim) { if !p.is_null() { drop(unsafe { Box::from_raw(p) }); } }
