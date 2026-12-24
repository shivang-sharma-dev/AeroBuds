import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Kept for the app's life: `NSApplication` does not retain its delegate.
    static var shared: AppDelegate?

    private let model: AppModel
    private var item: NSStatusItem?
    private lazy var panel: Panel = {
        let p = Panel(model: model)
        p.onHide = { [weak self] in
            guard let self, self.model.page != .home else { return }
            self.model.page = .home
        }
        return p
    }()

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "earbuds", accessibilityDescription: "Aero Buds")
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        model.onMenuBarChange = { [weak self] in self?.refreshItem() }
        refreshItem()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
        model.start()
    }

    func applicationWillTerminate(_ notification: Notification) { model.stop() }

    @objc private func woke() { model.nudge() }

    private func refreshItem() {
        guard let button = item?.button else { return }
        let level = model.buds?.lowest
        button.title = model.showPercent ? (level.map { " \($0)%" } ?? "") : ""
        button.appearsDisabled = model.buds == nil
        button.toolTip = level.map { "\(model.state?.name ?? "Earbuds"): \($0)%" } ?? "Aero Buds"
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp { showMenu(sender); return }
        if panel.isVisible { panel.hide(); return }
        if panel.justHidden { return }
        model.panelOpened()
        panel.show(under: sender)
    }

    private func showMenu(_ button: NSStatusBarButton) {
        panel.hide()
        let menu = NSMenu()
        let connected = model.buds != nil
        let toggle = NSMenuItem(title: connected ? "Disconnect" : "Connect", action: #selector(toggleLink), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Aero Buds", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func toggleLink() {
        if model.buds != nil { model.disconnect() } else { model.connect() }
    }
}
