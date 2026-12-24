import CBridge
import Foundation

/// The Rust protocol core. It has no thread of its own and no lock: the link thread makes it and is its only user.
final class Core {
    private let driver: OpaquePointer
    private let decoder = JSONDecoder()
    private(set) var nextWake: UInt64?

    init() { driver = qb_driver_new() }
    deinit { qb_driver_free(driver) }

    /// Milliseconds on a clock that never goes back.
    static func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds / 1_000_000 }

    func connected(name: String, settings: [String: Any]) -> CoreStep {
        step(qb_driver_connected(driver, Self.now(), name, Self.json(settings)))
    }

    func received(_ bytes: [UInt8]) -> CoreStep {
        let unix = UInt32(clamping: Int64(Date().timeIntervalSince1970))
        return step(qb_driver_on_bytes(driver, Self.now(), unix, bytes, bytes.count))
    }

    func command(_ json: String) -> CoreStep { step(qb_driver_command(driver, Self.now(), json)) }
    func tick() -> CoreStep { step(qb_driver_tick(driver, Self.now())) }
    func disconnected() -> CoreStep { step(qb_driver_disconnected(driver, Self.now())) }

    static func json(_ object: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// A reply that does not decode is a bug to see, not to hide: it becomes a fault with the reason.
    private func step(_ reply: UnsafeMutablePointer<CChar>?) -> CoreStep {
        guard let reply else { return CoreStep(fault: "the core gave no reply") }
        defer { qb_str_free(reply) }
        let data = Data(bytes: reply, count: strlen(reply))
        do {
            let out = try decoder.decode(CoreStep.self, from: data)
            nextWake = out.nextWake
            return out
        } catch {
            nextWake = nil
            return CoreStep(fault: "state did not decode: \(error)")
        }
    }
}
