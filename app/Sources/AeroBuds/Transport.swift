import CBridge
import CoreBluetooth
import Foundation

enum Received {
    case bytes([UInt8])
    /// The wait ended, or `wake` was called.
    case nothing
    case closed(String)
}

/// An open link. The link thread reads, writes and closes; only `wake` may come from another thread.
protocol Transport: AnyObject {
    func read(timeoutMs: Int) -> Received
    /// Nil when written, else the reason.
    func write(_ bytes: [UInt8]) -> String?
    func close()
    func wake()
}

struct LinkError: Error {
    let text: String
}

/// Where links come from: the Mac's Bluetooth, or the simulator.
protocol World: AnyObject {
    var denied: Bool { get }
    func devices() -> [PairedDevice]
    func open(_ device: PairedDevice, bringUp: Bool) throws -> any Transport
}

private func takeString(_ p: UnsafeMutablePointer<CChar>?) -> String? {
    guard let p else { return nil }
    defer { qb_bt_free_str(p) }
    return String(cString: p)
}

final class BluetoothTransport: Transport {
    // Guards `handle` between `close` on the link thread and `wake` on any other.
    private let lock = NSLock()
    private var handle: UnsafeMutableRawPointer?
    private var buffer = [UInt8](repeating: 0, count: 2048)

    init(handle: UnsafeMutableRawPointer) { self.handle = handle }
    deinit { close() }

    func read(timeoutMs: Int) -> Received {
        guard let handle else { return .closed("closed") }
        var error: UnsafeMutablePointer<CChar>?
        let size = buffer.count
        let n = Int(qb_bt_read(handle, &buffer, size, Int32(clamping: timeoutMs), &error))
        let reason = takeString(error)
        if n > 0 { return .bytes(Array(buffer[0..<min(n, size)])) }
        return n == 0 ? .nothing : .closed(reason ?? "connection lost")
    }

    func write(_ bytes: [UInt8]) -> String? {
        guard let handle else { return "closed" }
        var error: UnsafeMutablePointer<CChar>?
        let status = qb_bt_write(handle, bytes, bytes.count, &error)
        let reason = takeString(error)
        return status == 0 ? nil : (reason ?? "write failed")
    }

    func close() {
        lock.lock()
        let old = handle
        handle = nil
        lock.unlock()
        if let old { qb_bt_close(old) }
    }

    func wake() {
        lock.lock()
        defer { lock.unlock() }
        if let handle { qb_bt_wake(handle) }
    }
}

final class BluetoothWorld: World {
    var denied: Bool {
        let a = CBManager.authorization
        return a == .denied || a == .restricted
    }

    func devices() -> [PairedDevice] {
        var found: UnsafeMutablePointer<QBBtDevice>?
        let count = qb_bt_paired(&found)
        guard let list = found else { return [] }
        defer { qb_bt_free_paired(list, count) }
        return (0..<count).map { i in
            let d = list[i]
            let name = d.name.map { String(cString: $0) } ?? ""
            return PairedDevice(
                id: d.addr,
                name: name.isEmpty ? "Unnamed device" : name,
                connected: d.connected,
                supported: qb_is_supported(name, d.uuids, d.uuid_count)
            )
        }
    }

    func open(_ device: PairedDevice, bringUp: Bool) throws -> any Transport {
        if bringUp && !device.connected { qb_bt_bring_up(device.id) }
        var vendor = [UInt8](repeating: 0, count: 32)
        var plain = [UInt8](repeating: 0, count: 16)
        qb_oppo_vendor_uuids(&vendor)
        qb_plain_spp_uuid(&plain)
        var error: UnsafeMutablePointer<CChar>?
        let opened = qb_bt_connect(device.id, vendor, 2, plain, &error)
        let reason = takeString(error)
        guard let handle = opened else { throw LinkError(text: reason ?? "no link") }
        return BluetoothTransport(handle: handle)
    }
}

// MARK: - Simulator

/// Simulated earbuds from the core (`core/src/sim.rs`), for `--demo` and `--selftest`.
final class SimTransport: Transport {
    private let cond = NSCondition()
    private let sim: OpaquePointer
    private var received: [UInt8] = []
    private var closed = false
    private var woken = false

    init() { sim = qb_sim_new() }
    deinit { qb_sim_free(sim) }

    func read(timeoutMs: Int) -> Received {
        cond.lock()
        defer { cond.unlock() }
        let end = Date(timeIntervalSinceNow: Double(timeoutMs) / 1000)
        while received.isEmpty && !closed && !woken {
            if !cond.wait(until: end) { break }
        }
        woken = false
        if !received.isEmpty {
            let out = received
            received = []
            return .bytes(out)
        }
        return closed ? .closed("closed by the buds") : .nothing
    }

    func write(_ bytes: [UInt8]) -> String? {
        cond.lock()
        defer { cond.unlock() }
        if closed { return "closed by the buds" }
        if let reply = qb_sim_write(sim, bytes, bytes.count) {
            received += [UInt8](hex: String(cString: reply)) ?? []
            qb_str_free(reply)
        }
        return nil
    }

    /// Also how the self test makes the "earbuds" drop the link, from another thread.
    func close() {
        cond.lock()
        closed = true
        cond.broadcast()
        cond.unlock()
    }

    func wake() {
        cond.lock()
        woken = true
        cond.broadcast()
        cond.unlock()
    }
}

final class SimWorld: World, @unchecked Sendable {
    private let lock = NSLock()
    private var last: SimTransport?
    private var count = 0

    let denied = false
    var opened: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func devices() -> [PairedDevice] {
        [PairedDevice(id: 1, name: "OnePlus Nord Buds 3 Pro", connected: true, supported: true)]
    }

    func open(_ device: PairedDevice, bringUp: Bool) throws -> any Transport {
        let t = SimTransport()
        lock.lock()
        last = t
        count += 1
        lock.unlock()
        return t
    }

    func dropLink() {
        lock.lock()
        let t = last
        lock.unlock()
        t?.close()
    }
}
