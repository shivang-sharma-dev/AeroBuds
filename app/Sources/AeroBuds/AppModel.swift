import AppKit
import Observation
import ServiceManagement

enum Page: CaseIterable, Hashable {
    case home, sound, controls, devices, settings

    var title: String {
        switch self {
        case .home: return ""
        case .sound: return "Sound"
        case .controls: return "Controls"
        case .devices: return "Connected devices"
        case .settings: return "Settings"
        }
    }
}

enum SwitchKey: Hashable { case game, dual, wear, personalAnc, bass }

/// Everything the views read. Main actor only; the link thread sends it values.
@Observable
@MainActor
final class AppModel {
    private(set) var phase: LinkPhase = .waiting(nil)
    private(set) var devices: [PairedDevice] = []
    private(set) var state: BudsState?
    private(set) var log: [LogLine] = []
    private(set) var banner: String?
    private(set) var finding = false
    var page: Page = .home

    var noiseOnConnect: String { didSet { prefs.noiseOnConnect = noiseOnConnect } }
    var showPercent: Bool { didSet { prefs.showPercent = showPercent; onMenuBarChange?() } }
    private(set) var launchAtLogin = false

    /// What a switch shows until the earbuds confirm it.
    private var picked: [SwitchKey: Bool] = [:]

    @ObservationIgnored var onMenuBarChange: (() -> Void)?
    @ObservationIgnored let prefs: Prefs
    @ObservationIgnored private var link: Link?
    @ObservationIgnored private var pickTimers: [SwitchKey: Task<Void, Never>] = [:]
    @ObservationIgnored private var bannerTimer: Task<Void, Never>?
    @ObservationIgnored private var findTimer: Task<Void, Never>?

