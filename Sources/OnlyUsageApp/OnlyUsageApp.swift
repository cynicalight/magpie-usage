import AppKit
import OnlyUsageCore
import SwiftUI

final class GlassTrayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private let frost = NSVisualEffectView()

    func setBackdropOpacity(_ opacity: Double) {
        frost.alphaValue = opacity
    }

    private var naturalHeight: CGFloat?
    private var maximumHeight: CGFloat = 0

    func position(at topLeft: NSPoint, above bottom: CGFloat) {
        maximumHeight = floor(topLeft.y - bottom)
        resize(at: topLeft)
    }

    func fitContent(height: CGFloat) {
        naturalHeight = height
        if isVisible { resize(at: NSPoint(x: frame.minX, y: frame.maxY)) }
    }

    private func resize(at topLeft: NSPoint) {
        let height = min(naturalHeight ?? maximumHeight, maximumHeight)
        let next = NSRect(x: topLeft.x, y: topLeft.y - height, width: frame.width, height: height)
        guard next != frame else { return }
        let resized = height != frame.height
        setFrame(next, display: false)
        if resized {
            // Reapply the stretchable corner mask at the new backing size.
            if let mask = frost.maskImage {
                frost.maskImage = nil
                frost.maskImage = mask
            }
            invalidateShadow()
        }
    }

    func install(_ root: QuickPanelView) {
        let bounds = NSRect(origin: .zero, size: contentRect(forFrameRect: frame).size)
        let container = NSView(frame: bounds)
        container.wantsLayer = true
        container.layer?.cornerRadius = MagpieTheme.panelRadius
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true
        frost.frame = bounds
        frost.material = .popover
        frost.blendingMode = .behindWindow
        frost.state = .active
        frost.autoresizingMask = [.width, .height]

        // WindowServer draws the behind-window blur separately from the clipped view hierarchy.
        let inset = MagpieTheme.panelRadius * 2
        let size = NSSize(width: inset * 2 + 1, height: inset * 2 + 1)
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
        frost.maskImage = mask

        let glass = NSGlassEffectView(frame: bounds)
        glass.style = .regular
        glass.tintColor = NSColor.windowBackgroundColor.withAlphaComponent(0.14)
        glass.cornerRadius = MagpieTheme.panelRadius
        glass.autoresizingMask = [.width, .height]
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        glass.contentView = host
        // Fade only the behind-window material, never the glass rim or foreground controls.
        container.addSubview(frost)
        container.addSubview(glass)
        contentView = container
    }
}

@main
@MainActor
final class OnlyUsageAppMain: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var panel: GlassTrayPanel?
    private var settingsWindow: NSWindow?
    private var globalClickMonitor: Any?
    private var localDismissMonitor: Any?
    private var viewModel: UsageViewModel?
    private var showOnReady = !CommandLine.arguments.contains("--silent")

    static func main() {
        let app = NSApplication.shared
        let delegate = OnlyUsageAppMain()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do { try await Task.detached { try ConfigStore.migrateLegacy() }.value }
            catch {
                let alert = NSAlert(error: error)
                alert.messageText = "Could not migrate settings to Only Usage"
                alert.runModal()
                NSApp.terminate(nil)
                return
            }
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
            button.toolTip = "Only Usage"
        }
        self.statusItem = statusItem
        applyStatusBarState(vm.statusBarState)

        vm.onStatusBarUpdate = { [weak self] state in
            self?.applyStatusBarState(state)
        }

        applyAppearance(vm.config.appearance)
        vm.onAppearanceChange = { [weak self] in self?.applyAppearance($0) }
        buildPanel(viewModel: vm)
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
        Task { _ = await vm.scanEnvironment() }
    }

    private func applyAppearance(_ mode: AppAppearance) {
        let appearance: NSAppearance? = switch mode {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
        NSApp.appearance = appearance
        panel?.appearance = appearance
        settingsWindow?.appearance = appearance
    }

    private func buildPanel(viewModel vm: UsageViewModel) {
        let panelWidth: CGFloat = 600
        let panelHeight = NSScreen.main?.visibleFrame.height ?? 600
        let p = GlassTrayPanel(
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

        let root = QuickPanelView(
            model: vm,
            onOpenSettings: { [weak self] in self?.openSettings() },
            onHeightChange: { [weak p] height in
                DispatchQueue.main.async { [weak p] in p?.fitContent(height: height) }
            },
            onOpacityChange: { [weak p] in p?.setBackdropOpacity($0) }
        )
        p.appearance = NSApp.appearance
        p.install(root)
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
        guard let panel, positionPanel(panel) else { return }
        viewModel?.readTokenHistory()
        panel.makeKeyAndOrderFront(nil)
        installDismissMonitors()
    }

    @discardableResult
    private func positionPanel(_ panel: GlassTrayPanel) -> Bool {
        guard let button = statusItem?.button, let buttonWindow = button.window else { return false }

        let panelWidth = panel.frame.width
        let buttonRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))

        let screenFrame = buttonWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var x = round(buttonRect.midX - panelWidth / 2)
        x = max(screenFrame.minX + 8, min(x, screenFrame.maxX - panelWidth - 8))
        let top = min(buttonRect.minY, screenFrame.maxY) - 6
        panel.position(at: NSPoint(x: x, y: top), above: screenFrame.minY + 8)
        return true
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        if let panel, panel.isVisible { positionPanel(panel) }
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
        localDismissMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            if event.type == .keyDown {
                if event.keyCode == 53 {
                    self?.closePanel()
                    return nil
                }
            } else if let self, let window = event.window, window === self.settingsWindow,
                      self.viewModel?.previewingAppearance != true {
                self.closePanel()
            }
            return event
        }
    }

    private func removeDismissMonitors() {
        if let m = globalClickMonitor {
            NSEvent.removeMonitor(m)
            globalClickMonitor = nil
        }
        if let m = localDismissMonitor {
            NSEvent.removeMonitor(m)
            localDismissMonitor = nil
        }
    }

    // MARK: - Menu bar provider

    private var lastCells: [MenuBarCell]?
    private var lastShowIcon = false

    private func applyStatusBarState(_ cells: [MenuBarCell]) {
        let showIcon = viewModel?.config.menuBarBird == true
        guard let button = statusItem?.button, cells != lastCells || showIcon != lastShowIcon else { return }
        lastCells = cells
        lastShowIcon = showIcon
        let image = MenuBarImage.render(cells, showIcon: showIcon)
        button.image = image
        viewModel?.menuBarImage = image
        button.imagePosition = .imageOnly
        let summary = cells.map { ([$0.name] + $0.rows).joined(separator: " ") }.joined(separator: "\n")
        button.toolTip = summary.isEmpty ? "Only Usage" : summary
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
            contentRect: NSRect(x: 0, y: 0, width: 640, height: min(560, (NSScreen.main?.visibleFrame.height ?? 760) * 0.85)),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.appearance = NSApp.appearance
        window.title = "Only Usage"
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
