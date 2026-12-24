import AppKit

MainActor.assumeIsolated {
    let args = CommandLine.arguments
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)

    if let i = args.firstIndex(of: "--selftest") {
        exit(SelfTest.run(pictures: args.indices.contains(i + 1) ? args[i + 1] : nil) ? 0 : 1)
    }

    let demo = args.contains("--demo")
    // Two copies would fight over the earbuds' one control channel.
    if !demo, let id = Bundle.main.bundleIdentifier {
        let me = ProcessInfo.processInfo.processIdentifier
        if NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != me }) {
            exit(0)
        }
    }

    let prefs = demo ? Prefs(UserDefaults(suiteName: "com.local.aerobuds.demo") ?? .standard) : Prefs()
    let world: any World = demo ? SimWorld() : BluetoothWorld()
    let delegate = AppDelegate(model: AppModel(world: world, prefs: prefs))
    AppDelegate.shared = delegate
    app.delegate = delegate
    app.run()
}
