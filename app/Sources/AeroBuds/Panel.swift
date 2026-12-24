import AppKit
import SwiftUI

/// The window under the menu bar icon. One blurred backdrop, one hosting view, made once and kept for the app's life:
/// closing only hides it, so there is no teardown to go wrong.
@MainActor
final class Panel: NSPanel {
    static let width: CGFloat = 320
    private static let radius: CGFloat = 14

    private var outsideClicks: Any?
    private var top: CGFloat = 0
    private var hiddenAt: TimeInterval = 0
    var onHide: (() -> Void)?

    init(model: AppModel) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 300),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        animationBehavior = .none

        let backdrop = NSVisualEffectView()
        backdrop.material = .popover
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.maskImage = Self.mask(radius: Self.radius)

        let root = PanelView(model: model) { [weak self] height in
            // After this layout pass, never inside it.
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.fit(height) } }
        }
        let host = NSHostingView(rootView: root)
        // The panel sets its own size.
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        host.frame = backdrop.bounds
        backdrop.addSubview(host)
        contentView = backdrop
    }

    // A borderless window takes no keys unless it says so.
    override var canBecomeKey: Bool { true }

    private static func mask(radius r: CGFloat) -> NSImage {
        let side = r * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        image.resizingMode = .stretch
        return image
    }

    private func fit(_ height: CGFloat) {
        let h = height.rounded(.up)
        guard h > 1, abs(h - frame.height) > 0.5 else { return }
        let y = isVisible ? top - h : frame.maxY - h
        setFrame(NSRect(x: frame.minX, y: y, width: Self.width, height: h), display: true)
    }

    /// The same click can reach the outside-click monitor first and the icon second: that click closes, not reopens.
    var justHidden: Bool { ProcessInfo.processInfo.systemUptime - hiddenAt < 0.25 }

    func show(under button: NSStatusBarButton) {
        guard let window = button.window else { return }
        let icon = window.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? icon
        top = icon.minY - 6
        let x = min(max(icon.midX - Self.width / 2, screen.minX + 8), screen.maxX - Self.width - 8)
        setFrameOrigin(NSPoint(x: x, y: top - frame.height))
        contentView?.layoutSubtreeIfNeeded()
        makeKeyAndOrderFront(nil)
        if outsideClicks == nil {
            outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.hide() }
            }
        }
    }

    func hide() {
        if let m = outsideClicks {
            NSEvent.removeMonitor(m)
            outsideClicks = nil
        }
        guard isVisible else { return }
        hiddenAt = ProcessInfo.processInfo.systemUptime
        orderOut(nil)
        onHide?()
    }

    /// Escape.
    override func cancelOperation(_ sender: Any?) { hide() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { hide() } else { super.keyDown(with: event) }
    }
}
