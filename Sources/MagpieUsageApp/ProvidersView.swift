import AppKit
import MagpieUsageCore
import SwiftUI

struct ProvidersView: View {
    let model: UsageViewModel
    @Binding var editor: ProviderGroup?
    @State private var disabling: ProviderGroup?
    @FocusState private var searching: Bool
    @State private var adding = false
    @State private var showOff = true
    @State private var query = ""
    @State private var masked = false

    private var entries: [ProviderGroup] {
        let items = ProviderKind.subscriptionKinds.map { kind in
            ProviderGroup(APIAccountConfig(id: "subscription-\(kind.rawValue)", kind: kind, isEnabled: model.config.enabledSubscriptions.contains(kind)))
        } + ProviderGroup.grouped(model.config.apiAccounts)
        guard let ids = model.config.providerOrder else { return items }
        let ranks = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        return items.sorted { ranks[$0.id, default: .max] < ranks[$1.id, default: .max] }
    }

    var body: some View {
        browser.onChange(of: editor?.id) { searching = editor == nil && adding }
        .alert("Turn off \(disabling?.effectiveDisplayName ?? "")?", isPresented: Binding(
            get: { disabling != nil }, set: { if !$0 { disabling = nil } }
        ), presenting: disabling) { item in
            Button("Turn off", role: .destructive) { model.saveProvider(item) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Usage checks will stop. Saved settings and keys will be kept.") }
    }

    private var browser: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if adding {
                    Button("‹  Back to added  \(entries.count)") { toggleCatalog() }.buttonStyle(MagpieButton(.ghost)).keyboardShortcut("[", modifiers: .command)
                }
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    TextField(adding ? "Find a vendor" : "Find a provider", text: $query).focused($searching)
                    if !query.isEmpty {
                        PanelAction(symbol: "xmark.circle.fill", title: "Clear search", size: 20) { query = ""; searching = true }
                    }
                }.editorInput(focused: searching).frame(minWidth: 120, maxWidth: 220)
                if !adding {
                    Button { masked.toggle() } label: {
                        Label(masked ? "Show accounts" : "Hide accounts", systemImage: masked ? "eye.slash" : "eye")
                    }.buttonStyle(MagpieButton(.ghost)).fixedSize()
                    Button { toggleCatalog() } label: {
                        Label("Add a provider", systemImage: "plus")
                    }.buttonStyle(MagpieButton(.primary)).fixedSize()
                }
            }.padding(.horizontal, 16)
            EdgeScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if adding { catalog } else { providers }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 6)
            }.id(adding)
        }
        .onChange(of: model.config.apiAccounts.count) { old, new in
            if adding && new > old { toggleCatalog() }
        }
        .onChange(of: model.config.enabledSubscriptions) {
            if adding { toggleCatalog() }
        }
        .onExitCommand {
            if !query.isEmpty { query = "" } else if adding { toggleCatalog() }
        }
    }

    private func toggleCatalog() { query = ""; adding.toggle(); searching = adding }

    @ViewBuilder private var providers: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = entries.filter {
            term.isEmpty || $0.kind.defaultDisplayName.localizedCaseInsensitiveContains(term)
                || (!masked && ($0.effectiveDisplayName.localizedCaseInsensitiveContains(term)
                    || $0.effectiveBaseURL.localizedCaseInsensitiveContains(term)
                    || $0.keys.contains { $0.name.localizedCaseInsensitiveContains(term) }))
        }
        let off = filtered.filter { !$0.isEnabled }
        let enabled = filtered.filter(\.isEnabled)
        if filtered.isEmpty { Text("No matching providers").foregroundStyle(.secondary) }
        if !enabled.isEmpty { list(enabled) }
        if !off.isEmpty {
            Button { showOff.toggle() } label: {
                HStack(spacing: 6) {
                    Text("Disabled providers (\(off.count))")
                    Image(systemName: showOff || !term.isEmpty ? "chevron.down" : "chevron.right").font(.system(size: 10))
                }.padding(.vertical, 5)
            }.buttonStyle(MagpieButton(.ghost)).disabled(!term.isEmpty).padding(.top, 5)
            if showOff || !term.isEmpty { list(off) }
        }
    }

    private func list(_ accounts: [ProviderGroup]) -> some View {
        let balances = Dictionary(uniqueKeysWithValues: model.snapshots.compactMap { snapshot in
            snapshot.balance.map { (snapshot.id, $0) }
        })
        return PreferenceList {
            ReorderRows(items: accounts, move: moveProvider, kind: \.iconKind, name: \.effectiveDisplayName) { item, grip in
                HStack(spacing: 12) {
                    grip.providerHandle(brand: item.brand).opacity(item.isEnabled ? 1 : 0.45)
                    identity(item, balances: balances)
                    credential(item)
                    Toggle(item.effectiveDisplayName, isOn: Binding(get: { item.isEnabled }, set: { enabled in
                        var updated = item
                        updated.isEnabled = enabled
                        if enabled { model.saveProvider(updated) } else { disabling = updated }
                    })).toggleStyle(MagpieToggle(monochrome: true))
                    PanelAction(symbol: "chevron.right", title: "Edit \(item.effectiveDisplayName)", size: 20) { editor = item }
                }.padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 7).frame(minHeight: 49)
                .overlay(alignment: .top) {
                    if item.id != accounts.first?.id { MagpieTheme.lineSoft.frame(height: 1) }
                }
                .contextMenu {
                    Button("Move to Top") { moveProvider(item.id, to: accounts[0].id) }
                        .disabled(item.id == accounts.first?.id)
                    Button("Move to Bottom") { moveProvider(item.id, to: accounts[accounts.count - 1].id) }
                        .disabled(item.id == accounts.last?.id)
                    if item.kind.category == .apiBalance {
                        Button("Copy API keys") { copyToClipboard(item.keys.map(\.value).joined(separator: "\n")) }
                        Button("Copy Base URL") { copyToClipboard(item.effectiveBaseURL) }.disabled(item.effectiveBaseURL.isEmpty)
                    }
                }
            }
        }
    }

    private func identity(_ item: ProviderGroup, balances: [String: BalanceSummary]) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Button { editor = item } label: {
                HStack(spacing: 6) {
                    Text(masked ? item.kind.defaultDisplayName : item.effectiveDisplayName).fontWeight(.medium)
                    if !item.isEnabled { badge("Disabled") }
                    if item.kind.category == .subscription { badge("Subscription") }
                    else if item.kind != .customRelay || item.iconKind == .geminiCLI { badge("Pay-as-you-go") }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if item.kind.category == .apiBalance && !masked && !item.effectiveBaseURL.isEmpty {
                HStack(spacing: 4) {
                    CopyValue(value: item.effectiveBaseURL, title: "Base URL", host: subtitle(item))
                    if let count = item.settings.modelIDs?.count {
                        Text("· \(count) models").font(.system(size: 11.5)).foregroundStyle(MagpieTheme.muted)
                    }
                    if let balance = item.keys.lazy.compactMap({ balances[$0.id] }).first {
                        let value = UsageFormatters.formatCurrency(amount: balance.primaryAmount, currency: balance.currency)
                        Text("· " + (balance.isSpendOnly ? "Spent " : "") + value)
                            .font(.system(size: 11.5)).foregroundStyle(MagpieTheme.muted).layoutPriority(1)
                    }
                }
            } else {
                Text(subtitle(item)).font(.system(size: 11.5)).foregroundStyle(MagpieTheme.muted)
            }
        }.lineLimit(1).frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .background(Color.clear.contentShape(Rectangle()).onTapGesture { editor = item })
            .opacity(item.isEnabled ? 1 : 0.55)
    }

    private func badge(_ text: String) -> some View {
        Text(text).font(.system(size: 10)).foregroundStyle(MagpieTheme.muted).padding(.horizontal, 5)
            .frame(height: 15).background(MagpieTheme.lineSoft, in: RoundedRectangle(cornerRadius: 4))
    }

    @ViewBuilder private func credential(_ item: ProviderGroup) -> some View {
        if item.kind.category == .apiBalance, let first = item.keys.first {
            let label = item.keys.count > 1 ? "\(item.keys.count) keys" : first.shortCode
            CopyValue(value: first.value, title: item.keys.count > 1 ? "all keys" : "API key",
                      pill: masked ? "••••" : label, keys: item.keys)
                .opacity(item.isEnabled ? 1 : 0.45)
        } else {
            Button { editor = item } label: {
                HStack(spacing: 6) {
                    Circle().fill(MagpieTheme.green).frame(width: 6, height: 6)
                    Text("Local").font(.system(size: 11.5)).foregroundStyle(MagpieTheme.muted)
                }.padding(.horizontal, 8).frame(width: 128, height: 22, alignment: .leading)
            }.buttonStyle(MagpieButton(.tile)).opacity(item.isEnabled ? 1 : 0.45)
        }
    }

    private func moveProvider(_ id: String, to target: String) {
        var groups = entries
        guard let from = groups.firstIndex(where: { $0.id == id }), let to = groups.firstIndex(where: { $0.id == target }) else { return }
        groups.insert(groups.remove(at: from), at: to)
        model.config.providerOrder = groups.flatMap { $0.keys.map(\.id) }
        model.saveConfig()
    }

    private func subtitle(_ item: ProviderGroup) -> String {
        if item.kind == .antigravity {
            switch model.config.antigravitySourceMode {
            case .auto: return "agy usage --json · passive statusLine"
            case .cliOnly: return "agy usage --json"
            case .statusLineOnly: return "Passive statusLine"
            }
        }
        if item.kind.category == .subscription { return "CodexBar CLI" }
        guard !masked, let url = URL(string: item.effectiveBaseURL), let host = url.host else { return "API key" }
        return host + (url.port.map { ":\($0)" } ?? "")
    }

    @ViewBuilder private var catalog: some View {
        let kinds = ProviderKind.allCases.filter { $0 != .customRelay && (query.isEmpty || $0.defaultDisplayName.localizedCaseInsensitiveContains(query)) }
        let custom = "Custom · API key / Access token · OpenAI-compatible · OneAPI · NewAPI · Relay · 自定义中转站"
        if query.isEmpty || custom.localizedCaseInsensitiveContains(query) {
            Button { editor = ProviderGroup(APIAccountConfig(kind: .customRelay, name: "")) } label: {
                HStack(spacing: 10) {
                    ProviderBrandIconView(kind: .customRelay, size: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Custom · API key or access token").fontWeight(.medium)
                        Text("OpenAI-compatible relay, OneAPI or NewAPI").font(.system(size: 11.5)).foregroundStyle(MagpieTheme.muted)
                    }
                    Spacer()
                    Image(systemName: "plus").foregroundStyle(MagpieTheme.muted)
                }.padding(10).background(MagpieTheme.settingsCard, in: RoundedRectangle(cornerRadius: 10))
            }.buttonStyle(MagpieButton(.tile))
        } else if kinds.isEmpty { Text("No matching vendors").foregroundStyle(.secondary) }
        ForEach(ProviderCategory.allCases, id: \.self) { category in
            let matches = kinds.filter { $0.category == category }
            if !matches.isEmpty {
                Text(category == .subscription ? "Subscriptions" : "API keys").fontWeight(.semibold).padding(.leading, 8).padding(.top, 14)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 1) {
                    ForEach(matches) { kind in
                        let existing = entries.filter { $0.kind == kind && $0.isEnabled }
                        Button {
                            if category == .subscription {
                                editor = ProviderGroup(APIAccountConfig(id: "subscription-\(kind.rawValue)", kind: kind))
                            } else { editor = ProviderGroup(APIAccountConfig(kind: kind)) }
                        } label: {
                            HStack(spacing: 10) {
                                ProviderBrandIconView(kind: kind, size: 18)
                                Text(kind.defaultDisplayName)
                                Spacer(minLength: 0)
                                if !existing.isEmpty { Circle().fill(MagpieTheme.green).frame(width: 6, height: 6).accessibilityLabel("Added") }
                            }.frame(height: 34).padding(.horizontal, 8).contentShape(Rectangle())
                        }.buttonStyle(MagpieButton(.tile))
                    }
                }
            }
        }
    }
}

