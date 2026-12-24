import Foundation

/// Settings. `UserDefaults` is safe from any thread, so the link thread reads them too.
final class Prefs: @unchecked Sendable {
    private let store: UserDefaults
    init(_ store: UserDefaults = .standard) { self.store = store }

    private func key(_ name: String, _ addr: UInt64) -> String { "\(name)_\(String(format: "%012llX", addr))" }

    var lastDevice: UInt64? {
        get { store.string(forKey: "lastDeviceAddr").flatMap { UInt64($0, radix: 16) } }
        set { store.set(newValue.map { String(format: "%012llX", $0) }, forKey: "lastDeviceAddr") }
    }

    /// "keep", "last", or a noise mode.
    var noiseOnConnect: String {
        get { store.string(forKey: "ancOnConnect") ?? "keep" }
        set { store.set(newValue, forKey: "ancOnConnect") }
    }

    var lastNoise: String? {
        get { store.string(forKey: "ancLastMode") }
        set { store.set(newValue, forKey: "ancLastMode") }
    }

    /// The level that the ANC button goes back to.
    var lastAncLevel: String? {
        get { store.string(forKey: "ancLastLevel") }
        set { store.set(newValue, forKey: "ancLastLevel") }
    }

    var showPercent: Bool {
        get { store.object(forKey: "showPercent") as? Bool ?? true }
        set { store.set(newValue, forKey: "showPercent") }
    }

    func core(for addr: UInt64) -> [String: Any] {
        var out: [String: Any] = [:]
        let level = store.integer(forKey: key("caseLevel", addr))
        if (1...100).contains(level) { out["caseLevel"] = level }
        if let id = store.string(forKey: key("productId", addr)) { out["productId"] = id }
        return out
    }

    func save(caseLevel: Int, for addr: UInt64) { store.set(caseLevel, forKey: key("caseLevel", addr)) }
    func save(productId: String, for addr: UInt64) { store.set(productId, forKey: key("productId", addr)) }
}
