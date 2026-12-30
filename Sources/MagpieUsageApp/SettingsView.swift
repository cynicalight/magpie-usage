import MagpieUsageCore
import SwiftUI

struct SettingsView: View {
    let model: UsageViewModel
    @State private var sidebar = false
    @State private var providers = false
    @State private var section = "Allowances"
    @State private var editor: APIAccountConfig?
    private let pages = ["General", "Allowances", "About"]

    var body: some View {
        HStack(spacing: 0) {
            if sidebar {
                VStack(alignment: .leading, spacing: 0) {
                    sideToggle.padding(.leading, 86).frame(height: 50)
                    navButton("Providers", "square.stack", active: providers) { providers = true }
                    Spacer()
                    Divider().padding(.vertical, 8)
                    navButton("Settings", "gearshape", active: !providers) { providers = false }
                    if !providers {
                        ForEach(pages, id: \.self) { page in
                            navButton(page, nil, active: section == page) { section = page }.padding(.leading, 24)
                        }
                    }
                }.padding(.horizontal, 10).padding(.bottom, 10).frame(width: 184)
                MagpieTheme.line.frame(width: 0.5)
            }
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    if !sidebar { sideToggle }
                    if let bird = BrandIconLoader.trayBirdImage() { Image(nsImage: bird) }
                    Text("Magpie Usage").fontWeight(.semibold)
                    Spacer()
                    if !sidebar {
                        navButton("Providers", nil, active: providers) { providers = true }.fixedSize()
                        PanelAction(symbol: "gearshape", title: "Settings") { providers = false }
                    }
                }.padding(.leading, sidebar ? 16 : 96).padding(.trailing, 12).frame(height: 50)
                if providers {
                    ProvidersView(model: model, editor: $editor)
                } else {
                    if !sidebar {
                        HStack(spacing: 2) {
                            ForEach(pages, id: \.self) { page in
                                Button { section = page } label: {
                                    Text(page.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.55)
                                        .foregroundStyle(section == page ? MagpieTheme.fg : MagpieTheme.muted)
                                        .padding(.horizontal, 7).frame(height: 22)
                                        .background(section == page ? MagpieTheme.pill : .clear, in: RoundedRectangle(cornerRadius: 6))
                                }.buttonStyle(MagpieButton(.tile))
                            }
                            Spacer()
                        }.padding(.horizontal, 16).padding(.bottom, 8)
                    }
                    if section == "Allowances" { preview }
                    EdgeScrollView {
                        VStack(spacing: 8) {
                            switch section {
                            case "General": general
                            case "Allowances": allowances
                            default: about
                            }
                        }.padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 12)
                    }.id(section)
                }
            }
        }
        .buttonStyle(.plain)
        .background(MagpieTheme.settingsCanvas).foregroundStyle(MagpieTheme.fg).font(.system(size: 13))
        .disabled(editor != nil)
        .overlay {
            if let editor {
                ZStack {
                    Color.black.opacity(0.24).ignoresSafeArea()
                    ProviderEditor(model: model, initial: editor, close: { self.editor = nil }).id(editor.id)
                        .padding(.horizontal, 24).padding(.vertical, 16)
                }.padding(.top, 50)
            }
        }
    }

    private var sideToggle: some View {
        PanelAction(symbol: "sidebar.left", title: "Toggle sidebar") { sidebar.toggle() }
    }

    private func navButton(_ title: String, _ icon: String?, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).frame(width: 16) }
                Text(title)
                Spacer(minLength: 0)
            }.padding(.horizontal, 10).frame(height: icon == nil ? 26 : 30)
                .background(active ? MagpieTheme.pill : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
        }.buttonStyle(MagpieButton(.tile))
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Menu Bar Preview").font(.system(size: 12, weight: .medium)).foregroundStyle(MagpieTheme.muted)
            GeometryReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        Image(systemName: "apple.logo")
                        Spacer(minLength: 12)
                        if let image = model.menuBarImage {
                            Image(nsImage: image).renderingMode(.template).fixedSize().accessibilityLabel("Menu bar allowances")
                        }
                        Image(systemName: "wifi")
                        Image(systemName: "switch.2")
                        TimelineView(.everyMinute) { time in Text(time.date, style: .time).monospacedDigit() }
                    }.padding(.horizontal, 12).frame(minWidth: proxy.size.width, minHeight: proxy.size.height)
                }
            }
            .frame(height: NSStatusBar.system.thickness + 6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(MagpieTheme.line, lineWidth: 0.5))
        }.padding(.horizontal, 16).padding(.bottom, 8)
    }

    private func binding<T>(_ key: WritableKeyPath<AppConfig, T>) -> Binding<T> {
        Binding(get: { model.config[keyPath: key] }, set: { model.config[keyPath: key] = $0; model.saveConfig() })
    }

    private var general: some View {
        PreferenceList {
            Preference("Appearance") {
                Segments(options: AppAppearance.allCases, value: binding(\.appearance), title: { $0.label })
            }
            Divider()
            Preference("Allowance reads", "Choose when to refresh local usage and API balances.") { cadence }
            Divider()
            Preference("Providers", "Manage subscriptions and API keys on this Mac.") {
                Button("Manage providers") { providers = true }.buttonStyle(MagpieButton(.secondary))
            }
        }
    }

    private var cadence: some View {
        Segments(options: [0, 15, 30, 60], value: binding(\.refreshIntervalMinutes), title: { $0 == 0 ? "Manual" : "\($0) min" })
    }

    private var allowances: some View {
        let items = model.ordered(by: model.config.menuBarOrder)
        let visible = items.filter { model.config.hiddenMenuBarIDs?.contains($0.id) != true }
        return PreferenceList {
            Preference("Allowances in the menu bar", "Choose providers and drag their logos to change the order.") {
                if items.isEmpty { Button("Add a provider") { providers = true }.buttonStyle(MagpieButton(.primary)) }
                else {
                    Menu {
                        ForEach(items) { item in
                            Toggle(item.displayName, isOn: visibleBinding(item.id))
                        }
                    } label: { Label(visible.isEmpty ? "Off" : "\(visible.count) shown", systemImage: "chevron.down").labelStyle(.titleAndIcon) }
                    .modifier(MagpieMenuTrigger())
                }
            }
            ForEach(items) { item in
                Divider()
                HStack(spacing: 9) {
                    OrderHandle(model: model, item: item, order: \.menuBarOrder)
                    Toggle(item.displayName, isOn: visibleBinding(item.id)).toggleStyle(MagpieToggle(checkbox: true))
                    Spacer(minLength: 4)
                    if item.windows.count > 1 && visibleBinding(item.id).wrappedValue && model.config.showMenuBarPercentage {
                        windowPicker(item)
                    }
                }
                .padding(.horizontal, 12).frame(minHeight: 36).contentShape(Rectangle())
                .dropDestination(for: String.self) { ids, _ in
                    guard let id = ids.first else { return false }
                    model.move(id, to: item.id, in: \.menuBarOrder)
                    return true
                }
            }
            if !visible.isEmpty {
                Divider()
                Preference("Menu bar logos", "Show each logo before its numbers, or separate numbers with a thin line.") {
                    Segments(options: ["Both", "Logos", "Numbers"], value: Binding(get: {
                        !model.config.showMenuBarPercentage ? "Logos" : model.config.menuBarNumbersOnly == true ? "Numbers" : "Both"
                    }, set: {
                        model.config.showMenuBarPercentage = $0 != "Logos"
                        model.config.menuBarNumbersOnly = $0 == "Numbers"
                        model.saveConfig()
                    }), title: { $0 })
                }
                if visible.contains(where: { $0.kind == .claudeCode }), model.config.menuBarNumbersOnly != true {
                    Divider()
                    Preference("Menu bar Claude logo") {
                        Segments(options: [false, true], value: flag(\.menuBarAnthropicLogo), title: { $0 ? "Anthropic" : "Claude" })
                    }
                }
                Divider()
                Preference("Menu bar magpie icon") { onOff(\.menuBarBird) }
                if model.config.showMenuBarPercentage {
                    Divider()
                    Preference("Menu bar pace", "Show the difference from an even pace beside each allowance.") { onOff(\.menuBarPace) }
                }
            }
            Divider()
            Preference("Allowance display", "How much of each window is used or left, in the panel and the menu bar.") {
                Segments(options: [PercentageDisplayMode.used, .remaining], value: binding(\.percentageMode), title: { $0 == .used ? "Used" : "Left" })
            }
            Divider()
            Preference("Allowance reads") { cadence }
        }
    }

    private func flag(_ key: WritableKeyPath<AppConfig, Bool?>) -> Binding<Bool> {
        Binding(get: { model.config[keyPath: key] == true }, set: { binding(key).wrappedValue = $0 })
    }

    private func onOff(_ key: WritableKeyPath<AppConfig, Bool?>) -> some View {
        Segments(options: [false, true], value: flag(key), title: { $0 ? "On" : "Off" })
    }

    private func visibleBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { model.config.hiddenMenuBarIDs?.contains(id) != true }, set: { visible in
            var hidden = model.config.hiddenMenuBarIDs ?? []
            if visible { hidden.remove(id) } else { hidden.insert(id) }
            binding(\.hiddenMenuBarIDs).wrappedValue = hidden
        })
    }

    private func windowPicker(_ item: ProviderSnapshot) -> some View {
        let all = Set(item.windows.map(\.id))
        let selected = item.selectedWindows(in: model.config) ?? all
        return Menu {
            Button("All windows") { model.config.menuBarWindows?[item.id] = nil; model.saveConfig() }.buttonStyle(.plain)
            Divider()
            ForEach(item.windows) { window in
                Toggle(window.title, isOn: Binding(get: {
                    item.selectedWindows(in: model.config)?.contains(window.id) ?? true
                }, set: { on in
                    var picks = model.config.menuBarWindows ?? [:]
                    var ids = (item.selectedWindows(in: model.config) ?? all).intersection(all)
                    if on { ids.insert(window.id) } else { ids.remove(window.id) }
                    picks[item.id] = ids.isEmpty || ids == all ? nil : ids
                    binding(\.menuBarWindows).wrappedValue = picks
                }))
            }
        } label: {
            Label(selected == all ? "All windows" : "\(selected.intersection(all).count) of \(all.count) windows", systemImage: "chevron.down").labelStyle(.titleAndIcon)
        }.modifier(MagpieMenuTrigger()).help("Menu bar windows")
    }

    private var about: some View {
        PreferenceList {
            Preference("Magpie Usage", "Read-only usage and balance monitoring. No gateway or telemetry.") {
                Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
            }
            Divider()
            file("Configuration and API keys", model.configStore.fileURL)
            Divider()
            file("Usage history", model.historyStore.fileURL)
            Divider()
            Text("MIT License · Interface adapted from [yetone/magpie](https://github.com/yetone/magpie). Provider integrations reference [steipete/CodexBar](https://github.com/steipete/CodexBar).")
                .fixedSize(horizontal: false, vertical: true).padding(14)
        }
    }

    private func file(_ title: String, _ url: URL) -> some View {
        Preference(title, (url.path as NSString).abbreviatingWithTildeInPath) {
            PanelAction(symbol: "folder", title: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }
}

struct PreferenceList<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .background(MagpieTheme.settingsCard).clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(MagpieTheme.line, lineWidth: 1).allowsHitTesting(false))
    }
}