private extension ProviderGroup {
    @MainActor var brand: NSImage? {
        BrandIconLoader.custom(settings.icon) ?? (URL(string: effectiveBaseURL)?.host == "open.bigmodel.cn" ? BrandIconLoader.zhipu : nil)
    }

    var iconKind: ProviderKind {
        guard kind == .customRelay else { return kind }
        switch URL(string: effectiveBaseURL)?.host {
        case "generativelanguage.googleapis.com": return .geminiCLI
        case "api.anthropic.com": return .claudeCode
        case "api.deepseek.com": return .deepSeek
        default: return kind
        }
    }

    var website: URL? {
        switch iconKind {
        case .deepSeek: return URL(string: "https://platform.deepseek.com")
        case .geminiCLI: return URL(string: "https://aistudio.google.com")
        case .openAIAdmin: return URL(string: "https://platform.openai.com")
        case .anthropicAdmin, .claudeCode: return URL(string: "https://console.anthropic.com")
        default:
            guard settings.validBaseURL, var url = URLComponents(string: effectiveBaseURL) else { return nil }
            url.path = ""
            return url.url
        }
    }
}

private extension UsageViewModel {
    func saveProvider(_ item: ProviderGroup, replacing original: ProviderGroup? = nil) {
        if item.kind.category == .subscription {
            if !item.isEnabled { config.enabledSubscriptions.removeAll { $0 == item.kind } }
            else if !config.enabledSubscriptions.contains(item.kind) { config.enabledSubscriptions.append(item.kind) }
            saveConfig()
            if item.isEnabled { refreshSingle(id: item.id) }
            return
        }
        let accounts = item.accounts
        let old = Set((original ?? item).keys.map(\.id))
        let removed = old.subtracting(accounts.map(\.id))
        var updated = config
        let index = updated.apiAccounts.firstIndex { old.contains($0.id) } ?? updated.apiAccounts.endIndex
        updated.apiAccounts.removeAll { old.contains($0.id) }
        updated.apiAccounts.insert(contentsOf: accounts, at: index)
        if var order = updated.providerOrder {
            let position = order.firstIndex(where: old.contains) ?? order.endIndex
            order.removeAll(where: old.contains)
            order.insert(contentsOf: accounts.map(\.id), at: position)
            updated.providerOrder = order
        }
        updated.hiddenMenuBarIDs?.subtract(removed)
        updated.hiddenPanelIDs?.subtract(removed)
        updated.panelOrder?.removeAll(where: removed.contains)
        updated.menuBarOrder?.removeAll(where: removed.contains)
        for id in removed { updated.menuBarWindows?[id] = nil }
        config = updated
        saveConfig()
        for account in accounts where account.isEnabled { refreshSingle(id: account.id) }
    }
}

