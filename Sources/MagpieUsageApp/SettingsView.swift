import AppKit
import MagpieUsageCore
import SwiftUI

struct SettingsView: View {
    @Bindable var model: UsageViewModel
    @State private var editingAccount: APIAccountConfig?
    @State private var isCreatingNew = false

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label("General", systemImage: "slider.horizontal.3") }

            subscriptionsTab
                .tabItem { Label("Subscriptions", systemImage: "chart.xyaxis.line") }

            apiKeysTab
                .tabItem { Label("API Keys", systemImage: "key.fill") }

            aboutTab
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 540, height: 430)
        .sheet(item: $editingAccount) { account in
            APIAccountEditorSheet(
                account: account,
                isNew: isCreatingNew,
                onSave: { updated in
                    if let idx = model.config.apiAccounts.firstIndex(where: { $0.id == updated.id }) {
                        model.config.apiAccounts[idx] = updated
                    } else {
                        model.config.apiAccounts.append(updated)
                    }
                    model.saveConfig()
                    model.refreshAll()
                    editingAccount = nil
                },
                onCancel: {
                    editingAccount = nil
                }
            )
        }
    }

    // MARK: - General Tab

    private var generalTab: some View {
        Form {
            Section("Refresh & Display") {
                Picker("Auto-Refresh Cadence", selection: Binding(
                    get: { model.config.refreshIntervalMinutes },
                    set: { model.config.refreshIntervalMinutes = $0; model.saveConfig() }
                )) {
                    Text("Manual Only (Conservative)").tag(0)
                    Text("Every 15 Minutes").tag(15)
                    Text("Every 30 Minutes").tag(30)
                    Text("Every 60 Minutes").tag(60)
                }

                Picker("Quota Display", selection: Binding(
                    get: { model.config.percentageMode },
                    set: { model.config.percentageMode = $0; model.saveConfig() }
                )) {
                    ForEach(PercentageDisplayMode.allCases, id: \.self) { mode in
                        Text(mode.label).tag(mode)
                    }
                }

                Toggle("Show percentage in menu bar", isOn: Binding(
                    get: { model.config.showMenuBarPercentage },
                    set: { model.config.showMenuBarPercentage = $0; model.saveConfig() }
                ))

                Picker("Appearance", selection: Binding(
                    get: { model.config.appearance },
                    set: { model.config.appearance = $0; model.saveConfig() }
                )) {
                    ForEach(AppAppearance.allCases, id: \.self) { app in
                        Text(app.label).tag(app)
                    }
                }
            }

            Section("Antigravity (agy) Compliance") {
                Picker("Quota Source", selection: Binding(
                    get: { model.config.antigravitySourceMode },
                    set: { model.config.antigravitySourceMode = $0; model.saveConfig() }
                )) {
                    Text("Auto (agy usage --json → statusLine)").tag(AntigravitySourceMode.auto)
                    Text("Official CLI only (agy usage --json)").tag(AntigravitySourceMode.cliOnly)
                    Text("Passive statusLine snapshot only").tag(AntigravitySourceMode.statusLineOnly)
                }

                TextField("Custom agy CLI path (optional)", text: Binding(
                    get: { model.config.antigravityCLIPath },
                    set: { model.config.antigravityCLIPath = $0; model.saveConfig() }
                ))
                .textFieldStyle(.roundedBorder)

                Text("Strictly read-only via official unmodified `agy usage --json` (v1.5.22+) or passive statusLine snapshots. No Google OAuth, cookie extraction, or local RPC probing.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 4)
    }

    // MARK: - Subscriptions Tab

    private var subscriptionsTab: some View {
        Form {
            Section("Local Read-Only Subscription Monitors") {
                ForEach(ProviderKind.subscriptionKinds) { kind in
                    Toggle(isOn: Binding(
                        get: { model.config.enabledSubscriptions.contains(kind) },
                        set: { enabled in
                            if enabled {
                                if !model.config.enabledSubscriptions.contains(kind) {
                                    model.config.enabledSubscriptions.append(kind)
                                }
                            } else {
                                model.config.enabledSubscriptions.removeAll { $0 == kind }
                            }
                            model.saveConfig()
                        }
                    )) {
                        HStack(spacing: 9) {
                            ProviderBrandIconView(kind: kind, size: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(kind.defaultDisplayName)
                                    .font(.body)
                                Text(subscriptionSubtitle(for: kind))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func subscriptionSubtitle(for kind: ProviderKind) -> String {
        switch kind {
        case .antigravity:
            return "Official `agy usage --json` (v1.5.22+) or passive statusLine snapshot"
        case .codex:
            return "Read-only local Codex / codexbar CLI quota query"
        case .claudeCode:
            return "Read-only local Claude Code / codexbar CLI quota query"
        case .geminiCLI:
            return "Read-only local Gemini CLI / codexbar CLI quota query"
        default:
            return ""
        }
    }

    // MARK: - API Keys Tab

    private var apiKeysTab: some View {
        VStack(spacing: 0) {
            HStack {
                Text("API Key Balance Accounts")
                    .font(.headline)
                Spacer()
                Menu {
                    ForEach(ProviderKind.apiBalanceKinds) { kind in
                        Button(kind.defaultDisplayName) {
                            isCreatingNew = true
                            editingAccount = APIAccountConfig(kind: kind)
                        }
                    }
                } label: {
                    Label("Add Provider", systemImage: "plus")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Divider()

            if model.config.apiAccounts.isEmpty {
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        ForEach([ProviderKind.openRouter, .deepSeek, .siliconFlow, .moonshot, .miniMax], id: \.self) { kind in
                            ProviderBrandIconView(kind: kind, size: 20)
                                .opacity(0.75)
                        }
                    }
                    Text("No API balance accounts added yet")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("Supports OpenRouter, DeepSeek, SiliconFlow, Moonshot/Kimi, MiniMax, OpenAI Admin, Anthropic Admin, and OneAPI/NewAPI relays.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 36)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(model.config.apiAccounts) { account in
                        HStack(spacing: 10) {
                            Toggle("", isOn: Binding(
                                get: { account.isEnabled },
                                set: { val in
                                    if let idx = model.config.apiAccounts.firstIndex(where: { $0.id == account.id }) {
                                        model.config.apiAccounts[idx].isEnabled = val
                                        model.saveConfig()
                                    }
                                }
                            ))
                            .labelsHidden()

                            ProviderBrandIconView(kind: account.kind, size: 18)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.effectiveDisplayName)
                                    .font(.system(size: 13, weight: .medium))
                                Text("\(account.kind.defaultDisplayName) · \(account.maskedKey)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            Button("Edit") {
                                isCreatingNew = false
                                editingAccount = account
                            }
                            .buttonStyle(.borderless)

                            Button(role: .destructive) {
                                model.config.apiAccounts.removeAll { $0.id == account.id }
                                model.saveConfig()
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    // MARK: - About Tab

    private var aboutTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                if let bird = BrandIconLoader.trayBirdImage() {
                    Image(nsImage: bird)
                        .renderingMode(.template)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .foregroundStyle(MagpieTheme.accent)
                        .frame(width: 28, height: 28)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Magpie Usage")
                        .font(.title3.bold())
                    Text("Lightweight read-only AI usage & balance monitor for macOS")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Open Source & Acknowledgments")
                    .font(.subheadline.bold())
                Text("• Licensed under the MIT License.")
                Text("• Menu bar panel aesthetic, usage curve, & quota card design inspired by yetone/magpie.")
                Text("• Antigravity (`agy`) compliant CLI quota strategy & provider references inspired by steipete/CodexBar.")
                Text("• 100% local, pure read-only, zero telemetry, zero proxy gateway.")
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Config: \(model.configStore.fileURL.path)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Reveal") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.configStore.fileURL])
                    }
                    .controlSize(.small)
                }

                HStack {
                    Text("History: \(model.historyStore.fileURL.path)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Reveal") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.historyStore.fileURL])
                    }
                    .controlSize(.small)
                }
            }

            Spacer()
        }
        .padding(20)
    }
}

// MARK: - API Account Editor Sheet

private struct APIAccountEditorSheet: View {
    @State var account: APIAccountConfig
    let isNew: Bool
    let onSave: (APIAccountConfig) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Display Name", text: $account.name)
                    SecureField("API Key / Access Token", text: $account.apiKey)
                    TextField("Base URL", text: $account.baseURL)

                    if account.kind == .customRelay {
                        TextField("User ID (optional, for NewAPI / OneAPI)", text: $account.userID)
                        Text("Supports OneAPI/NewAPI (`/api/user/self`, `/api/usage/token`) and OpenAI-compatible billing endpoints.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if account.kind == .openAIAdmin || account.kind == .anthropicAdmin {
                        Text("Requires an organization Admin API Key to read monthly cost reports.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    HStack(spacing: 6) {
                        ProviderBrandIconView(kind: account.kind, size: 15)
                        Text(isNew ? "Add \(account.kind.defaultDisplayName)" : "Edit \(account.kind.defaultDisplayName)")
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    onSave(account)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(account.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(14)
        }
        .frame(width: 440, height: account.kind == .customRelay ? 315 : 270)
    }
}
