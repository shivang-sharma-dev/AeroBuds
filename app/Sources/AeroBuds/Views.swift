import SwiftUI

// MARK: - Parts

/// A flat group. No blur of its own: the panel has the only one.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct SwitchRow: View {
    let title: String
    var detail: String?
    let isOn: Bool
    let set: (Bool) -> Void

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            Toggle(title, isOn: Binding(get: { isOn }, set: set))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
        }
    }
}

struct ChoiceBar: View {
    struct Choice: Identifiable {
        let id: String
        let label: String
    }
    let choices: [Choice]
    let selected: String?
    let pick: (String) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(choices) { c in
                let on = c.id == selected
                Button { pick(c.id) } label: {
                    Text(c.label)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 26)
                        .background(on ? Color.accentColor : Color.primary.opacity(0.07),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .foregroundStyle(on ? Color.white : Color.primary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

struct LinkRow: View {
    let title: String
    let detail: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack {
                Text(title)
                Spacer(minLength: 8)
                Text(detail).foregroundStyle(.secondary).lineLimit(1)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Panel

struct PanelView: View {
    let model: AppModel
    let resized: (CGFloat) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let text = model.banner {
                Text(text)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            if model.page == .settings {
                SettingsPage(model: model)
            } else if let buds = model.buds {
                switch model.page {
                case .sound: SoundPage(model: model, buds: buds)
                case .controls: ControlsPage(model: model, buds: buds)
                case .devices: DevicesPage(model: model, buds: buds)
                default: HomePage(model: model, buds: buds)
                }
            } else {
                NoLinkPage(model: model)
            }
        }
        .font(.body)
        .padding(14)
        .frame(width: Panel.width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { g in
            Color.clear
                .onAppear { resized(g.size.height) }
                .onChange(of: g.size.height) { _, h in resized(h) }
        })
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var header: some View {
        HStack(spacing: 6) {
            if model.page == .home {
                Text(model.buds?.name ?? "Aero Buds").font(.headline).lineLimit(1)
                Spacer(minLength: 8)
                Button { model.open(.settings) } label: {
                    Image(systemName: "gearshape").frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Settings")
            } else {
                Button { model.open(.home) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").font(.body.weight(.semibold))
                        Text(model.page.title).font(.headline)
                    }
                    .frame(minHeight: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back from \(model.page.title)")
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - Not connected

struct NoLinkPage: View {
    let model: AppModel

    private var known: [PairedDevice] { model.devices.filter(\.supported) }

    var body: some View {
        Card {
            switch model.phase {
            case .denied:
                Text("Aero Buds needs Bluetooth").font(.headline)
                Text("Turn it on for Aero Buds in System Settings, under Privacy & Security > Bluetooth. Then open the app again.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Bluetooth privacy settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") {
                        NSWorkspace.shared.open(url)
                    }
                }
            case .connecting(let name):
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Connecting to \(name)…")
                }
            case .connected:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading the earbuds…")
                }
            case .paused:
                Text("Disconnected").font(.headline)
                Text("Aero Buds stays off your earbuds until you connect again. Their audio isn't affected.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                connectButtons
            case .waiting(let why):
                Text(known.isEmpty ? "No supported earbuds" : "Waiting for your earbuds").font(.headline)
                Text(why ?? (known.isEmpty
                    ? "Pair your OnePlus, OPPO or realme earbuds with this Mac in System Settings > Bluetooth."
                    : "Aero Buds connects by itself when they connect to this Mac."))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                connectButtons
            }
        }
    }

    @ViewBuilder private var connectButtons: some View {
        ForEach(known) { d in
            Button { model.connect(d.id) } label: {
                Text("Connect \(d.name)").lineLimit(1).frame(maxWidth: .infinity)
            }
            .controlSize(.large)
        }
    }
}

// MARK: - Home

struct HomePage: View {
    let model: AppModel
    let buds: BudsState
    @State private var askFind = false

    var body: some View {
        Card {
            HStack(spacing: 14) {
                BatteryCell(title: "Left", cell: buds.left)
                BatteryCell(title: "Right", cell: buds.right)
                BatteryCell(title: "Case", cell: buds.box)
            }
        }
        if buds.noise.shown { noise }
        if buds.game.shown || buds.wear.shown {
            Card {
                if buds.game.shown {
                    SwitchRow(title: "Game mode", detail: "Lower audio delay", isOn: model.isOn(.game)) { model.set(.game, $0) }
                }
                if buds.wear.shown {
                    SwitchRow(title: "Pause when taken out", isOn: model.isOn(.wear)) { model.set(.wear, $0) }
                }
            }
        }
        Card {
            if buds.eq.shown || buds.bass.shown {
                LinkRow(title: "Sound", detail: soundDetail) { model.open(.sound) }
            }
            if buds.controls {
                LinkRow(title: "Controls", detail: "Taps and holds") { model.open(.controls) }
            }
            if buds.dual.shown {
                LinkRow(title: "Connected devices", detail: model.isOn(.dual) ? "Dual on" : "Dual off") { model.open(.devices) }
            }
        }
        if buds.find { find }
    }

    private var soundDetail: String {
        buds.eq.presets.first { $0.id == buds.eq.current }?.label ?? buds.eq.custom.first(where: \.selected)?.name ?? ""
    }

    private var noise: some View {
        let active = buds.noise.active
        let levels = buds.noise.levels
        let anc = active?.hasPrefix("ANC") == true
        let others = buds.noise.modes.filter { !$0.id.hasPrefix("ANC") }
        let main = ["Off", "Transparency", "Adaptive"].compactMap { id in others.first { $0.id == id } }
        var choices = main.map { ChoiceBar.Choice(id: $0.id, label: $0.label) }
        if !levels.isEmpty { choices.append(ChoiceBar.Choice(id: "ANC", label: "ANC")) }
        let depths = levels.map { ChoiceBar.Choice(id: $0.id, label: $0.label) }
        return Card {
            ChoiceBar(choices: choices, selected: anc ? "ANC" : active) { id in
                if id != "ANC" { model.setNoise(id) } else if !anc { model.turnOnAnc() }
            }
            if anc && levels.count > 1 {
                ChoiceBar(choices: depths, selected: active) { model.setNoise($0) }
            }
        }
    }

    @ViewBuilder private var find: some View {
        if model.finding {
            Button { model.stopFinding(tell: true) } label: { Text("Stop the sound").frame(maxWidth: .infinity) }
                .controlSize(.large)
        } else if askFind {
            Card {
                Text(buds.anyInEar ? "An earbud is in your ear. Take it out first: the sound is loud." : "The earbuds will play a loud sound.")
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Cancel") { askFind = false }
                    Spacer()
                    Button("Play sound") {
                        askFind = false
                        model.startFinding()
                    }
                    .disabled(buds.anyInEar)
                }
            }
        } else {
            Button { askFind = true } label: { Text("Find my earbuds").frame(maxWidth: .infinity) }
                .controlSize(.large)
        }
    }
}

struct BatteryCell: View {
    let title: String
    let cell: BudsState.Cell

    private var place: String {
        if cell.charging { return "Charging" }
        switch cell.place {
        case "ear": return "In ear"
        case "case": return "In case"
        case "out": return "Out"
        default: return " "
        }
    }

    private var color: Color {
        guard let level = cell.level, !cell.charging else { return .green }
        return level <= 10 ? .red : (level <= 20 ? .orange : .green)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(cell.level.map { "\($0)%" } ?? "–").font(.title2.weight(.semibold)).monospacedDigit()
            Capsule().fill(Color.primary.opacity(0.12))
                .frame(height: 4)
                .overlay(alignment: .leading) {
                    GeometryReader { g in
                        Capsule().fill(color).frame(width: g.size.width * CGFloat(cell.level ?? 0) / 100)
                    }
                }
            Text(place).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Sound

struct SoundPage: View {
    let model: AppModel
    let buds: BudsState
    @State private var bass: Double?
    @State private var editing: Int?

    var body: some View {
        if buds.bass.shown {
            Card {
                SwitchRow(title: "BassWave", isOn: model.isOn(.bass)) { model.set(.bass, $0) }
                if model.isOn(.bass) {
                    let value = bass ?? Double(buds.bassLevel)
                    HStack(spacing: 10) {
                        Slider(value: Binding(get: { value }, set: { bass = $0 }), in: -5...5, step: 1, onEditingChanged: { dragging in
                            // One write, when the drag ends.
                            if !dragging, let b = bass { model.setBassLevel(Int(b)) }
                        })
                        Text(signed(Int(value))).monospacedDigit().frame(width: 28, alignment: .trailing)
                    }
                    .onChange(of: buds.bassLevel) { bass = nil }
                }
            }
        }
        if buds.eq.shown {
            Card {
                Text("Equalizer").font(.headline)
                if !buds.eq.presets.isEmpty {
                    ChoiceBar(choices: buds.eq.presets.map { ChoiceBar.Choice(id: String($0.id), label: $0.label) },
                              selected: buds.eq.current.map(String.init)) { id in
                        if let n = Int(id) { model.selectPreset(n) }
                    }
                }
                ForEach(buds.eq.custom) { p in customRow(p) }
                if buds.eq.canCreate {
                    Button("Add a custom preset") { model.createPreset() }
                }
            }
        }
        if buds.personalAnc.shown {
            Card {
                SwitchRow(title: "Personalized ANC", detail: "Uses the ear scan stored on the earbuds",
                          isOn: model.isOn(.personalAnc)) { model.set(.personalAnc, $0) }
            }
        }
    }

    @ViewBuilder private func customRow(_ p: BudsState.CustomPreset) -> some View {
        HStack(spacing: 8) {
            Button { model.savePreset(p, gains: p.gains) } label: {
                HStack(spacing: 6) {
                    Image(systemName: p.selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(p.selected ? Color.accentColor : Color.secondary)
                    Text(p.name.isEmpty ? "Custom" : p.name).lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer(minLength: 8)
            Button(editing == p.id ? "Done" : "Edit") { editing = editing == p.id ? nil : p.id }
            Button("Delete", role: .destructive) { model.deletePreset(p) }
        }
        .controlSize(.small)
        if editing == p.id {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(zip(p.freqs, p.gains).enumerated()), id: \.offset) { i, band in
                    GainBar(freq: band.0, gain: band.1) { g in
                        var gains = p.gains
                        if gains.indices.contains(i) { gains[i] = g }
                        model.savePreset(p, gains: gains)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }
}

func signed(_ n: Int) -> String { n > 0 ? "+\(n)" : "\(n)" }

/// One band: drag up or down, -6 to +6 dB. It writes once, when the drag ends.
struct GainBar: View {
    let freq: Int
    let gain: Int
    let commit: (Int) -> Void
    @State private var draft: Int?

    private static let height: CGFloat = 96
    private var value: Int { draft ?? gain }
    private var label: String { freq >= 1000 ? "\(freq / 1000)k" : "\(freq)" }

    var body: some View {
        let part = CGFloat(value + 6) / 12
        VStack(spacing: 4) {
            Text(signed(value)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            ZStack(alignment: .bottom) {
                Capsule().fill(Color.primary.opacity(0.12)).frame(width: 6)
                Capsule().fill(Color.accentColor).frame(width: 6, height: max(6, Self.height * part))
            }
            .frame(width: 30, height: Self.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { draft = Self.level($0.location.y) }
                .onEnded { v in
                    let g = Self.level(v.location.y)
                    draft = g
                    if g != gain { commit(g) } else { draft = nil }
                })
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: gain) { draft = nil }
        .accessibilityElement()
        .accessibilityLabel("\(freq) hertz")
        .accessibilityValue("\(value) decibels")
        .accessibilityAdjustableAction { d in
            let g = min(6, max(-6, gain + (d == .increment ? 1 : -1)))
            if g != gain { commit(g) }
        }
    }

    private static func level(_ y: CGFloat) -> Int {
        let part = 1 - min(1, max(0, y / height))
        return Int((part * 12).rounded()) - 6
    }
}

// MARK: - Controls

struct ControlsPage: View {
    let model: AppModel
    let buds: BudsState
    @State private var bud = 1

    var body: some View {
        let g = buds.gestures
        Picker("Earbud", selection: $bud) {
            Text("Left").tag(1)
            Text("Right").tag(2)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        Card {
            if !g.read {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading the controls…")
                }
            }
            ForEach(g.rows) { row in
                let now = bud == 1 ? row.left : row.right
                HStack {
                    Text(row.title)
                    Spacer(minLength: 8)
                    if let now {
                        Picker(row.title, selection: Binding(get: { now }, set: { model.setGesture(bud: bud, act: row.act, fn: $0) })) {
                            ForEach(row.options, id: \.fn) { Text($0.label).tag($0.fn) }
                        }
                        .labelsHidden()
                        .frame(width: 150)
                    } else {
                        Text("Not available").foregroundStyle(.secondary)
                    }
                }
            }
        }
        if let hold = g.hold {
            Card {
                Text("Press and hold switches between").font(.headline)
                let count = hold.choices.filter(\.on).count
                ForEach(hold.choices) { c in
                    Toggle(c.label, isOn: Binding(get: { c.on }, set: { _ in model.setHoldCycle(hold.choices, toggling: c) }))
                        // The earbuds need at least this many modes in the cycle.
                        .disabled(c.on && count <= hold.min)
                }
                Text("At least \(hold.min). This applies to both earbuds.").font(.caption).foregroundStyle(.secondary)
            }
        }
        if !g.calls.isEmpty {
            Card {
                Text("During a call").font(.headline)
                ForEach(Array(g.calls.enumerated()), id: \.offset) { _, c in
                    HStack {
                        Text(c.gesture)
                        Spacer()
                        Text(c.action).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

// MARK: - Devices

struct DevicesPage: View {
    let model: AppModel
    let buds: BudsState

    var body: some View {
        Card {
            SwitchRow(title: "Dual connection", detail: "Stay connected to two devices", isOn: model.isOn(.dual)) { model.set(.dual, $0) }
        }
        Card {
            if buds.devices.list.isEmpty { Text("The earbuds listed no devices.").foregroundStyle(.secondary) }
            ForEach(buds.devices.list) { h in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(h.name.isEmpty ? h.mac : h.name).lineLimit(1)
                        Text(h.thisDevice ? "This Mac" : (h.connected ? "Connected" : "Not connected"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if !h.thisDevice && buds.devices.manage {
                        Button(h.connected ? "Disconnect" : "Connect") { model.host(h, h.connected ? "disconnect" : "connect") }
                            .controlSize(.small)
                    }
                }
            }
        }
    }
}

// MARK: - Settings

struct SettingsPage: View {
    let model: AppModel
    @State private var showLog = false

    var body: some View {
        @Bindable var model = model
        Card {
            HStack {
                Text("Noise control on connect")
                Spacer(minLength: 8)
                Picker("Noise control on connect", selection: $model.noiseOnConnect) {
                    Text("No change").tag("keep")
                    Text("Last used").tag("last")
                    Divider()
                    ForEach(modes, id: \.0) { Text($0.1).tag($0.0) }
                }
                .labelsHidden()
                .frame(width: 124)
            }
            SwitchRow(title: "Battery in the menu bar", isOn: model.showPercent) { model.showPercent = $0 }
            SwitchRow(title: "Open at login", isOn: model.launchAtLogin) { model.setLaunchAtLogin($0) }
        }
        Card {
            HStack {
                Text("Firmware")
                Spacer()
                Text(model.buds?.firmware ?? "–").foregroundStyle(.secondary)
            }
            HStack {
                Text("Memory")
                Spacer()
                Text(String(format: "%.0f MB", memoryFootprintMB())).foregroundStyle(.secondary)
            }
            HStack {
                Button(showLog ? "Hide log" : "Show log") { showLog.toggle() }
                Spacer()
                Button("Copy log") { model.copyLog() }
            }
            .controlSize(.small)
            if showLog {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(model.log.suffix(120).reversed()) { l in
                            Text("\(l.time) \(l.dir) \(l.text)")
                                .font(.caption.monospaced())
                                .foregroundStyle(l.dir == "ERROR" ? Color.red : Color.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .frame(height: 160)
            }
        }
        HStack {
            if model.buds != nil { Button("Disconnect") { model.disconnect() } }
            Spacer()
            Button("Quit Aero Buds") { NSApp.terminate(nil) }
        }
    }

    private var modes: [(String, String)] {
        let live = model.buds?.noise.modes.map { ($0.id, $0.id.hasPrefix("ANC") ? "ANC \($0.label.lowercased())" : $0.label) } ?? []
        if !live.isEmpty { return live }
        // Not connected: at least the saved choice, so the picker is never blank.
        let base = [("Off", "Off"), ("Transparency", "Transparency")]
        let saved = model.noiseOnConnect
        if ["keep", "last"].contains(saved) || base.contains(where: { $0.0 == saved }) { return base }
        return base + [(saved, saved.replacingOccurrences(of: "ANC-", with: "ANC "))]
    }
}
