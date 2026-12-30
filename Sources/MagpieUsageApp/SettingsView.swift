import AppKit
import MagpieUsageCore
import SwiftUI

private enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case subscriptions = "Subscriptions"
    case apiKeys = "API Keys"
    case about = "About"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .subscriptions: return "chart.xyaxis.line"
        case .apiKeys: return "key.fill"
        case .about: return "info.circle"
        }
    }
}

/// Modern macOS + `yetone/magpie` Settings window:
/// Left frosted `NSVisualEffectView(.sidebar)` navigation rail + right quiet card-based content pane.
struct SettingsView: View {
    @Bindable var model: UsageViewModel
    @State private var selectedSection: SettingsSection = .general
    @State private var hoveredSection: SettingsSection?
    @State private var editingAccount: APIAccountConfig?
    @State private var isCreatingNew = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar

            Rectangle()
                .fill(MagpieTheme.line)
                .frame(width: 1)

            contentPane
        }
        .frame(width: 660, height: 470)
        .preferredColorScheme(preferredColorScheme)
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

    private var preferredColorScheme: ColorScheme? {
        switch model.config.appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    // MARK: - Left Frosted Sidebar (.sidebar)

    private var sidebar: some View {
        ZStack {
            FrostedGlassView(material: .sidebar, blendingMode: .behindWindow)

            VStack(alignment: .leading, spacing: 4) {
                // Space for macOS traffic lights
                Spacer().frame(height: 36)

                HStack(spacing: 7) {
                    Circle()
                        .strokeBorder(MagpieTheme.accent, lineWidth: 2)
                        .frame(width: 14, height: 14)
                    Text("Magpie Usage")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(MagpieTheme.fg)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)

                ForEach(SettingsSection.allCases) { section in
                    let isSelected = selectedSection == section
                    let isHovered = hoveredSection == section
                    Button {
                        withAnimation(.snappy(duration: 0.14)) {
                            selectedSection = section
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: section.symbolName)
                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? MagpieTheme.accent : MagpieTheme.muted)
                                .frame(width: 18)
                            Text(section.rawValue)
                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? MagpieTheme.fg : MagpieTheme.fg2)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6.5)
                        .background(
                            RoundedRectangle(cornerRadius: 7)
                                .fill(isSelected ? MagpieTheme.sidebarActive : (isHovered ? MagpieTheme.sidebarHover : Color.clear))
                        )
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredSection = hovering ? section : (hoveredSection == section ? nil : hoveredSection)
                    }
                    .padding(.horizontal, 8)
                }

                Spacer()

                Text("v0.3.0 · Read-only")
                    .font(.system(size: 10.5))
                    .foregroundStyle(MagpieTheme.faint)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
            }
        }
        .frame(width: 176)
    }

    // MARK: - Right Content Pane

    private var contentPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Page header
            HStack {
                Text(selectedSection.rawValue)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(MagpieTheme.fg)
                Spacer()
                if selectedSection == .apiKeys {
                    Menu {
                        ForEach(ProviderKind.apiBalanceKinds) { kind in
                            Button(kind.defaultDisplayName) {
                                isCreatingNew = true
                                editingAccount = APIAccountConfig(kind: kind)
                            }
                        }
                    } label: {
                        Label("Add Provider", systemImage: "plus")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .menuStyle(.borderedButton)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 22)
            .padding(.bottom, 14)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    switch selectedSection {
                    case .general:
                        generalContent
                    case .subscriptions:
                        subscriptionsContent
                    case .apiKeys:
                        apiKeysContent
                    case .about:
                        aboutContent
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 22)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MagpieTheme.settingsCanvas)
    }

    // MARK: - General

    private var generalContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsCardGroup(title: "Refresh & Menu Bar") {
                SettingsRow(title: "Auto-Refresh Cadence", subtitle: "Conservative default avoids high-frequency polling") {
                    Picker("", selection: Binding(
                        get: { model.config.refreshIntervalMinutes },
                        set: { model.config.refreshIntervalMinutes = $0; model.saveConfig() }
                    )) {
                        Text("Manual Only").tag(0)
                        Text("Every 15 min").tag(15)
                        Text("Every 30 min").tag(30)
                        Text("Every 60 min").tag(60)
                    }
                    .labelsHidden()
                    .frame(width: 145)
                }

                SettingsRow(title: "Quota Percentage Mode", subtitle: "Show remaining % or used % on cards & menu bar") {
                    Picker("", selection: Binding(
                        get: { model.config.percentageMode },
                        set: { model.config.percentageMode = $0; model.saveConfig() }
                    )) {
                        ForEach(PercentageDisplayMode.allCases, id: \.self) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 145)
                }

                SettingsRow(title: "Menu Bar Percentage", subtitle: "Show compact number next to the ring gauge") {
                    Toggle("", isOn: Binding(
                        get: { model.config.showMenuBarPercentage },
                        set: { model.config.showMenuBarPercentage = $0; model.saveConfig() }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                }

                SettingsRow(title: "Appearance", subtitle: "Follow macOS or pin Light / Dark mode", isLast: true) {
                    Picker("", selection: Binding(
                        get: { model.config.appearance },
                        set: { model.config.appearance = $0; model.saveConfig() }
                    )) {
                        ForEach(AppAppearance.allCases, id: \.self) { app in
                            Text(app.label).tag(app)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 145)
                }
            }

            SettingsCardGroup(title: "Antigravity (agy) Compliance") {
                SettingsRow(title: "Quota Source", subtitle: "Only official `agy usage --json` or passive statusLine") {
                    Picker("", selection: Binding(
                        get: { model.config.antigravitySourceMode },
                        set: { model.config.antigravitySourceMode = $0; model.saveConfig() }
                    )) {
                        Text("Auto (CLI → statusLine)").tag(AntigravitySourceMode.auto)
                        Text("CLI only").tag(AntigravitySourceMode.cliOnly)
                        Text("Passive statusLine").tag(AntigravitySourceMode.statusLineOnly)
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }

                SettingsRow(title: "Custom agy Path", subtitle: "Optional override (leave blank for PATH / Homebrew)", isLast: true) {
                    TextField("~/.local/bin/agy", text: Binding(
                        get: { model.config.antigravityCLIPath },
                        set: { model.config.antigravityCLIPath = $0; model.saveConfig() }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                    .frame(width: 170)
                }
            }
        }
    }

    // MARK: - Subscriptions

    private var subscriptionsContent: some View {
        SettingsCardGroup(title: "Read-Only Local CLI Monitors") {
            let kinds = ProviderKind.subscriptionKinds
            ForEach(Array(kinds.enumerated()), id: \.element.id) { idx, kind in
                SettingsRow(
                    title: kind.defaultDisplayName,
                    subtitle: subscriptionSubtitle(for: kind),
                    leadingIcon: kind,
                    isLast: idx == kinds.count - 1
                ) {
                    Toggle("", isOn: Binding(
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
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                }
            }
        }
    }

    private func subscriptionSubtitle(for kind: ProviderKind) -> String {
        switch kind {
        case .antigravity: return "Official `agy usage --json` (v1.5.22+) or passive statusLine"
        case .codex: return "Read-only local Codex / codexbar CLI quota"
        case .claudeCode: return "Read-only local Claude Code / codexbar CLI quota"
        case .geminiCLI: return "Read-only local Gemini CLI / codexbar CLI quota"
        default: return ""
        }
    }

    // MARK: - API Keys

    private var apiKeysContent: some View {
        Group {
            if model.config.apiAccounts.isEmpty {
                VStack(spacing: 10) {
                    HStack(spacing: 12) {
                        ForEach([ProviderKind.openRouter, .deepSeek, .siliconFlow, .moonshot, .miniMax, .customRelay], id: \.self) { kind in
                            ProviderBrandIconView(kind: kind, size: 20)
                        }
                    }
                    Text("No API Balance Accounts Yet")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(MagpieTheme.fg)
                    Text("Click \"Add Provider\" above to monitor OpenRouter, DeepSeek, SiliconFlow, Moonshot/Kimi, MiniMax, OpenAI Admin, Anthropic Admin, or OneAPI/NewAPI relays.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(MagpieTheme.muted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(MagpieTheme.settingsCard)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(MagpieTheme.line, lineWidth: 1)
                        )
                )
            } else {
                SettingsCardGroup(title: "Configured Accounts") {
                    ForEach(Array(model.config.apiAccounts.enumerated()), id: \.element.id) { idx, account in
                        SettingsRow(
                            title: account.effectiveDisplayName,
                            subtitle: "\(account.kind.defaultDisplayName) · \(account.maskedKey)",
                            leadingIcon: account.kind,
                            isLast: idx == model.config.apiAccounts.count - 1
                        ) {
                            HStack(spacing: 8) {
                                Toggle("", isOn: Binding(
                                    get: { account.isEnabled },
                                    set: { val in
                                        if let i = model.config.apiAccounts.firstIndex(where: { $0.id == account.id }) {
                                            model.config.apiAccounts[i].isEnabled = val
                                            model.saveConfig()
                                        }
                                    }
                                ))
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .labelsHidden()

                                Button("Edit") {
                                    isCreatingNew = false
                                    editingAccount = account
                                }
                                .controlSize(.small)

                                Button(role: .destructive) {
                                    model.config.apiAccounts.removeAll { $0.id == account.id }
                                    model.saveConfig()
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11))
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - About

    private var aboutContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCardGroup(title: "Open Source & Credits") {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Magpie Usage is a pure read-only macOS menu bar monitor for AI subscription quotas and API balances. Zero proxy gateway, zero config rewriting, zero telemetry.")
                        .font(.system(size: 12))
                        .foregroundStyle(MagpieTheme.fg2)
                    Divider().overlay(MagpieTheme.lineSoft)
                    Text("• Licensed under the MIT License.")
                    Text("• Menu bar panel, pacing curve & card styling inspired by yetone/magpie.")
                    Text("• Antigravity (`agy`) compliant CLI strategy & provider references inspired by steipete/CodexBar.")
                }
                .font(.system(size: 11.5))
                .foregroundStyle(MagpieTheme.muted)
                .padding(12)
            }

            SettingsCardGroup(title: "Local Storage (0600)") {
                SettingsRow(title: "Config JSON", subtitle: model.configStore.fileURL.path) {
                    Button("Reveal") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.configStore.fileURL])
                    }
                    .controlSize(.small)
                }
                SettingsRow(title: "History JSONL", subtitle: model.historyStore.fileURL.path, isLast: true) {
                    Button("Reveal") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.historyStore.fileURL])
                    }
                    .controlSize(.small)
                }
            }
        }
    }
}

// MARK: - Reusable Magpie-Style Settings Card Components

private struct SettingsCardGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(MagpieTheme.faint)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                content
            }
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(MagpieTheme.settingsCard)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(MagpieTheme.line, lineWidth: 1)
                    )
            )
        }
    }
}

