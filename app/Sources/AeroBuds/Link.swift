import Foundation

enum LinkPhase: Equatable, Sendable {
    /// Waiting for earbuds to connect to this Mac. The text says why the last try failed, when it did.
    case waiting(String?)
    case connecting(String)
    case connected
    /// The user chose Disconnect: no automatic connect until Connect.
    case paused
    case denied
}

enum LinkUpdate: Sendable {
    case phase(LinkPhase)
    case devices([PairedDevice])
    case state(BudsState)
    case log([LogLine])
}

/// The link to the earbuds. ONE thread finds them, opens the channel, runs the core, reads, writes and closes, so
/// nothing can use a channel or the core while another thread frees it. The rest of the app only posts requests and
/// receives values. (The first version shared the channel between the main thread and a reader thread.)
final class Link: @unchecked Sendable {
    enum Request: Sendable {
        case connect(UInt64?)
        case disconnect
        case command(String)
        /// The Mac woke, or the panel opened: look now.
        case nudge
        case quit
    }

    /// The user pressed Connect: for one device, or for any.
    private struct Wanted { let id: UInt64? }
    private enum End { case lost(String), user, quit, silent, switchTo(UInt64?) }

    static let scanSeconds = 5.0

    private let world: any World
    private let prefs: Prefs
    private let update: @Sendable (LinkUpdate) -> Void

    // Shared with other threads, under `cond`.
    private let cond = NSCondition()
    private var inbox: [Request] = []
    private var current: (any Transport)?
    private var finished = false

    // The link thread's own.
    private var paused = false
    private var silent: Set<UInt64> = []
    /// Earbuds that had "Noise control on connect" in this Bluetooth connection.
    private var noiseDone: Set<UInt64> = []
    private var failures = 0
    private var notBefore = Date.distantPast
    private var phase: LinkPhase?
    private var shownDevices: [PairedDevice]?
    private var lineCount = 0
    private let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    init(world: any World, prefs: Prefs, update: @escaping @Sendable (LinkUpdate) -> Void) {
        self.world = world
        self.prefs = prefs
        self.update = update
    }

    func start() {
        // The thread keeps `self` until `quit`.
        let t = Thread { self.run() }
        t.name = "AeroBuds.Link"
        t.qualityOfService = .userInitiated
        t.stackSize = 1 << 20
        t.start()
    }

    /// From any thread. Never waits for Bluetooth.
    func post(_ r: Request) {
        cond.lock()
        inbox.append(r)
        let t = current
        cond.broadcast()
        cond.unlock()
        t?.wake()
    }

    /// Closes the link before the app exits. Waits at most `seconds`.
    func stop(waitingUpTo seconds: Double) {
        post(.quit)
        cond.lock()
        defer { cond.unlock() }
        let end = Date(timeIntervalSinceNow: seconds)
        while !finished {
            if !cond.wait(until: end) { break }
        }
    }

    // MARK: - The link thread

    private func run() {
        let core = Core()
        var wanted: Wanted?
        loop: while true {
            // Each turn frees what the frameworks autoreleased.
            let next: End? = autoreleasepool { () -> End? in turn(core, wanted) }
            wanted = nil
            switch next {
            case .quit: break loop
            case .switchTo(let id): wanted = Wanted(id: id); continue
            default: break
            }
            // Idle: wait for a request, the next look, or the core's clock.
            var wait = Self.scanSeconds
            if let w = core.nextWake {
                let now = Core.now()
                wait = min(wait, max(0.05, w > now ? Double(w - now) / 1000 : 0))
            }
            for r in takeRequests(waitingUpTo: wait) {
                switch r {
                case .connect(let id):
                    paused = false
                    silent = []
                    failures = 0
                    notBefore = .distantPast
                    wanted = Wanted(id: id)
                case .disconnect:
                    paused = true
                    wanted = nil
                case .nudge: notBefore = .distantPast
                case .command: break
                case .quit: break loop
                }
            }
        }
        cond.lock()
        finished = true
        cond.broadcast()
        cond.unlock()
    }

