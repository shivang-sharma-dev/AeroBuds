# airbuds

Aero Buds, a macOS menu bar app for OnePlus, OPPO and realme earbuds. Built and tested for the OnePlus Nord Buds 3 Pro.
Needs macOS 14 or later on Apple silicon, Rust, and Xcode or its Command Line Tools.

## Use

    ./scripts/verify.sh     # core tests, build, self test with simulated earbuds; results in reports/
    ./scripts/install.sh    # replaces /Applications/Aero Buds.app (the old one goes to the Trash)

`"dist/Aero Buds.app/Contents/MacOS/AeroBuds" --demo` opens the app with simulated earbuds.

## Changing it

1. Make the change on a branch.
2. Run `./scripts/verify.sh`. It must end with `RESULT: OK`.
3. For anything that touches Bluetooth, install it and try real earbuds: the simulator only knows what we taught it.
4. Commit, then merge to `main`. `main` always passes.

## How it is built

| Part | Job |
|---|---|
| `core/` | Rust. The protocol (from QuickBuds) and, in `ui.rs`, every rule about what the app shows. |
| `core/src/ffi.rs` | The C interface. A bug in the core becomes a fault the app recovers from, not a crash. |
| `core/src/sim.rs` | Simulated Nord Buds 3 Pro, for the tests, `--demo` and `--selftest`. |
| `app/Sources/CBridge` | The IOBluetooth bridge from QuickBuds, plus `qb_bt_wake`. |
| `app/Sources/AeroBuds/Link.swift` | The one thread that owns the core and the Bluetooth channel. |
| `app/Sources/AeroBuds/AppModel.swift` | Main-actor state for the views. |
| `app/Sources/AeroBuds/Panel.swift`, `Views.swift` | One window, one blurred backdrop, flat views. |

Rules to keep:

1. Only the link thread touches the core or the channel. Everything else calls `Link.post`.
2. UI rules go in `core/src/ui.rs` with a test, not in Swift.
3. No error is swallowed: a reply that does not decode is logged and ends the link.
4. Sliders write once, when the drag ends.

Left out on purpose: high-quality audio (these earbuds offer only SBC and AAC, and the switch changes nothing) and
3D audio (reported silent on this model).

GPL-3.0-or-later. Protocol core and Bluetooth bridge from [QuickBuds](https://github.com/spizganed/QuickBuds).