struct ProviderEditor: View {
    let model: UsageViewModel
    let initial: ProviderGroup
    let close: () -> Void
    @State private var keys: [ProviderGroup.Key]
    @State private var editingKey: String?
    @State private var draft: APIAccountConfig
    @State private var source: AntigravitySourceMode
    @State private var path: String
    @State private var customQuery: Bool
    @State private var query: BalanceQuery
    @State private var testTask: Task<Void, Never>?
    @State private var testResult: String?
    @State private var testFailed = false
    private enum Confirmation: Equatable { case remove, discard, disable, removeKey(String), disableKey(String) }
    @State private var confirmation: Confirmation?
    @State private var advanced = false
    @State private var formHeight: CGFloat = 200

    init(model: UsageViewModel, initial: ProviderGroup, close: @escaping () -> Void) {
        self.model = model; self.initial = initial; self.close = close
        _draft = State(initialValue: initial.settings)
        _keys = State(initialValue: initial.keys)
        _customQuery = State(initialValue: initial.settings.balanceQuery != nil)
        _query = State(initialValue: initial.settings.balanceQuery ?? BalanceQuery())
        _source = State(initialValue: model.config.antigravitySourceMode)
        _path = State(initialValue: model.config.antigravityCLIPath)
    }

    private var api: Bool { initial.kind.category == .apiBalance }
    private var new: Bool { api && !model.config.apiAccounts.contains(where: { $0.id == initial.id }) }
    private var group: ProviderGroup {
        var value = initial
        value.settings = draft
        value.settings.balanceQuery = customQuery ? query : nil
        value.keys = keys
        return value
    }

