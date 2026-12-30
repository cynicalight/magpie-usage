import AppKit
import MagpieUsageCore
import SwiftUI

@main
@MainActor
final class MagpieUsageAppMain: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var settingsWindow: NSWindow?
    private var eventMonitor: Any?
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
            button.image = Self.makeStatusBarIcon()
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Magpie Usage"
        }
        self.statusItem = statusItem

        vm.onStatusBarUpdate = { [weak self] label in
            self?.updateStatusItemTitle(label)
        }

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        let rootView = QuickPanelView(
            model: vm,
            onOpenSettings: { [weak self] in self?.openSettings() },
            onQuit: { NSApplication.shared.terminate(nil) }
        )
        popover.contentViewController = NSHostingController(rootView: rootView)
        self.popover = popover

        // Perform one initial refresh on launch so data is ready when user opens the menu bar panel.
        vm.refreshAll()
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem?.button, let popover else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func updateStatusItemTitle(_ label: String?) {
        guard let button = statusItem?.button else { return }
        if let label, !label.isEmpty {
            let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            button.attributedTitle = NSAttributedString(
                string: " \(label)",
                attributes: [.font: font]
            )
        } else {
            button.title = ""
        }
    }

    private func openSettings() {
        popover?.performClose(nil)
        guard let vm = viewModel else { return }

        if let window = settingsWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: SettingsView(model: vm))
        let window = NSWindow(contentViewController: hosting)
        window.title = "Magpie Usage Settings"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.center()
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.settingsWindow = window
    }

    private static func makeStatusBarIcon() -> NSImage? {
        if let symbol = NSImage(systemSymbolName: "bird.fill", accessibilityDescription: "Magpie Usage") {
            let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
            let configured = symbol.withSymbolConfiguration(config) ?? symbol
            configured.isTemplate = true
            return configured
        }
        return nil
    }
}