private struct SettingsRow<Control: View>: View {
    let title: String
    let subtitle: String
    var leadingIcon: ProviderKind? = nil
    var isLast: Bool = false
    @ViewBuilder let control: Control

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if let icon = leadingIcon {
                    ProviderBrandIconView(kind: icon, size: 18)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(MagpieTheme.fg)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(MagpieTheme.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 10)
                control
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            if !isLast {
                Divider()
                    .overlay(MagpieTheme.lineSoft)
                    .padding(.leading, leadingIcon != nil ? 40 : 12)
            }
        }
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
            HStack(spacing: 8) {
                ProviderBrandIconView(kind: account.kind, size: 18)
                Text(isNew ? "Add \(account.kind.defaultDisplayName)" : "Edit \(account.kind.defaultDisplayName)")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 12)

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                labeledField("Display Name") {
                    TextField(account.kind.defaultDisplayName, text: $account.name)
                        .textFieldStyle(.roundedBorder)
                }
                labeledField("API Key / Access Token") {
                    SecureField("sk-...", text: $account.apiKey)
                        .textFieldStyle(.roundedBorder)
                }
                labeledField("Base URL") {
                    TextField(account.kind.defaultBaseURL ?? "https://...", text: $account.baseURL)
                        .textFieldStyle(.roundedBorder)
                }
                if account.kind == .customRelay {
                    labeledField("User ID (optional, NewAPI / OneAPI)") {
                        TextField("e.g. 1234", text: $account.userID)
                            .textFieldStyle(.roundedBorder)
                    }
                }
            }
            .padding(18)

            Divider()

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
        .frame(width: 420)
    }

    private func labeledField<F: View>(_ label: String, @ViewBuilder field: () -> F) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(MagpieTheme.fg2)
            field()
        }
    }
}
