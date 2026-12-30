import AppKit
import MagpieUsageCore
import SwiftUI

private enum SettingsSection: String, CaseIterable {
    case general = "General"
    case subscriptions = "Subscriptions"
    case apiKeys = "API Keys"
    case about = "About"

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .subscriptions: "chart.xyaxis.line"
        case .apiKeys: "key"
        case .about: "info.circle"
        }
    }
}

struct SettingsView: View {
    @Bindable var model: UsageViewModel
    @State private var section: SettingsSection = .general
    @State private var editing: APIAccountConfig?
    @State private var deleting: APIAccountConfig?

    var body: some View {
        HStack(spacing: 0) {
            List(SettingsSection.allCases, id: \.self, selection: $section) { item in
                Label(item.rawValue, systemImage: item.symbol)
                    .frame(minHeight: 26)
                    .tag(item)
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .padding(.top, 42)
            .frame(width: 184)
            .scrollIndicators(.hidden)
            .background(FrostedGlassView(material: .sidebar))
            .shadow(color: .black.opacity(0.04), radius: 4, x: 1)

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(section.rawValue).font(.title2.weight(.semibold))
                    Spacer()
                    if section == .apiKeys {
                        Menu {
                            ForEach(ProviderKind.apiBalanceKinds) { kind in
                                Button(kind.defaultDisplayName) { editing = APIAccountConfig(kind: kind) }
                            }
                        } label: {
                            Label("Add Provider", systemImage: "plus")
                        }
                        .fixedSize()
                    }
                }
                .frame(height: 60)
                .padding(.horizontal, 26)

                EdgeScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        switch section {
                        case .general: general
                        case .subscriptions: subscriptions
                        case .apiKeys: accounts
                        case .about: about
                        }
                    }
                    .frame(maxWidth: 660, alignment: .leading)
                    .padding(.horizontal, 26)
                    .padding(.bottom, 26)
                    .frame(maxWidth: .infinity)
                }
                .id(section)
            }
            .background(MagpieTheme.settingsCanvas)
        }
        .tint(MagpieTheme.accent)
        .sheet(item: $editing) { account in
            APIAccountEditorSheet(account: account, isNew: !model.config.apiAccounts.contains { $0.id == account.id }) { updated in
                if let index = model.config.apiAccounts.firstIndex(where: { $0.id == updated.id }) {
                    model.config.apiAccounts[index] = updated
                } else {
                    model.config.apiAccounts.append(updated)
                }
                model.saveConfig()
                if updated.isEnabled { model.refreshSingle(id: updated.id) }
                editing = nil
            }
        }
        .alert("Remove account?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { account in
            Button("Remove", role: .destructive) {
                model.config.apiAccounts.removeAll { $0.id == account.id }
                model.config.hiddenMenuBarIDs?.remove(account.id)
                model.saveConfig()
            }
            Button("Cancel", role: .cancel) {}
        } message: { account in
            Text("This removes the saved key for \(account.effectiveDisplayName) from this Mac.")
        }
    }

    private func preference<T>(_ path: WritableKeyPath<AppConfig, T>) -> Binding<T> {
        Binding(get: { model.config[keyPath: path] }, set: {
            model.config[keyPath: path] = $0
            model.saveConfig()
        })
    }

    @ViewBuilder private var general: some View {
        SettingsGroup("Display & refresh") {
            SettingsRow("Appearance") {
                Picker("Appearance", selection: preference(\.appearance)) {
                    ForEach(AppAppearance.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            }
            Divider()
            SettingsRow("Refresh", "Manual mode checks once at launch.") {
                Picker("Refresh", selection: preference(\.refreshIntervalMinutes)) {
                    Text("Manual").tag(0)
                    ForEach([15, 30, 60], id: \.self) { Text("Every \($0) minutes").tag($0) }
                }
            }
            Divider()
            SettingsRow("Quota display", "Applies to cards and menu bar values.") {
                Picker("Quota display", selection: preference(\.percentageMode)) {
                    ForEach(PercentageDisplayMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            }
        }
        SettingsGroup("Menu bar") {
            SettingsRow("Providers", "Choose which logos appear in the menu bar.") {
                Menu {
                    ForEach(model.snapshots) { snapshot in
                        Toggle(snapshot.displayName, isOn: Binding(get: {
                            model.config.hiddenMenuBarIDs?.contains(snapshot.id) != true
                        }, set: { visible in
                            var hidden = model.config.hiddenMenuBarIDs ?? []
                            if visible { hidden.remove(snapshot.id) } else { hidden.insert(snapshot.id) }
                            model.config.hiddenMenuBarIDs = hidden
                            model.saveConfig()
                        }))
                    }
                } label: {
                    let visible = model.snapshots.filter { model.config.hiddenMenuBarIDs?.contains($0.id) != true }
                    Text("\(visible.count) of \(model.snapshots.count) shown")
                }
                .menuStyle(.borderedButton)
                .disabled(model.snapshots.isEmpty)
            }
            Divider()
            SettingsRow("Show percentages and balances") {
                Toggle("Show values", isOn: preference(\.showMenuBarPercentage))
            }
        }
        SettingsGroup("Antigravity") {
            SettingsRow("Usage source", "Automatic tries agy usage --json first, then reads a local statusLine snapshot.") {
                Picker("Usage source", selection: preference(\.antigravitySourceMode)) {
                    Text("Automatic").tag(AntigravitySourceMode.auto)
                    Text("CLI only").tag(AntigravitySourceMode.cliOnly)
                    Text("statusLine only").tag(AntigravitySourceMode.statusLineOnly)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("Path to agy").fontWeight(.medium)
                TextField("Leave blank to find agy automatically", text: preference(\.antigravityCLIPath), axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Path to agy")
            }
            .padding(.vertical, 12)
            .disabled(model.config.antigravitySourceMode == .statusLineOnly)
        }
    }

    private var subscriptions: some View {
        SettingsGroup("Subscription monitoring") {
            ForEach(ProviderKind.subscriptionKinds) { kind in
                if kind != ProviderKind.subscriptionKinds.first { Divider() }
                SettingsRow(kind.defaultDisplayName, kind == .antigravity ? "Official agy CLI (1.5.22 or later) or passive statusLine." : "Read-only via CodexBar CLI.", icon: kind) {
                    Toggle(kind.defaultDisplayName, isOn: Binding(get: {
                        model.config.enabledSubscriptions.contains(kind)
                    }, set: { enabled in
                        if enabled { model.config.enabledSubscriptions.append(kind) }
                        else { model.config.enabledSubscriptions.removeAll { $0 == kind } }
                        model.saveConfig()
                    }))
                }
            }
        }
    }

    @ViewBuilder private var accounts: some View {
        if model.config.apiAccounts.isEmpty {
            ContentUnavailableView("No API keys", systemImage: "key", description: Text("Choose Add Provider to track a balance or spending. Keys stay on this Mac."))
                .padding(.vertical, 64)
        } else {
            SettingsGroup("Accounts") {
                ForEach(model.config.apiAccounts) { account in
                    if account.id != model.config.apiAccounts.first?.id { Divider() }
                    SettingsRow(account.effectiveDisplayName, "\(account.kind.defaultDisplayName) · \(account.maskedKey)", icon: account.kind) {
                        HStack(spacing: 12) {
                            PanelAction(symbol: "pencil", title: "Edit account") { editing = account }
                            PanelAction(symbol: "trash", title: "Remove account") { deleting = account }
                            Toggle(account.effectiveDisplayName, isOn: Binding(get: { account.isEnabled }, set: { enabled in
                                guard let i = model.config.apiAccounts.firstIndex(where: { $0.id == account.id }) else { return }
                                model.config.apiAccounts[i].isEnabled = enabled
                                model.saveConfig()
                            }))
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var about: some View {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        SettingsGroup("Magpie Usage" + (version.map { " · \($0)" } ?? "")) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Read-only quota and balance monitoring. No proxy, agent configuration changes or telemetry.")
                Text("MIT License · Interface inspired by [yetone/magpie](https://github.com/yetone/magpie). Provider integrations reference [steipete/CodexBar](https://github.com/steipete/CodexBar).")
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 14)
        }
        SettingsGroup("On this Mac") {
            fileRow("Configuration and API keys", model.configStore.fileURL)
            Divider()
            fileRow("Usage history", model.historyStore.fileURL)
        }
    }

    private func fileRow(_ title: String, _ url: URL) -> some View {
        SettingsRow(title, (url.path as NSString).abbreviatingWithTildeInPath) {
            PanelAction(symbol: "folder", title: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }
}

private struct SettingsGroup<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.callout.weight(.semibold)).foregroundStyle(MagpieTheme.fg2).padding(.leading, 3)
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .background(MagpieTheme.settingsCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(MagpieTheme.cardBorder, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.025), radius: 2, y: 1)
        }
    }
}

private struct SettingsRow<Control: View>: View {
    let title: String
    let detail: String?
    let icon: ProviderKind?
    let control: Control

    init(_ title: String, _ detail: String? = nil, icon: ProviderKind? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.icon = icon
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 14) {
            if let icon { ProviderBrandIconView(kind: icon, size: 24) }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.medium)
                if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            control.labelsHidden().toggleStyle(.switch).frame(width: 168, alignment: .trailing)
        }
        .padding(.vertical, 12)
    }
}

private struct APIAccountEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var account: APIAccountConfig
    let isNew: Bool
    let onSave: (APIAccountConfig) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                ProviderBrandIconView(kind: account.kind, size: 24)
                Text((isNew ? "Add " : "Edit ") + account.kind.defaultDisplayName).font(.title3.bold())
            }
            field("Display name") { TextField(account.kind.defaultDisplayName, text: $account.name, axis: .vertical) }
            field("API key or access token") { SecureField("Required", text: $account.apiKey) }
            field("Base URL") { TextField(account.kind.defaultBaseURL ?? "https://", text: $account.baseURL, axis: .vertical) }
            if account.kind == .customRelay {
                field("User ID (optional for NewAPI and OneAPI)") { TextField("User ID", text: $account.userID) }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { onSave(account) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(account.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(24)
        .frame(width: 456)
    }

    private func field<F: View>(_ label: String, @ViewBuilder input: () -> F) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.callout.weight(.medium))
            input().accessibilityLabel(label)
        }
    }
}
