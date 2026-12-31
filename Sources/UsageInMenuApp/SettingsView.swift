import UsageInMenuCore
import SwiftUI

struct SettingsView: View {
    let model: UsageViewModel
    private enum Page: String, CaseIterable {
        case providers = "Providers"
        case general = "General"
        case allowances = "Allowances"
        case about = "About"
    }

    @State private var section: Page = .providers
    @State private var visited: Set<Page> = [.providers]
    @State private var editor: ProviderGroup?
    private let titleHeight: CGFloat = 36

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if let bird = BrandIconLoader.trayBirdImage() { Image(nsImage: bird).accessibilityHidden(true) }
                Text("Usage in Menu").fontWeight(.semibold)
            }.frame(height: titleHeight)
            pages
                .disabled(editor != nil)
                .accessibilityHidden(editor != nil)
                .blur(radius: editor == nil ? 0 : 7)
                .clipped()
                .overlay {
                    if let editor {
                        ProviderEditor(model: model, initial: editor, close: { self.editor = nil }).id(editor.id)
                    }
                }
        }
        .buttonStyle(.plain)
        .background(MagpieTheme.settingsCanvas).foregroundStyle(MagpieTheme.fg).font(.system(size: 13))
    }

    private var pages: some View {
        VStack(spacing: 0) {
            Segments(options: Page.allCases, value: $section, title: { $0.rawValue }, fullWidth: true)
                .padding(.horizontal, 16).padding(.bottom, 12)
                .accessibilityLabel("Settings pages")
            // Preserve scroll position and avoid reconstructing AppKit controls on every switch.
            ZStack(alignment: .top) {
                ForEach(Page.allCases, id: \.self) { tab in
                    if visited.contains(tab) || tab == section {
                        content(tab)
                            .opacity(section == tab ? 1 : 0)
                            .allowsHitTesting(section == tab)
                            .accessibilityHidden(section != tab)
                            .disabled(section != tab)
                    }
                }
            }.onChange(of: section) {
                visited.insert(section)
                model.previewingAppearance = section == .general
            }
        }
    }

    @ViewBuilder private func content(_ tab: Page) -> some View {
        switch tab {
        case .providers: ProvidersView(model: model, editor: $editor)
        case .general: page(general)
        case .allowances:
            VStack(spacing: 0) { preview; page(allowances) }
        case .about: page(about)
        }
    }

    private func page(_ content: some View) -> some View {
        EdgeScrollView {
            content.padding(.horizontal, 16).padding(.bottom, 16)
        }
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
            Preference("Backdrop Opacity") {
                Slider(value: Binding(
                    get: { model.config.effectiveBackdropOpacity },
                    set: { model.config.backdropOpacity = $0 }
                ), in: 0...1, step: 0.05, onEditingChanged: { editing in
                    if !editing { model.saveConfig() }
                })
                .accessibilityLabel("Backdrop Opacity")
                .frame(width: 170)
                Text(model.config.effectiveBackdropOpacity.formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit().frame(width: 44, alignment: .trailing)
            }
            Divider()
            Preference("Allowance reads", "Choose when to refresh local usage and API balances.") { cadence }
            Divider()
            Preference("Providers", "Manage subscriptions and API keys on this Mac.") {
                Button("Manage providers") { section = .providers }.buttonStyle(MagpieButton(.secondary))
            }
        }
    }

    private var cadence: some View {
        Segments(options: AppConfig.refreshOptions, value: binding(\.refreshIntervalMinutes), title: { $0 == 0 ? "Manual" : "\($0) min" })
    }

    private var allowances: some View {
        let items = model.ordered(by: model.config.menuBarOrder)
        let visible = items.filter { model.config.hiddenMenuBarIDs?.contains($0.id) != true }
        return PreferenceList {
            Preference("Allowances in the menu bar", "Select providers and drag the handles to reorder them.") {
                if items.isEmpty { Button("Add a provider") { section = .providers }.buttonStyle(MagpieButton(.primary)) }
            }
            ReorderRows(items: items, move: { model.move($0, to: $1, in: \.menuBarOrder) }, kind: \.kind, name: \.displayName) { item, grip in
                VStack(spacing: 0) {
                    Divider()
                    HStack(spacing: 9) {
                        grip
                        Toggle(item.displayName, isOn: visibleBinding(item.id)).toggleStyle(MagpieToggle(checkbox: true))
                        Spacer(minLength: 4)
                        if item.windows.count > 1 && visibleBinding(item.id).wrappedValue && model.config.showMenuBarPercentage {
                            WindowPicker(item: item, model: model)
                        }
                    }.padding(.horizontal, 12).frame(minHeight: 36)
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

    private var about: some View {
        PreferenceList {
            HStack(spacing: 0) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 56, height: 56).accessibilityHidden(true)
                    .padding(.leading, 12).padding(.vertical, 8)
                Preference("Usage in Menu", "Read-only usage and balance monitoring. No gateway or telemetry.") {
                    Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                }
            }
            Divider()
            file("Configuration and API keys", model.configStore.fileURL)
            Divider()
            file("Usage history", model.historyStore.fileURL)
            Divider()
            Text("[GPL-3.0](https://github.com/cynicalight/only-usage/blob/main/LICENSE) · [QuotaView](https://github.com/Duoasa/QuotaView) · [Magpie](https://github.com/yetone/magpie) · [CodexBar](https://github.com/steipete/CodexBar)")
                .fixedSize(horizontal: false, vertical: true).padding(14)
        }
    }

    private func file(_ title: String, _ url: URL) -> some View {
        Preference(title, (url.path as NSString).abbreviatingWithTildeInPath) {
            PanelAction(symbol: "folder", title: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }
}

private struct WindowPicker: View {
    let item: ProviderSnapshot
    let model: UsageViewModel
    @State private var open = false

    private var all: Set<String> { Set(item.windows.map(\.id)) }
    private var selected: Set<String> { item.selectedWindows(in: model.config)?.intersection(all) ?? all }

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 5) {
                Text(selected == all ? "All windows" : "\(selected.count) of \(all.count) windows")
                Image(systemName: "chevron.down").font(.system(size: 10))
            }
        }
        .buttonStyle(MagpieButton(.secondary)).fixedSize().help("Menu bar windows")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(item.displayName).fontWeight(.medium)
                    Spacer()
                    Button("Select all") { save(all) }.buttonStyle(MagpieButton(.ghost)).disabled(selected == all)
                    PanelAction(symbol: "xmark", title: "Close", size: 20) { open = false }
                        .keyboardShortcut(.cancelAction)
                }
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(item.windows) { window in
                            Toggle(window.title, isOn: Binding(get: { selected.contains(window.id) }, set: { on in
                                var ids = selected
                                if on { ids.insert(window.id) } else { ids.remove(window.id) }
                                save(ids)
                            }))
                            .toggleStyle(MagpieToggle(checkbox: true))
                            .disabled(selected.count == 1 && selected.contains(window.id))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }.frame(height: min(260, CGFloat(item.windows.count) * 28)).scrollBounceBehavior(.basedOnSize)
            }.padding(12).frame(width: 268)
                .onExitCommand { open = false }
        }
    }

    private func save(_ ids: Set<String>) {
        var picks = model.config.menuBarWindows ?? [:]
        picks[item.id] = ids == all ? nil : ids
        model.config.menuBarWindows = picks
        model.saveConfig()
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
    var fullWidth = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var slider

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                Button { value = option } label: {
                    Text(title(option))
                        .font(.system(size: fullWidth ? 13 : 12, weight: fullWidth ? .medium : .regular))
                        .foregroundStyle(value == option ? MagpieTheme.fg : MagpieTheme.muted)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: fullWidth ? .infinity : nil)
                        .frame(height: fullWidth ? 28 : 22).contentShape(Rectangle())
                        .background {
                            if value == option {
                                RoundedRectangle(cornerRadius: fullWidth ? 6 : 5).fill(MagpieTheme.tabSelection)
                                    .shadow(color: .black.opacity(0.12), radius: fullWidth ? 2 : 1, y: 1)
                                    .matchedGeometryEffect(id: "selection", in: slider)
                            }
                        }
                }.buttonStyle(.plain).accessibilityAddTraits(value == option ? .isSelected : [])
            }
        }.padding(fullWidth ? 3 : 2)
            .background(MagpieTheme.tabTrack, in: RoundedRectangle(cornerRadius: fullWidth ? 9 : 7))
            .animation(reduceMotion ? nil : fullWidth ? .smooth(duration: 0.22) : .easeOut(duration: 0.18), value: value)
    }
}
