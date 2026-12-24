import Foundation

/// What the core says to show (`core/src/ui.rs`, `state`). The rules live there, with tests; this only names the fields.
struct BudsState: Decodable, Equatable, Sendable {
    struct Cell: Decodable, Equatable, Sendable {
        let level: Int?
        let charging: Bool
        let place: String
    }
    struct Switch: Decodable, Equatable, Sendable {
        let shown: Bool
        let on: Bool
        let busy: Bool
    }
    struct Mode: Decodable, Equatable, Sendable, Identifiable {
        let id: String
        let label: String
    }
    struct Noise: Decodable, Equatable, Sendable {
        let shown: Bool
        let modes: [Mode]
        let current: String?
        let pending: String?
        /// The mode to draw: the user's pick while the earbuds take it, else what they report.
        var active: String? { pending ?? current }
        var levels: [Mode] { modes.filter { $0.id.hasPrefix("ANC") } }
    }
    struct Preset: Decodable, Equatable, Sendable, Identifiable {
        let id: Int
        let label: String
    }
    struct CustomPreset: Decodable, Equatable, Sendable, Identifiable {
        let id: Int
        let name: String
        let freqs: [Int]
        let gains: [Int]
        let tag: [Int]
        let selected: Bool
    }
    struct Equalizer: Decodable, Equatable, Sendable {
        let shown: Bool
        let current: Int?
        let presets: [Preset]
        let custom: [CustomPreset]
        let canCreate: Bool
        let freqs: [Int]
    }
    struct GestureOption: Decodable, Equatable, Sendable {
        let fn: Int
        let label: String
    }
    struct GestureRow: Decodable, Equatable, Sendable, Identifiable {
        let act: Int
        let title: String
        let left: Int?
        let right: Int?
        let options: [GestureOption]
        var id: Int { act }
    }
    struct HoldChoice: Decodable, Equatable, Sendable, Identifiable {
        let bit: Int
        let label: String
        let on: Bool
        var id: Int { bit }
    }
    struct Hold: Decodable, Equatable, Sendable {
        let min: Int
        let active: Bool
        let choices: [HoldChoice]
    }
    struct CallGesture: Decodable, Equatable, Sendable {
        let gesture: String
        let action: String
    }
    struct Gestures: Decodable, Equatable, Sendable {
        let read: Bool
        let rows: [GestureRow]
        let hold: Hold?
        let calls: [CallGesture]
    }
    struct Host: Decodable, Equatable, Sendable, Identifiable {
        let mac: String
        let name: String
        let connected: Bool
        let thisDevice: Bool
        var id: String { mac }
    }
    struct Hosts: Decodable, Equatable, Sendable {
        let manage: Bool
        let forget: Bool
        let priority: Bool
        let preferred: String?
        let list: [Host]
    }
    struct Notice: Decodable, Equatable, Sendable {
        let seq: Int
        let text: String
    }

    let connected: Bool
    let name: String
    let model: String
    let firmware: String?
    let left: Cell
    let right: Cell
    let box: Cell
    let noise: Noise
    let game: Switch
    let dual: Switch
    let wear: Switch
    let personalAnc: Switch
    let bass: Switch
    let bassLevel: Int
    let find: Bool
    let eq: Equalizer
    let controls: Bool
    let gestures: Gestures
    let devices: Hosts
    let notice: Notice?
    let needsEar: Int

    /// The lower of the two earbuds, for the menu bar.
    var lowest: Int? { [left.level, right.level].compactMap { $0 }.min() }
    var anyInEar: Bool { left.place == "ear" || right.place == "ear" }
}

/// The result of one call into the core (`core/src/ui.rs`, `step`).
struct CoreStep: Decodable {
    struct Log: Decodable {
        let dir: String
        let text: String
    }
    var send: [String]?
    var log: [Log]?
    var nextWake: UInt64?
    var state: BudsState?
    var ready: Bool?
    var silent: Bool?
    var lidClosed: Bool?
    var saveCase: Int?
    var saveProduct: String?
    var fault: String?
}

struct PairedDevice: Identifiable, Equatable, Sendable {
    let id: UInt64
    let name: String
    let connected: Bool
    let supported: Bool
}

struct LogLine: Identifiable, Sendable {
    let id: Int
    let time: String
    let dir: String
    let text: String
}

extension Array where Element == UInt8 {
    /// Bytes from hex text. Nil when the text is not whole hex bytes.
    init?(hex: String) {
        let digits = Array<UInt8>(hex.utf8)
        guard digits.count % 2 == 0 else { return nil }
        func value(_ c: UInt8) -> UInt8? {
            switch c {
            case 48...57: return c - 48
            case 65...70: return c - 55
            case 97...102: return c - 87
            default: return nil
            }
        }
        var out: [UInt8] = []
        out.reserveCapacity(digits.count / 2)
        var i = 0
        while i < digits.count {
            guard let hi = value(digits[i]), let lo = value(digits[i + 1]) else { return nil }
            out.append(hi << 4 | lo)
            i += 2
        }
        self = out
    }
}
