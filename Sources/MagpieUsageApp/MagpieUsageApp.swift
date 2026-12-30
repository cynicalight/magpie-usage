import AppKit
import MagpieUsageCore
import SwiftUI

/// Borderless floating frosted-glass NSPanel matching `yetone/magpie`'s macOS tray panel.
final class FrostedTrayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // WindowServer composites behind-window material separately from the view layer.
    // Stretch only the center strip, preserving the continuous corners at any height.
    static func materialMask() -> NSImage {
        let inset = MagpieTheme.panelRadius * 2
        let side = inset * 2 + 1
        let size = NSSize(width: side, height: side)
        let path = MagpieTheme.panelShape.path(in: CGRect(origin: .zero, size: size)).cgPath
        let mask = NSImage(size: size, flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(path)
            context.setFillColor(NSColor.black.cgColor)
            context.fillPath()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset)
        mask.resizingMode = .stretch
        return mask
    }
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
    private var showOnReady = !CommandLine.arguments.contains("--silent")

    static func main() {
        let app = NSApplication.shared
        let delegate = MagpieUsageAppMain()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            await BrandIconLoader.prepare()
            start(await UsageViewModel())
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // A reopen can arrive while the icons and configuration are still loading.
        if viewModel == nil { showOnReady = true } else { openSettings() }
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let write = viewModel?.configWrite else { return .terminateNow }
        Task {
            await write.value
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func start(_ vm: UsageViewModel) {
        self.viewModel = vm

        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePanel(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Magpie Usage"
        }
        self.statusItem = statusItem
        applyStatusBarState(vm.statusBarState)

        vm.onStatusBarUpdate = { [weak self] state in
            self?.applyStatusBarState(state)
        }

        applyAppearance(vm.config.appearance)
        vm.onAppearanceChange = { [weak self] in self?.applyAppearance($0) }
        buildFrostedPanel(viewModel: vm)
        if showOnReady {
            openSettings()
            // LSUIElement launches can leave the previous app active despite activate().
            // Ask Launch Services once, never from the reopen delegate it calls back.
            if !NSApp.isActive, Bundle.main.bundleURL.pathExtension == "app" {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                configuration.createsNewApplicationInstance = false
                NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
            }
        }
        vm.refreshAll()
    }

    private func applyAppearance(_ mode: AppAppearance) {
        switch mode {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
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
        effectView.material = .underWindowBackground
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.backgroundColor = NSColor.clear.cgColor
        effectView.layer?.cornerRadius = MagpieTheme.panelRadius
        effectView.layer?.cornerCurve = .continuous
        effectView.layer?.masksToBounds = true
        effectView.maskImage = FrostedTrayPanel.materialMask()
        effectView.autoresizingMask = [.width, .height]

        let rootView = QuickPanelView(
            model: vm,
            onHeight: { [weak p] height in
                guard let p else { return }
                let maxHeight = min(560, (p.screen?.visibleFrame.height ?? 580) - 20)
                let height = min(maxHeight, max(220, ceil(height)))
                guard p.frame.height != height else { return }
                var rect = p.frame
                rect.origin.y = rect.maxY - height
                rect.size.height = height
                p.setFrame(rect, display: true)
                p.invalidateShadow()
            },
            onOpenSettings: { [weak self] in self?.openSettings() },
            onQuit: { NSApplication.shared.terminate(nil) }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.sizingOptions = []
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

        let panelWidth = panel.frame.width
        let buttonRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))

        let screenFrame = buttonWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var x = round(buttonRect.midX - panelWidth / 2)
        x = max(screenFrame.minX + 8, min(x, screenFrame.maxX - panelWidth - 8))
        let top = min(buttonRect.minY, screenFrame.maxY) - 6
        let idealHeight = min(panel.frame.height, top - screenFrame.minY - 8)
        let y = round(top - idealHeight)

        let frame = NSRect(x: x, y: y, width: panelWidth, height: idealHeight)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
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

    // MARK: - Menu bar provider

    private var lastCells: [MenuBarCell]?
    private var lastBird = false

    private func applyStatusBarState(_ cells: [MenuBarCell]) {
        let bird = viewModel?.config.menuBarBird == true
        guard let button = statusItem?.button, cells != lastCells || bird != lastBird else { return }
        lastCells = cells
        lastBird = bird
        let image = MenuBarImage.render(cells, showBird: bird)
        button.image = image
        viewModel?.menuBarImage = image
        button.imagePosition = .imageOnly
        let summary = cells.map { ([$0.name] + $0.rows).joined(separator: " ") }.joined(separator: "\n")
        button.toolTip = summary.isEmpty ? "Magpie Usage" : summary
        button.setAccessibilityLabel(button.toolTip)
    }

    // MARK: - Settings window

    private func openSettings() {
        guard let vm = viewModel else { return }
        // Give AppKit a key window before ordering out the panel.
        defer { closePanel() }

        if let window = settingsWindow {
            if NSApp.isHidden { NSApp.unhide(nil) }
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }

        let window = MainWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: min(500, (NSScreen.main?.visibleFrame.height ?? 760) * 0.85)),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.title = "Magpie Usage"
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
        window.titlebarSeparatorStyle = .none
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isMovableByWindowBackground = true
        window.contentMinSize = NSSize(width: 540, height: 380)
        let hosting = NSHostingView(rootView: SettingsView(model: vm))
        hosting.sizingOptions = []
        hosting.frame = window.contentView?.bounds ?? .zero
        hosting.autoresizingMask = [.width, .height]
        hosting.safeAreaRegions = []
        window.contentView = hosting
        window.center()
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        self.settingsWindow = window
    }
}

// Accessory apps have no Edit or Window menu to dispatch these equivalents.
private final class MainWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .option, .shift, .control]) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers {
        case "w": performClose(nil); return true
        case "a": firstResponder?.selectAll(nil); return true
        case "c": if let editor = firstResponder as? NSText { editor.copy(nil); return true }
        case "x": if let editor = firstResponder as? NSText { editor.cut(nil); return true }
        case "v": if let editor = firstResponder as? NSText { editor.paste(nil); return true }
        default: break
        }
        return super.performKeyEquivalent(with: event)
    }
}