    private var account: APIAccountConfig {
        var value = group.settings
        let selected = keys.first { $0.id == editingKey } ?? keys.first(where: \.enabled) ?? keys.first
        value.apiKey = selected?.value.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value
    }

    private var queryError: String? {
        guard customQuery else { return nil }
        do { _ = try query.request(for: account); return nil }
        catch { return error.localizedDescription }
    }

    private var valid: Bool {
        guard api else { return true }
        guard !keys.isEmpty, keys.allSatisfy({ !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return false }
        if customQuery { return queryError == nil }
        guard draft.validBaseURL else { return false }
        if let format = draft.relayFormat, format != .automatic, draft.relayEndpoint(format) == nil { return false }
        return true
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.30).onTapGesture(perform: cancel)
            card.padding(.horizontal, 20).padding(.vertical, 12)
        }
    }

    private var card: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button("‹ Providers", action: cancel)
                    .buttonStyle(MagpieButton(.ghost)).padding(.leading, -7).keyboardShortcut("[", modifiers: .command)
                if initial.kind == .customRelay && new && draft.icon == nil {
                    Image(systemName: "cube").font(.system(size: 16)).foregroundStyle(MagpieTheme.fg2)
                } else {
                    ProviderBrandIconView(kind: group.iconKind, size: 20, brand: group.brand)
                }
                Text(new && draft.kind == .customRelay ? "Custom provider" : initial.effectiveDisplayName)
                    .fontWeight(.semibold).lineLimit(1)
                Spacer()
                if !new {
                    if api, let site = initial.website, let host = site.host {
                        Link("\(host) ↗", destination: site).font(.system(size: 12)).foregroundStyle(MagpieTheme.accent).lineLimit(1)
                    }
                    Toggle("Enabled", isOn: Binding(get: { draft.isEnabled }, set: { enabled in
                        if !enabled && initial.isEnabled { confirmation = .disable }
                        else { draft.isEnabled = enabled }
                    })).toggleStyle(MagpieToggle(monochrome: true))
                }
            }.padding(.horizontal, 18).frame(height: 48)
            EdgeScrollView {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 10) {
                    if api { apiFields } else { subscriptionFields }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 12)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { formHeight = ceil($0) }
            }.frame(maxHeight: formHeight).contentShape(Rectangle())
            if let result = testResult ?? queryError {
                Text(result).font(.caption).monospacedDigit().foregroundStyle(testFailed || testResult == nil ? MagpieTheme.red : MagpieTheme.green)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.vertical, 6).textSelection(.enabled)
            }
            HStack(spacing: 5) {
                if api && !new {
                    Button { confirmation = .remove } label: {
                        Text("Remove…").foregroundStyle(MagpieTheme.red)
                    }.buttonStyle(MagpieButton(.ghost)).padding(.leading, -7)
                    CopyValue(value: "", title: "all keys", keys: keys)
                }
                Spacer()
                if api {
                    if testTask != nil { ProgressView().controlSize(.mini) }
                    Button("Test", action: test).buttonStyle(MagpieButton(.ghost))
                        .disabled(!valid || testTask != nil)
                }
                Button(new ? "Cancel" : "Close", action: cancel).buttonStyle(MagpieButton(.ghost)).keyboardShortcut(.cancelAction)
                Button(new ? "Add" : "Save", action: save)
                    .buttonStyle(MagpieButton(.primary)).keyboardShortcut(.defaultAction).disabled(!valid)
            }.padding(.horizontal, 18).frame(height: 48)
        }
        .frame(maxWidth: 880)
        .background(MagpieTheme.settingsCard, in: RoundedRectangle(cornerRadius: 14))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(MagpieTheme.line, lineWidth: 0.75).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.25), radius: 22, y: 10)
        .contentShape(Rectangle())
        .alert(confirmationTitle,
               isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
               presenting: confirmation) { action in
            Button("Cancel", role: .cancel) {}
            switch action {
            case .remove: Button("Remove", role: .destructive, action: delete)
            case .discard: Button("Discard", role: .destructive, action: close)
            case .disable: Button("Turn off", role: .destructive) { draft.isEnabled = false }
            case .disableKey(let id):
                Button("Disable", role: .destructive) {
                    if let index = keys.firstIndex(where: { $0.id == id }) { keys[index].enabled = false }
                }
            case .removeKey(let id):
                Button("Remove", role: .destructive) {
                    keys.removeAll { $0.id == id }
                    if editingKey == id { editingKey = nil }
                }
            }
        }
        .onChange(of: draft.apiRoot) { old, new in
            draft.modelIDs = nil
            let from = URL(string: old), to = URL(string: new)
            if from?.host != to?.host || from?.port != to?.port || from?.scheme != to?.scheme {
                draft.insecureSkipVerify = nil
            }
        }
        .onChange(of: account) { resetTest() }
        .onDisappear { resetTest() }
    }

    private var confirmationTitle: String {
        switch confirmation {
        case .discard: "Discard unsaved changes?"
        case .disable: "Turn off \(initial.effectiveDisplayName) on save?"
        case .removeKey: "Remove this API key on save?"
        case .disableKey: "Stop checking this key on save?"
        case .remove, nil: "Remove \(initial.effectiveDisplayName) and its saved keys from this Mac?"
        }
    }

    private func resetTest() {
        testTask?.cancel()
        testTask = nil
        testResult = nil
    }

    private func test() {
        let input = account
        testResult = nil
        testTask = Task {
            let snapshot = await APIBalanceClient().fetch(account: input)
            guard !Task.isCancelled, input == account else { return }
            testTask = nil
            testFailed = snapshot.status != .ready
            if let balance = snapshot.balance {
                testResult = balance.primaryLabel + " · " + UsageFormatters.formatCurrency(amount: balance.primaryAmount, currency: balance.currency)
            } else if case .error(let message) = snapshot.status {
                testResult = message
            } else if case .unsupported(let reason) = snapshot.status {
                testResult = reason
            } else if case .unavailable(let reason, _) = snapshot.status {
                testResult = reason
            } else {
                testResult = "Received \(snapshot.windows.count) allowance windows."
            }
        }
    }

    @ViewBuilder private var apiFields: some View {
        let custom = initial.kind == .customRelay
        let keyHint = custom ? "API key or access token" : "Paste an API key"
        GridRow {
            fieldLabel("Name").gridColumnAlignment(.trailing)
            ProviderField("Name", custom ? "e.g. My Relay" : initial.kind.defaultDisplayName, $draft.name,
                          focus: new)
        }
        if !new {
            GridRow {
                fieldLabel("Accounts")
                accountsCard
            }
        }
        GridRow {
            fieldLabel("Base URL")
            ProviderField("Base URL", custom ? "https://…/v1" : initial.effectiveBaseURL, $draft.baseURL,
                          fallback: initial.kind.defaultBaseURL ?? "", hideable: true)
        }
        if !customQuery && !draft.baseURL.isEmpty && !draft.validBaseURL {
            GridRow { Color.clear.frame(width: 1, height: 1); Text("Use HTTPS or local HTTP without credentials, a query or a fragment.").font(.caption).foregroundStyle(MagpieTheme.red) }
        }
        if new {
            GridRow {
                fieldLabel("API key")
                ProviderField("API key", keyHint, $keys[0].value, secret: true)
            }
            GridRow {
                Color.clear.frame(width: 1, height: 1)
                ProviderField("Key name", "Name (optional), e.g. Team", $keys[0].name)
            }
        }
        GridRow {
            fieldLabel("Icon").gridCellAnchor(.trailing)
            IconPicker(draft: $draft, kind: group.iconKind, preview: group.brand, store: model.configStore)
        }
        if draft.effectiveBaseURL.lowercased().hasPrefix("https://") {
            GridRow {
                fieldLabel("Certificate")
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Skip TLS certificate verification", isOn: Binding(
                        get: { draft.insecureSkipVerify == true }, set: { draft.insecureSkipVerify = $0 ? true : nil }
                    )).toggleStyle(MagpieToggle(checkbox: true))
                    Text("Only on trusted networks. An attacker could intercept your API key.")
                        .font(.caption).foregroundStyle(MagpieTheme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        if !draft.isBalanceCredential {
            GridRow {
                fieldLabel("Models")
                ModelPicker(account: account, ids: $draft.modelIDs)
            }
        }
        GridRow {
            Color.clear.frame(width: 1, height: 1)
            Button { advanced.toggle() } label: {
                HStack(spacing: 5) {
                    Text("Advanced")
                    Image(systemName: advanced ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .medium))
                }.foregroundStyle(MagpieTheme.fg2)
            }.buttonStyle(MagpieButton(.ghost)).padding(.leading, -7)
        }
        if advanced { balanceFields }
    }

    private var accountsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach($keys) { $key in
                let id = key.id
                let editing = editingKey == id
                HStack(spacing: 6) {
                    Button {
                        if key.enabled { confirmation = .disableKey(id) } else { key.enabled = true }
                    } label: {
                        Image(systemName: key.enabled ? "checkmark.circle.fill" : "circle").font(.system(size: 16))
                    }.accessibilityLabel(key.enabled ? "Disable key" : "Enable key")
                    Button { editingKey = editing ? nil : id } label: {
                        Text(key.name.isEmpty ? "API key" : key.name).fontWeight(.medium).lineLimit(1)
                    }
                    Text(key.shortCode).font(.system(size: 11, design: .monospaced)).foregroundStyle(MagpieTheme.muted)
                        .padding(.horizontal, 6).frame(height: 19).background(MagpieTheme.lineSoft, in: RoundedRectangle(cornerRadius: 5))
                    CopyValue(value: key.value, title: "API key", icon: true)
                    PanelAction(symbol: editing ? "checkmark" : "pencil", title: editing ? "Done" : "Edit key", size: 22) {
                        editingKey = editing ? nil : id
                    }
                    Spacer(minLength: 0)
                    Button(key.enabled ? "Disable" : "Enable") {
                        if key.enabled { confirmation = .disableKey(id) } else { key.enabled = true }
                    }.buttonStyle(MagpieButton(.ghost))
                    Button("Remove") { confirmation = keys.count == 1 ? .remove : .removeKey(id) }
                        .buttonStyle(MagpieButton(.ghost))
                }.frame(minHeight: 39).padding(.horizontal, 10)
                if editing {
                    VStack(spacing: 6) {
                        ProviderField("Key name", "Name (optional), e.g. Team", $key.name)
                        ProviderField("API key", "Paste an API key", $key.value, secret: true, focus: true)
                    }.padding(.horizontal, 10).padding(.bottom, 10)
                }
                MagpieTheme.lineSoft.frame(height: 1)
            }
            Button {
                let key = ProviderGroup.Key()
                keys.append(key)
                editingKey = key.id
            } label: {
                Label("Add another key", systemImage: "plus.circle").frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                    .padding(.horizontal, 10).contentShape(Rectangle())
            }.buttonStyle(MagpieButton(.tile))
            MagpieTheme.lineSoft.frame(height: 1)
            CopyValue(value: "", title: "all keys", keys: keys, copyAll: true)
        }
        .background(MagpieTheme.settingsCard, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(MagpieTheme.line, lineWidth: 1).allowsHitTesting(false))
    }

    private func fieldLabel(_ label: String) -> some View {
        Text(label).font(.system(size: 12)).foregroundStyle(MagpieTheme.fg2)
            .frame(width: 84, alignment: .trailing).multilineTextAlignment(.trailing)
    }

    @ViewBuilder private var balanceFields: some View {
        GridRow {
            fieldLabel("Balance query")
            Segments(options: [false, true], value: $customQuery, title: { $0 ? "Custom" : "Preset" })
        }
        if customQuery {
            queryFields
        } else if initial.kind == .customRelay {
            let format = draft.relayFormat ?? .automatic
            GridRow {
                fieldLabel("Balance")
                Segments(options: RelayFormat.allCases, value: Binding(get: { draft.relayFormat ?? .automatic }, set: {
                    draft.relayFormat = $0
                    draft.noBalanceProbe = nil
                    draft.relayPath = nil
                }), title: { $0.rawValue })
            }
            if format == .automatic && draft.noBalanceProbe == true {
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    Button("Enable automatic balance checks") { draft.noBalanceProbe = nil }.buttonStyle(MagpieButton(.secondary))
                }
            }
            if format != .automatic {
                GridRow {
                    fieldLabel(format == .billing ? "Billing prefix" : "Balance path")
                    VStack(alignment: .leading, spacing: 3) {
                        ProviderField("Balance path", format.defaultPath, Binding(get: { draft.relayPath ?? "" }, set: { draft.relayPath = $0 }), fallback: format.defaultPath)
                        if draft.validBaseURL && draft.relayEndpoint(format) == nil {
                            Text("Enter a path starting with /, not a URL.").font(.caption).foregroundStyle(MagpieTheme.red)
                        } else if format == .billing {
                            Text("Reads /subscription and /usage under this prefix.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if format == .automatic || format == .user {
                GridRow { fieldLabel("User ID"); ProviderField("User ID", "Optional for NewAPI and OneAPI", $draft.userID) }
            }
        }
    }

    @ViewBuilder private var queryFields: some View {
        GridRow {
            fieldLabel("Balance URL")
            VStack(alignment: .leading, spacing: 3) {
                ProviderField("Balance URL", "HTTPS URL or /path", $query.endpoint)
                if let host = (try? query.request(for: account))?.url?.host {
                    Text("GET · Sends credentials to \(host)").font(.caption).foregroundStyle(MagpieTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        GridRow {
            fieldLabel("API key header")
            ProviderField("API key header", "Blank: Bearer token · Enter a name for the raw key", $query.keyHeader)
        }
        GridRow {
            fieldLabel("Extra headers")
            VStack(alignment: .leading, spacing: 5) {
                ForEach($query.headers) { $header in
                    HStack(spacing: 5) {
                        ProviderField("Header", "New-Api-User", $header.name)
                        ProviderField("Value", "Value", $header.value, secret: true)
                        PanelAction(symbol: "minus.circle", title: "Remove header") {
                            let id = header.id
                            query.headers.removeAll { $0.id == id }
                        }
                    }
                }
                Button("Add header") { query.headers.append(.init()) }.buttonStyle(MagpieButton(.secondary))
            }
        }
        GridRow { fieldLabel("JSON path"); ProviderField("JSON path", "balance_infos.0.total_balance", $query.field) }
        GridRow {
            fieldLabel("Divisor")
            HStack(spacing: 8) {
                ProviderField("Divisor", "1", $query.divisor)
                Segments(options: ["USD", "CNY", "Credits"], value: $query.currency, title: { $0 == "USD" ? "$" : $0 == "CNY" ? "¥" : $0 })
            }
        }
    }

    @ViewBuilder private var subscriptionFields: some View {
        GridRow {
            fieldLabel("Accounts")
            Text(initial.kind == .antigravity ? "Read the current local account with agy usage --json or a passive statusLine snapshot." : "Reads the account signed in to \(initial.kind.defaultDisplayName) through the local CodexBar CLI.")
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
        if initial.kind == .antigravity {
            GridRow {
                fieldLabel("Source")
                Segments(options: AntigravitySourceMode.allCases, value: $source, title: {
                    switch $0 { case .auto: "Automatic"; case .cliOnly: "CLI only"; case .statusLineOnly: "statusLine only" }
                })
            }
            if source != .statusLineOnly {
                GridRow { fieldLabel("CLI path"); ProviderField("CLI path", "Detect agy automatically", $path) }
            }
        }
    }

    private func cancel() {
        if group != initial || path != model.config.antigravityCLIPath || source != model.config.antigravitySourceMode { confirmation = .discard }
        else { close() }
    }

    private func save() {
        if draft.kind == .antigravity {
            model.config.antigravitySourceMode = source
            model.config.antigravityCLIPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        model.saveProvider(group, replacing: initial)
        close()
    }

    private func delete() {
        var deleted = initial
        deleted.keys = []
        model.saveProvider(deleted, replacing: initial)
        close()
    }
}

private struct ProviderField: View {
    let title: String
    let hint: String
    @Binding var value: String
    let fallback: String
    let secret: Bool
    let hideable: Bool
    let focus: Bool
    @State private var concealed: Bool
    @FocusState private var focused: Bool

    init(_ title: String, _ hint: String, _ value: Binding<String>, fallback: String = "",
         secret: Bool = false, hideable: Bool = false, focus: Bool = false) {
        self.title = title
        self.hint = hint
        _value = value
        self.fallback = fallback
        self.secret = secret
        self.hideable = hideable || secret
        self.focus = focus
        _concealed = State(initialValue: secret)
    }

    var body: some View {
        HStack(spacing: 4) {
            Group {
                if concealed { SecureField(hint, text: $value) }
                else { TextField(hint, text: $value) }
            }.focused($focused).accessibilityLabel(title).editorInput(focused: focused)
            if hideable {
                Button(concealed ? "Show" : "Hide") { concealed.toggle() }
                    .buttonStyle(MagpieButton(.ghost)).fixedSize()
                    .accessibilityLabel((concealed ? "Show " : "Hide ") + title)
            }
            if !value.isEmpty || !fallback.isEmpty {
                CopyValue(value: value.isEmpty ? fallback : value, title: title)
            }
        }
        .onAppear { if focus { focused = true } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            if secret { concealed = true }
        }
    }
}

@MainActor @discardableResult
private func copyToClipboard(_ value: String) -> Bool {
    let board = NSPasteboard.general
    board.clearContents()
    return board.setString(value, forType: .string)
}

private struct CopyValue: View {
    let value: String
    let title: String
    var pill: String?
    var host: String?
    var keys: [ProviderGroup.Key] = []
    var icon = false
    var copyAll = false
    @State private var copied: Bool?
    @State private var reset: Task<Void, Never>?

    var body: some View {
        let label = copied.map { $0 ? "Copied" : "Copy failed" } ?? "Copy \(title)"
        Button {
            copied = copyToClipboard(keys.isEmpty ? value : keys.map(\.value).joined(separator: "\n"))
            reset?.cancel()
            reset = Task {
                try? await Task.sleep(for: .milliseconds(1500))
                if !Task.isCancelled { copied = nil }
            }
        } label: {
            if copyAll {
                Label(copied == nil ? "Copy all (\(keys.count) \(keys.count == 1 ? "key" : "keys"))" : label,
                      systemImage: copied == true ? "checkmark.circle" : "doc.on.doc")
                    .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading).padding(.horizontal, 10)
            } else if icon {
                Image(systemName: copied.map { $0 ? "checkmark" : "exclamationmark.triangle" } ?? "doc.on.doc")
                    .font(.system(size: 12)).frame(width: 22, height: 22)
                    .foregroundStyle(copied == true ? MagpieTheme.green : MagpieTheme.muted)
            } else if let pill {
                HStack(spacing: 6) {
                    Circle().fill(MagpieTheme.green).frame(width: 6, height: 6)
                    Text(copied == nil ? pill : label).font(.system(size: 11, design: .monospaced))
                    Spacer(minLength: 0)
                }.lineLimit(1).padding(.horizontal, 8).frame(width: 128, height: 22)
            } else {
                Text(copied == nil ? host ?? "Copy" : label)
                    .font(.system(size: host == nil ? 12 : 11.5))
                    .foregroundStyle(copied.map { $0 ? MagpieTheme.green : MagpieTheme.red } ?? MagpieTheme.muted)
                    .frame(width: host == nil ? 54 : nil, height: host == nil ? 22 : nil)
                    .lineLimit(1)
            }
        }.buttonStyle(MagpieButton(.icon))
        .accessibilityLabel(label).help(label).disabled(keys.isEmpty ? value.isEmpty : keys.contains { $0.value.isEmpty })
        .onDisappear { reset?.cancel() }
    }
}

extension View {
    func editorInput(focused: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7)
        return textFieldStyle(.plain).font(.system(size: 12.5)).padding(.horizontal, 9).frame(height: 28)
            .background(MagpieTheme.settingsCard, in: shape)
            .overlay(shape.strokeBorder(focused ? MagpieTheme.accent : MagpieTheme.line, lineWidth: 1).allowsHitTesting(false))
            .background(shape.stroke(MagpieTheme.accent.opacity(focused ? 0.24 : 0), lineWidth: 6))
    }
}