    /// One look for earbuds, and the whole life of a link if there is one.
    private func turn(_ core: Core, _ wanted: Wanted?) -> End? {
        if let w = core.nextWake, w <= Core.now() { _ = effects(core.tick(), nil, 0) }
        if world.denied { show(.denied); return nil }

        let devices = world.devices().sorted { a, b in
            if a.supported != b.supported { return a.supported }
            if a.connected != b.connected { return a.connected }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
        if devices != shownDevices {
            shownDevices = devices
            update(.devices(devices))
        }
        // A device that left this Mac is a new connection when it comes back.
        let here = Set(devices.filter(\.connected).map(\.id))
        noiseDone.formIntersection(here)
        silent.formIntersection(here)

        guard let target = pick(devices, wanted) else {
            if wanted != nil { show(.waiting("No supported earbuds are paired with this Mac.")) }
            else if paused { show(.paused) }
            else if case .waiting = phase, devices.contains(where: { $0.connected && $0.supported }) {
                // They are here, and the last try failed: the reason stays on screen.
            } else { show(.waiting(nil)) }
            return nil
        }

        show(.connecting(target.name))
        let transport: any Transport
        do {
            transport = try world.open(target, bringUp: wanted != nil)
        } catch {
            let why = (error as? LinkError)?.text ?? "\(error)"
            note("Connect to \(target.name) failed: \(why)")
            retryLater()
            show(.waiting(target.connected || wanted == nil
                ? "Couldn't open the control link to \(target.name). Trying again soon."
                : "\(target.name) didn't answer. Open the case near this Mac and try again."))
            return nil
        }

        setCurrent(transport)
        let end = serve(core, transport, target)
        setCurrent(nil)
        transport.close()
        _ = effects(core.disconnected(), nil, target.id)

        switch end {
        case .quit, .switchTo: return end
        case .user:
            note("Disconnected")
            paused = true
            show(.paused)
        case .silent:
            note("No answer on the link: not trying again until Connect")
            silent.insert(target.id)
            show(.waiting("\(target.name) connected but didn't answer. Press Connect to try again."))
        case .lost(let why):
            note("Connection ended: \(why)")
            retryLater()
            show(.waiting(nil))
        }
        return nil
    }

    private func pick(_ devices: [PairedDevice], _ wanted: Wanted?) -> PairedDevice? {
        let last = prefs.lastDevice
        if let wanted {
            if let id = wanted.id { return devices.first { $0.id == id } }
            let known = devices.filter(\.supported)
            return known.first { $0.connected && $0.id == last } ?? known.first(where: \.connected)
                ?? known.first { $0.id == last } ?? known.first
        }
        guard !paused, Date() >= notBefore else { return nil }
        let ready = devices.filter { $0.connected && ($0.supported || $0.id == last) && !silent.contains($0.id) }
        return ready.first { $0.id == last } ?? ready.first
    }

    /// 2, 4, 8 ... 60 s after repeated failures. A link that became ready resets it.
    private func retryLater() {
        failures = min(failures + 1, 6)
        notBefore = Date(timeIntervalSinceNow: min(60, pow(2, Double(failures))))
    }

    private func serve(_ core: Core, _ t: any Transport, _ device: PairedDevice) -> End {
        note("Connected to \(device.name)")
        prefs.lastDevice = device.id
        // Whether "Noise control on connect" is still due on this link.
        var noiseDue = !noiseDone.contains(device.id)
        noiseDone.insert(device.id)
        var ready = false

        func handle(_ step: CoreStep) -> End? {
            if let end = effects(step, t, device.id) { return end }
            if step.ready == true {
                ready = true
                failures = 0
                show(.connected)
            }
            guard ready, let now = step.state?.noise.current else { return nil }
            if noiseDue {
                noiseDue = false
                let pref = prefs.noiseOnConnect
                let want = pref == "last" ? prefs.lastNoise : (pref == "keep" ? nil : pref)
                if let want, want != now, step.state?.noise.modes.contains(where: { $0.id == want }) == true {
                    note("Noise control on connect: \(want)")
                    return handle(core.command(Core.json(["c": "anc", "mode": want])))
                }
            }
            if prefs.lastNoise != now { prefs.lastNoise = now }
            if now.hasPrefix("ANC"), prefs.lastAncLevel != now { prefs.lastAncLevel = now }
            return nil
        }

        if let end = handle(core.connected(name: device.name, settings: prefs.core(for: device.id))) { return end }
        while true {
            let end: End? = autoreleasepool { () -> End? in
                // One at a time: what follows a Disconnect stays in the inbox for the idle loop.
                while let r = nextRequest() {
                    switch r {
                    case .quit: return .quit
                    case .disconnect: return .user
                    case .connect(let id): if let id, id != device.id { return .switchTo(id) }
                    case .nudge: if ready, let end = handle(core.command(#"{"c":"refresh"}"#)) { return end }
                    case .command(let json): if let end = handle(core.command(json)) { return end }
                    }
                }
                if let w = core.nextWake, w <= Core.now(), let end = handle(core.tick()) { return end }
                var wait: UInt64 = 30_000
                if let w = core.nextWake {
                    let now = Core.now()
                    wait = w > now ? min(wait, w - now) : 5
                }
                switch t.read(timeoutMs: Int(max(wait, 1))) {
                case .bytes(let b): return handle(core.received(b))
                case .nothing: return nil
                case .closed(let why): return .lost(why)
                }
            }
            if let end { return end }
        }
    }

    /// Runs one step's effects. A result ends the link.
    private func effects(_ step: CoreStep, _ t: (any Transport)?, _ addr: UInt64) -> End? {
        if let log = step.log, !log.isEmpty { lines(log.map { ($0.dir, $0.text) }) }
        if let fault = step.fault {
            lines([("ERROR", fault)])
            return .lost("internal fault")
        }
        if addr != 0 {
            if let level = step.saveCase { prefs.save(caseLevel: level, for: addr) }
            if let id = step.saveProduct { prefs.save(productId: id, for: addr) }
        }
        if let s = step.state { update(.state(s)) }
        if let t {
            for hex in step.send ?? [] {
                guard let bytes = [UInt8](hex: hex) else { continue }
                if let why = t.write(bytes) { return .lost(why) }
            }
        }
        if step.lidClosed == true { note("The case lid closed") }
        return step.silent == true ? .silent : nil
    }

    private func nextRequest() -> Request? {
        cond.lock()
        defer { cond.unlock() }
        return inbox.isEmpty ? nil : inbox.removeFirst()
    }

    private func takeRequests(waitingUpTo seconds: Double) -> [Request] {
        cond.lock()
        defer { cond.unlock() }
        if inbox.isEmpty && seconds > 0 {
            let end = Date(timeIntervalSinceNow: seconds)
            while inbox.isEmpty {
                if !cond.wait(until: end) { break }
            }
        }
        let out = inbox
        inbox = []
        return out
    }

    private func setCurrent(_ t: (any Transport)?) {
        cond.lock()
        current = t
        cond.unlock()
    }

    private func show(_ p: LinkPhase) {
        if p == phase { return }
        phase = p
        update(.phase(p))
    }

    private func note(_ text: String) { lines([("NOTE", text)]) }

    private func lines(_ list: [(String, String)]) {
        let at = clock.string(from: Date())
        update(.log(list.map { dir, text in
            lineCount += 1
            return LogLine(id: lineCount, time: at, dir: dir, text: text)
        }))
    }
}