    init(world: any World, prefs: Prefs) {
        self.prefs = prefs
        noiseOnConnect = prefs.noiseOnConnect
        showPercent = prefs.showPercent
        // The main queue keeps the updates in order.
        link = Link(world: world, prefs: prefs) { [weak self] update in
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.receive(update) }
            }
        }
    }

    func start() { link?.start() }
    func stop() { link?.stop(waitingUpTo: 2) }

    /// The live state, nil unless connected.
    var buds: BudsState? {
        guard phase == .connected, let state, state.connected else { return nil }
        return state
    }

    // MARK: - From the link

    private func receive(_ update: LinkUpdate) {
        switch update {
        case .phase(let p):
            phase = p
            if p != .connected {
                if page != .settings { page = .home }
                picked = [:]
                stopFinding(tell: false)
            }
            onMenuBarChange?()
        case .devices(let d):
            devices = d
        case .state(let new):
            let old = state
            guard new != old else { return }
            state = new
            for (key, value) in picked where current(key, in: new)?.on == value { unpick(key) }
            if let n = new.notice, n.seq != old?.notice?.seq, old != nil {
                picked = [:]
                show(banner: n.text)
            }
            if let old, old.connected, new.needsEar > old.needsEar {
                show(banner: "Put an earbud in your ear to change noise control.")
            }
            onMenuBarChange?()
        case .log(let lines):
            log.append(contentsOf: lines)
            if log.count > 400 { log.removeFirst(log.count - 300) }
        }
    }

    // MARK: - Connection

    func connect(_ id: UInt64? = nil) { link?.post(.connect(id)) }
    func disconnect() { link?.post(.disconnect) }
    func nudge() { link?.post(.nudge) }

    // MARK: - Commands

    private func send(_ command: [String: Any]) { link?.post(.command(Core.json(command))) }

    func setNoise(_ mode: String) { send(["c": "anc", "mode": mode]) }

    /// The ANC button: the last level used, else Smart, else the first.
    func turnOnAnc() {
        guard let levels = buds?.noise.levels, !levels.isEmpty else { return }
        let ids = levels.map(\.id)
        let last = prefs.lastAncLevel.flatMap { ids.contains($0) ? $0 : nil }
        setNoise(last ?? (ids.contains("ANC-Smart") ? "ANC-Smart" : ids[0]))
    }

    private func current(_ key: SwitchKey, in s: BudsState?) -> BudsState.Switch? {
        guard let s else { return nil }
        switch key {
        case .game: return s.game
        case .dual: return s.dual
        case .wear: return s.wear
        case .personalAnc: return s.personalAnc
        case .bass: return s.bass
        }
    }

    func isOn(_ key: SwitchKey) -> Bool { picked[key] ?? current(key, in: state)?.on ?? false }

    func set(_ key: SwitchKey, _ on: Bool) {
        guard on != isOn(key) else { return }
        picked[key] = on
        pickTimers[key]?.cancel()
        // No confirmation: show what the earbuds last reported.
        pickTimers[key] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { self?.unpick(key) }
        }
        switch key {
        case .game: send(["c": "lowLatency", "on": on])
        case .dual: send(["c": "dual", "on": on])
        case .wear: send(["c": "features", "list": [[4, on]]])
        case .personalAnc: send(["c": "features", "list": [[12, on]]])
        case .bass: send(["c": "bassWave", "on": on])
        }
    }

    private func unpick(_ key: SwitchKey) {
        picked[key] = nil
        pickTimers[key]?.cancel()
        pickTimers[key] = nil
    }

    func setBassLevel(_ level: Int) { send(["c": "bassLevel", "level": level, "band": 0]) }
    func selectPreset(_ id: Int) { send(["c": "eqBuiltIn", "id": id]) }

    func savePreset(_ p: BudsState.CustomPreset, gains: [Int]) {
        send(["c": "eqSave", "preset": ["id": p.id, "name": p.name, "freqs": p.freqs, "gains": gains, "tag": p.tag]])
    }

    func createPreset() {
        guard let eq = buds?.eq, eq.canCreate else { return }
        let used = Set(eq.custom.map(\.name))
        let name = (1...20).map { "Custom \($0)" }.first { !used.contains($0) } ?? "Custom"
        send(["c": "eqCreate", "preset": ["id": 0, "name": name, "freqs": eq.freqs,
            "gains": [Int](repeating: 0, count: eq.freqs.count), "tag": [-6, 6]]])
    }

    func deletePreset(_ p: BudsState.CustomPreset) {
        send(["c": "eqDelete", "preset": ["id": p.id, "name": p.name, "freqs": p.freqs, "gains": p.gains, "tag": p.tag]])
    }

    func setGesture(bud: Int, act: Int, fn: Int) { send(["c": "gesture", "dev": bud, "act": act, "fn": fn]) }

    func setHoldCycle(_ choices: [BudsState.HoldChoice], toggling: BudsState.HoldChoice) {
        let mask = choices.reduce(0) { sum, c in
            let on = c.bit == toggling.bit ? !c.on : c.on
            return on ? sum | (1 << c.bit) : sum
        }
        send(["c": "holdCycle", "mask": mask])
    }

    func host(_ h: BudsState.Host, _ action: String) { send(["c": "deviceAct", "mac": h.mac, "act": action]) }

    func open(_ p: Page) {
        page = p
        if p == .controls { send(["c": "controlsReads", "types": [1]]) }
        if p == .devices { send(["c": "dualReads", "preferred": buds?.devices.priority ?? false]) }
    }

    // MARK: - Find

    /// The tone is loud: it stops by itself after 20 s, and with the link.
    func startFinding() {
        guard buds?.find == true, !finding else { return }
        finding = true
        send(["c": "find", "on": true])
        findTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            if !Task.isCancelled { self?.stopFinding(tell: true) }
        }
    }

    func stopFinding(tell: Bool) {
        guard finding else { return }
        finding = false
        findTimer?.cancel()
        findTimer = nil
        if tell { send(["c": "find", "on": false]) }
    }

    // MARK: - App

    func show(banner text: String) {
        banner = text
        bannerTimer?.cancel()
        bannerTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { self?.banner = nil }
        }
    }

    func panelOpened() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
        nudge()
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            show(banner: "macOS didn't change the login item: \(error.localizedDescription)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func copyLog() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let head = "Aero Buds \(version), \(ProcessInfo.processInfo.operatingSystemVersionString), \(state?.model ?? "no model"), firmware \(state?.firmware ?? "?")"
        let text = ([head] + log.map { "\($0.time) \($0.dir) \($0.text)" }).joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// Memory as Activity Monitor counts it.
func memoryFootprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { p in
        p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
}