private struct Preference<Control: View>: View {
    let name: String
    let detail: String?
    let control: Control
    init(_ name: String, _ detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.name = name; self.detail = detail; self.control = control()
    }
    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).fontWeight(.medium)
                if let detail { Text(detail).font(.system(size: 11.5)).foregroundStyle(MagpieTheme.fg2) }
            }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            control.fixedSize()
        }.padding(.leading, 14).padding(.trailing, 12).padding(.vertical, 12).frame(minHeight: 48)
    }
}

struct Segments<Value: Hashable>: View {
    let options: [Value]
    @Binding var value: Value
    let title: (Value) -> String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var slider

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                Button { value = option } label: {
                    Text(title(option)).font(.system(size: 12)).foregroundStyle(value == option ? MagpieTheme.fg : MagpieTheme.muted)
                        .padding(.horizontal, 10).frame(height: 22).contentShape(Rectangle())
                        .background {
                            if value == option {
                                RoundedRectangle(cornerRadius: 5).fill(MagpieTheme.tabSelection).shadow(color: .black.opacity(0.12), radius: 1, y: 1)
                                    .matchedGeometryEffect(id: "selection", in: slider)
                            }
                        }
                }.buttonStyle(.plain).accessibilityAddTraits(value == option ? .isSelected : [])
            }
        }.padding(2).background(MagpieTheme.tabTrack, in: RoundedRectangle(cornerRadius: 7))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: value)
    }
}
