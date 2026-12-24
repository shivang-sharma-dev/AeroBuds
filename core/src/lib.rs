//! Aero Buds core (derived from QuickBuds): no I/O. OPPO, OnePlus and realme only.
//! The platform shell owns the Bluetooth socket. The only dependency is `serde_json`.
#![recursion_limit = "256"]
pub mod cmd;
pub mod driver;
pub mod feature_sync;
pub mod ffi;
mod json;
pub mod model;
pub mod msg;
pub mod oppo;
pub mod sim;
pub mod ui;
pub mod wire;

/// The OPPO model data and rules, at the crate root.
pub use oppo::{profile, protocol, row_rules, types};
