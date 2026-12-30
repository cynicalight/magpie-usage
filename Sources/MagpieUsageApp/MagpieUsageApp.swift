import AppKit
import MagpieUsageCore
import SwiftUI

/// Borderless floating frosted-glass NSPanel matching `yetone/magpie`'s macOS tray panel.
final class FrostedTrayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@main
@MainActor
final class MagpieUsageAppMain: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var panel: FrostedTrayPanel?
    private var settingsWindow: NSWindow?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var viewModel: UsageViewModel?

    static func main() {
        let app = NSApplication.shared
        let delegate = MagpieUsageAppMain()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let vm = UsageViewModel()
        self.viewModel = vm

        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = Self.makeRingGaugeImage(fraction: nil, severity: .unknown)
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(togglePanel(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Magpie Usage"
        }
        self.statusItem = statusItem

        vm.onStatusBarUpdate = { [weak self] state in
            self?.applyStatusBarState(state)
        }

        buildFrostedPanel(viewModel: vm)
        vm.refreshAll()
    }

    // MARK: - Frosted Glass Tray Panel (behindWindow NSVisualEffectView)

    private func buildFrostedPanel(viewModel vm: UsageViewModel) {
        let panelWidth: CGFloat = 440
        let panelHeight: CGFloat = 560

        let p = FrostedTrayPanel(
            contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.hidesOnDeactivate = false

        let effectView = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight))
        effectView.material = .popover
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 12
        effectView.layer?.masksToBounds = true
        effectView.autoresizingMask = [.width, .height]

        let rootView = QuickPanelView(
            model: vm,
            onOpenSettings: { [weak self] in self?.openSettings() },
            onQuit: { NSApplication.shared.terminate(nil) }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = effectView.bounds
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor

        effectView.addSubview(hostingView)
        p.contentView = effectView
        self.panel = p
    }

    @objc private func togglePanel(_ sender: Any?) {
        guard let panel else { return }
        if panel.isVisible {
            closePanel()
        } else {
            showPanel()
        }
    }

    private func showPanel() {
        guard let panel, let button = statusItem?.button, let buttonWindow = button.window else { return }

        // Compute ideal height up to 560pt.
        let panelWidth: CGFloat = 440
        let idealHeight = min(max(panel.contentView?.fittingSize.height ?? 520, 320), 560)
        let buttonRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))

        let screenFrame = buttonWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var x = round(buttonRect.midX - panelWidth / 2)
        x = max(screenFrame.minX + 8, min(x, screenFrame.maxX - panelWidth - 8))
        let y = round(buttonRect.minY - idealHeight - 6)

        panel.setFrame(NSRect(x: x, y: y, width: panelWidth, height: idealHeight), display: true)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)

        installDismissMonitors()
    }

    private func closePanel() {
        panel?.orderOut(nil)
        removeDismissMonitors()
    }

    private func installDismissMonitors() {
        removeDismissMonitors()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.closePanel()
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                self?.closePanel()
                return nil
            }
            return event
        }
    }

    private func removeDismissMonitors() {
        if let m = globalClickMonitor {
            NSEvent.removeMonitor(m)
            globalClickMonitor = nil
        }
        if let m = localKeyMonitor {
            NSEvent.removeMonitor(m)
            localKeyMonitor = nil
        }
    }

    // MARK: - Menu Bar Ring Gauge Icon

    private func applyStatusBarState(_ state: StatusBarDisplayState) {
        guard let button = statusItem?.button else { return }
        button.image = Self.makeRingGaugeImage(fraction: state.ringFraction, severity: state.severity)
        if let label = state.label, !label.isEmpty {
            let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            button.attributedTitle = NSAttributedString(
                string: " \(label)",
                attributes: [.font: font]
            )
        } else {
            button.title = ""
        }
    }

    /// Crisp 18x18 vector circular progress ring gauge for the macOS menu bar (`NSStatusItem`).
    /// Uses monochrome template rendering when healthy/idle so it adapts natively to macOS Light & Dark menu bars,
    /// and subtle semantic amber/red stroke when quota is low.
    private static func makeRingGaugeImage(fraction: Double?, severity: QuotaSeverity) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let useColorTint = (severity == .warning || severity == .critical)

        let image = NSImage(size: size, flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY)
            let radius: CGFloat = 6.2
            let lineWidth: CGFloat = 2.0

            let trackColor: NSColor
            let arcColor: NSColor
            if useColorTint {
                let semantic = severity == .critical ? NSColor.systemRed : NSColor.systemOrange
                trackColor = semantic.withAlphaComponent(0.26)
                arcColor = semantic
            } else {
                trackColor = NSColor.black.withAlphaComponent(0.25)
                arcColor = NSColor.black
            }

            // Full subtle circular track
            let trackPath = NSBezierPath()
            trackPath.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360, clockwise: false)
            trackPath.lineWidth = lineWidth
            trackColor.setStroke()
            trackPath.stroke()

            if let fraction {
                let clamped = min(max(fraction, 0.0), 1.0)
                if clamped > 0.005 {
                    let startAngle: CGFloat = 90.0
                    let endAngle: CGFloat = startAngle - CGFloat(clamped * 360.0)
                    let arcPath = NSBezierPath()
                    arcPath.appendArc(
                        withCenter: center,
                        radius: radius,
                        startAngle: startAngle,
                        endAngle: endAngle,
                        clockwise: true
                    )
                    arcPath.lineWidth = lineWidth
                    arcPath.lineCapStyle = .round
                    arcColor.setStroke()
                    arcPath.stroke()
                }
            } else {
                // Idle / loading: crisp center dot inside the ring
                let dot = NSBezierPath(ovalIn: NSRect(x: center.x - 1.6, y: center.y - 1.6, width: 3.2, height: 3.2))
                arcColor.withAlphaComponent(0.65).setFill()
                dot.fill()
            }
            return true
        }

        image.isTemplate = !useColorTint
        return image
    }

    // MARK: - Modern Frosted-Sidebar Settings Window

    private func openSettings() {
        closePanel()
        guard let vm = viewModel else { return }

        if let window = settingsWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: SettingsView(model: vm))
        let window = NSWindow(contentViewController: hosting)
        window.title = "Magpie Usage Settings"
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isMovableByWindowBackground = true
        window.setContentSize(NSSize(width: 660, height: 470))
        window.center()
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.settingsWindow = window
    }
}
