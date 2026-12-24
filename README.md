<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screens-dark.png">
  <img src="docs/screens-light.png" alt="The AeroBuds panel: battery and noise control, sound, and gesture controls" width="760">
</picture>

# AeroBuds

**Control your OnePlus, OPPO and realme earbuds from the Mac menu bar, in about 35 MB of memory.**

[![Platform](https://img.shields.io/badge/macOS-14%2B%20(Apple%20silicon)-30D158?style=flat-square&logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-F05138?style=flat-square&logo=swift&logoColor=white)](https://www.swift.org/)
[![Rust](https://img.shields.io/badge/Rust-Protocol%20Core-0A0A0C?style=flat-square&logo=rust&logoColor=white)](https://www.rust-lang.org/)
[![License](https://img.shields.io/badge/License-GPL--3.0--or--later-2E8BFF?style=flat-square)](LICENSE)

[Features](#features) • [Memory](#memory-usage) • [Supported Devices](#supported-devices) • [Install](#install--setup) • [Architecture](#architecture) • [Build & Test](#build--test)

</div>

---

## Why AeroBuds?

The earbud makers' control apps are made for phones. **AeroBuds** puts the same everyday controls in the Mac menu bar: battery, noise control, sound, gestures and more, one click away.

It is a small native app with no web view and no account. It talks to the earbuds directly over Bluetooth, connects by itself when they connect to your Mac, and stays out of the way the rest of the time.

---

## Features

| Category | What It Does | Highlights |
| :--- | :--- | :--- |
| **Battery & Status** | Shows the level of the **left earbud, right earbud and case**. | Charging, in ear, in case or out. The lower earbud's level can show in the menu bar. |
| **Noise Control** | Switches between **Off**, **Transparency** and **ANC**. | Four ANC levels: Smart, Deep, Medium and Light. Can set a chosen mode each time the earbuds connect. |
| **Sound** | **BassWave** from -5 to +5 and the built-in equalizer presets. | Custom 6-band presets from -6 to +6 dB, and Personalized ANC. |
| **Gesture Controls** | Sets **single, double and triple tap** and **extra-long hold** for each earbud. | Choose which noise modes press-and-hold switches between. |
| **Everyday Switches** | **Game mode**, **pause when taken out** and **dual connection**. | Lists the devices your earbuds know. |
| **Find My Earbuds** | Plays a loud sound on both earbuds. | Stops after 20 seconds, and won't start while an earbud is in your ear. |
| **Connection** | Connects by itself and **reconnects after a dropped link**. | Disconnect stops only AeroBuds, not your audio. |
| **App** | Light and dark appearance, and **open at login**. | Shows firmware and memory use, with a log you can copy for bug reports. |

Rows appear only when your earbuds support them.

---

## Memory Usage

| State | Memory |
| :--- | :--- |
| In the menu bar, before the panel is first opened | **10 MB** |
| After opening every page | **33 MB** |
| After opening the panel 500 more times | **35 MB** |

Measured on macOS 27 with simulated earbuds, using the memory footprint that Activity Monitor shows. The self test repeats this measurement on every run and fails if memory keeps growing.

- **One window:** the panel is made once and reused, with a single blurred background.
- **Almost no polling:** while connected, the app waits for the earbuds instead of checking on a timer, apart from a battery check every 5 minutes.
- **Native code:** SwiftUI and AppKit on a small Rust core.

---

## Supported Devices

| Brand | Series | Status |
| :--- | :--- | :--- |
| **OnePlus** | Nord Buds 3 Pro | **Tested** on real earbuds |
| **OnePlus** | Buds, Buds Pro, Buds Z, Buds Ace, Nord Buds, Bullets Wireless | In the model list, not tested |
| **OPPO** | Enco Air, Enco Buds, Enco Free, Enco X, Enco Clip | In the model list, not tested |
| **realme** | Buds Air, Buds T, Buds Wireless, Buds N | In the model list, not tested |

> [!NOTE]
> Only the OnePlus Nord Buds 3 Pro has been tested. Model data for the other earbuds comes from [QuickBuds](https://github.com/spizganed/QuickBuds), and some features may be missing or behave differently on them.

---

## Install & Setup

1. **Install the app**
   - Download the zip from [Releases](https://github.com/shivang-sharma-dev/AeroBuds/releases), unzip it and move **Aero Buds** to Applications.
   - Open it once. macOS blocks it because it isn't notarized by Apple. Go to **System Settings > Privacy & Security** and choose **Open Anyway**.
2. **Connect your earbuds**
   - Allow Bluetooth when macOS asks.
   - Pair the earbuds in **System Settings > Bluetooth**. AeroBuds finds them by itself, and its icon is in the menu bar.

<details>
<summary><b>If the earbuds don't connect</b></summary>

1. Open the case near your Mac and check that the earbuds show as connected in System Settings > Bluetooth.
2. Click the AeroBuds icon, then **Connect**.
3. If AeroBuds says it needs Bluetooth, turn it on under Privacy & Security > Bluetooth and open the app again.

</details>

---

## Architecture

One thread owns the Bluetooth link and the protocol core. The interface only sends it requests and draws the state it gets back, so slow Bluetooth never freezes the app.

```mermaid
flowchart TD
    UI["Menu bar panel<br/>SwiftUI + AppKit"] -->|requests| Link["Link thread<br/>Link.swift"]
    Link -->|state| Model["App state<br/>AppModel.swift"]
    Model --> UI
    Link <-->|bytes and commands| Core["Protocol core<br/>Rust"]
    Link <-->|read and write| Bridge["Bluetooth bridge<br/>IOBluetooth"]
    Bridge <--> Buds["Earbuds"]
```

```text
AeroBuds/
├── app/                    # The Mac app
│   └── Sources/
│       ├── AeroBuds/       # Link thread, app state, panel and pages (Swift)
│       └── CBridge/        # Bluetooth bridge (Objective-C)
├── core/                   # Protocol, model data and the rules for what the app shows (Rust)
│   ├── src/
│   └── tests/              # The whole core against simulated earbuds
├── docs/                   # Screenshots
└── scripts/                # Build, verify and install
```

---

## Build & Test

### Prerequisites

- A Mac with Apple silicon and macOS 14 or later
- [Rust](https://rustup.rs)
- Xcode or its Command Line Tools

### Commands

```bash
# Get the code and the core's one dependency
git clone https://github.com/shivang-sharma-dev/AeroBuds.git
cd AeroBuds
cargo fetch --manifest-path core/Cargo.toml

# Test the core, build the app and run its self test
./scripts/verify.sh

# Install the build to /Applications and open it
./scripts/install.sh

# Try the app with simulated earbuds
"dist/Aero Buds.app/Contents/MacOS/AeroBuds" --demo
```

`verify.sh` ends with `RESULT: OK` when everything passes. It saves its log and a screenshot of every page in `reports/`.

---

## Testing & Bug Reports

Reports from real earbuds are welcome, above all for models other than the Nord Buds 3 Pro. Please open an [issue](https://github.com/shivang-sharma-dev/AeroBuds/issues) with:

- **Your setup:** the earbuds' model and your macOS version.
- **What happened:** what you did, what you expected and what you saw.
- **The log:** in the app, open **Settings** and click **Copy log**. It can include the names and Bluetooth addresses of your devices, so check it before you post.

---

## Credits & License

The protocol core and the Bluetooth bridge come from [QuickBuds](https://github.com/spizganed/QuickBuds). AeroBuds is licensed under [GPL-3.0-or-later](LICENSE). It is not affiliated with OnePlus, OPPO or realme.
