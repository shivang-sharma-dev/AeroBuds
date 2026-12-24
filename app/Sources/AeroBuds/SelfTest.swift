import AppKit
import SwiftUI

/// `AeroBuds --selftest [folder]`: runs the real link thread, core and views against simulated earbuds, with no
/// Bluetooth, and saves a picture of each page in the folder. The exit code is 0 when all passes.
@MainActor
enum SelfTest {
    private static var failed = 0

    private static func check(_ name: String, _ ok: Bool) {
        print("\(ok ? "PASS" : "FAIL")  \(name)")
        if !ok { failed += 1 }
    }

    /// Runs the main loop until `done`, at most `seconds`.
    @discardableResult
    private static func wait(_ seconds: Double, _ done: () -> Bool) -> Bool {
        let end = Date(timeIntervalSinceNow: seconds)
        while !done() {
            if Date() > end { return false }
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
        }
        return true
    }

    static func run(pictures: String?) -> Bool {
        setvbuf(stdout, nil, _IOLBF, 0)
        let suite = "com.local.aerobuds.selftest"
        guard let store = UserDefaults(suiteName: suite) else { print("FAIL  settings store"); return false }
        store.removePersistentDomain(forName: suite)
        defer { store.removePersistentDomain(forName: suite) }

        let world = SimWorld()
        let model = AppModel(world: world, prefs: Prefs(store))
        model.start()
        check("connects", wait(15) { model.phase == .connected && model.buds?.noise.current != nil })
        check("state decodes", !model.log.contains { $0.dir == "ERROR" })
        check("battery", model.buds?.left.level == 84 && model.buds?.box.level == 62)
        check("controls read", model.buds?.gestures.read == true && model.buds?.gestures.rows.count == 4)

        for m in ["Off", "Transparency", "ANC-Light", "ANC-Medium", "ANC-Deep", "ANC-Smart"] {
            model.setNoise(m)
            check("noise \(m)", wait(5) { model.buds?.noise.current == m && model.buds?.noise.pending == nil })
        }
        let switches: [(SwitchKey, String)] = [(.game, "game mode"), (.dual, "dual connection"), (.wear, "wear"), (.bass, "BassWave"), (.personalAnc, "personalized ANC")]
        for (key, name) in switches {
            let to = !model.isOn(key)
            func reported() -> Bool? {
                guard let b = model.buds else { return nil }
                switch key {
                case .game: return b.game.on
                case .dual: return b.dual.on
                case .wear: return b.wear.on
                case .bass: return b.bass.on
                case .personalAnc: return b.personalAnc.on
                }
            }
            model.set(key, to)
            check("\(name) switches", wait(6) { reported() == to })
            model.set(key, !to)
            check("\(name) switches back", wait(6) { reported() == !to })
        }
        model.setBassLevel(-3)
        check("bass level", wait(5) { model.buds?.bassLevel == -3 })
        model.createPreset()
        check("custom preset", wait(5) { model.buds?.eq.custom.count == 1 })
        model.selectPreset(4)
        check("built-in preset", wait(5) { model.buds?.eq.current == 4 })
        model.setGesture(bud: 2, act: 3, fn: 1)
        check("gesture", wait(5) { model.buds?.gestures.rows.first { $0.act == 3 }?.right == 1 })

        testPanel(model)
        if let pictures { takePictures(model, in: pictures) }

        // The first version crashed here: links that end while the app reads, writes and closes.
        var recovered = 0
        for i in 0..<10 {
            for n in 0..<20 { model.setNoise(n % 2 == 0 ? "Off" : "ANC-Smart") }
            let before = world.opened
            if i % 2 == 0 {
                world.dropLink()
            } else {
                model.disconnect()
                model.connect()
            }
            model.setBassLevel(i % 5)
            if wait(15, { world.opened > before && model.phase == .connected && model.buds?.noise.current != nil }) { recovered += 1 }
        }
        check("recovers from 10 broken links (\(recovered))", recovered == 10)

        let start = Date()
        model.stop()
        check("stops in time", Date().timeIntervalSince(start) < 1.5)
        print(failed == 0 ? "SELFTEST PASSED" : "SELFTEST FAILED (\(failed))")
        return failed == 0
    }

    /// The real panel, before anything else draws, so the memory figures are the app's own.
    private static func testPanel(_ model: AppModel) {
        func report(_ when: String) -> Double {
            let mb = memoryFootprintMB()
            print(String(format: "INFO  memory %@: %.0f MB", when, mb))
            return mb
        }
        _ = report("before the panel opens")
        let panel = Panel(model: model)
        func openEveryPage(_ seconds: Double) {
            for p in Page.allCases {
                autoreleasepool {
                    model.page = p
                    panel.contentView?.layoutSubtreeIfNeeded()
                    panel.orderFront(nil)
                    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.002))
                    wait(seconds) { false }
                    panel.hide()
                }
            }
        }
        openEveryPage(0.3)
        wait(1) { false }
        let first = report("after every page opened once")
        for _ in 0..<100 { openEveryPage(0) }
        wait(1) { false }
        let last = report("after 500 more opens")
        check("no memory growth over 500 opens", last - first < 15)
        model.page = .home
    }

    private static func takePictures(_ model: AppModel, in folder: String) {
        for (look, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for page in Page.allCases {
                model.open(page)
                var height: CGFloat = 400
                let view = PanelView(model: model) { height = $0 }
                    .background(Color(nsColor: .windowBackgroundColor))
                let host = NSHostingView(rootView: view)
                host.sizingOptions = []
                let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: Panel.width, height: 900),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: name)
                window.contentView = host
                window.orderFront(nil)
                wait(0.4) { false }
                window.setContentSize(NSSize(width: Panel.width, height: height))
                wait(0.2) { false }
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    let url = URL(fileURLWithPath: folder).appendingPathComponent("\(page)-\(look).png")
                    do { try rep.representation(using: .png, properties: [:])?.write(to: url) } catch { print("INFO  no picture: \(error)") }
                }
                window.orderOut(nil)
            }
        }
        model.page = .home
    }
}
