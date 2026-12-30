import MagpieUsageCore
import SwiftUI

struct ProvidersView: View {
    let model: UsageViewModel
    @Binding var editor: APIAccountConfig?
    @State private var adding = false
    @State private var showOff = false
    @State private var query = ""
    @State private var masked = false

    private var entries: [APIAccountConfig] {
        let items = ProviderKind.subscriptionKinds.map { kind in
            APIAccountConfig(id: "subscription-\(kind.rawValue)", kind: kind, isEnabled: model.config.enabledSubscriptions.contains(kind))
        } + model.config.apiAccounts
        guard let ids = model.config.providerOrder else { return items }
        return items.sorted { (ids.firstIndex(of: $0.id) ?? .max) < (ids.firstIndex(of: $1.id) ?? .max) }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if adding {
                    Button("‹  Back to added  \(entries.count)") { toggleCatalog() }.buttonStyle(MagpieButton(.ghost)).keyboardShortcut("[", modifiers: .command)
                }
                Spacer(minLength: 0)
                TextField(adding ? "Find a vendor" : "Find a provider", text: $query).textFieldStyle(.plain).editorInput().frame(width: 160)
                if !adding {
                    PanelAction(symbol: masked ? "eye.slash" : "eye", title: "Mask accounts") { masked.toggle() }
                    Button("Add a provider") { toggleCatalog() }.buttonStyle(MagpieButton(.primary))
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

    private func toggleCatalog() { query = ""; adding.toggle() }

    @ViewBuilder private var providers: some View {
        let filtered = entries.filter { query.isEmpty || $0.effectiveDisplayName.localizedCaseInsensitiveContains(query) || $0.kind.defaultDisplayName.localizedCaseInsensitiveContains(query) }
        let off = filtered.filter { !$0.isEnabled }
        let enabled = filtered.filter(\.isEnabled)
        if filtered.isEmpty { Text("No matching providers").foregroundStyle(.secondary) }
        if !enabled.isEmpty { list(enabled) }
        if !off.isEmpty {
            Button { showOff.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: showOff ? "chevron.down" : "chevron.right")
                    Text("TURNED OFF").tracking(0.6)
                    Text("\(off.count)").foregroundStyle(.secondary)
                }.font(.system(size: 11, weight: .semibold)).padding(.vertical, 5)
            }.buttonStyle(MagpieButton(.ghost))
            if showOff || !query.isEmpty { list(off) }
        }
    }

    private func list(_ accounts: [APIAccountConfig]) -> some View {
        PreferenceList {
            ReorderRows(items: accounts, move: moveProvider, kind: \.kind, name: \.effectiveDisplayName) { item, grip in
                HStack(spacing: 12) {
                    grip
                    Button { editor = item } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(masked ? item.kind.defaultDisplayName : item.effectiveDisplayName).fontWeight(.medium)
                                Text(subtitle(item)).font(.system(size: 11.5)).foregroundStyle(MagpieTheme.muted)
                            }.fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            Text(item.kind.category == .subscription ? "Local" : masked ? "••••" : item.maskedKey)
                                .font(.system(size: 11)).foregroundStyle(MagpieTheme.fg2).padding(.horizontal, 7).frame(height: 20)
                                .background(MagpieTheme.pill, in: Capsule())
                        }.contentShape(Rectangle())
                    }.buttonStyle(MagpieButton(.tile))
                    Toggle(item.effectiveDisplayName, isOn: Binding(get: { item.isEnabled }, set: { enabled in
                        var updated = item
                        updated.isEnabled = enabled
                        model.saveProvider(updated)
                    })).toggleStyle(MagpieToggle())
                    PanelAction(symbol: "chevron.right", title: "Edit \(item.effectiveDisplayName)", size: 22) { editor = item }
                }.padding(.leading, 14).padding(.trailing, 12).padding(.vertical, 7).frame(minHeight: 48)
                .overlay(alignment: .top) { if item.id != accounts.first?.id { Divider() } }
            }
        }
    }

    private func moveProvider(_ id: String, to target: String) {
        var ids = entries.map(\.id)
        guard let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: target) else { return }
        ids.insert(ids.remove(at: from), at: to)
        model.config.providerOrder = ids
        model.saveConfig()
    }

    private func subtitle(_ item: APIAccountConfig) -> String {
        if item.kind == .antigravity {
            switch model.config.antigravitySourceMode {
            case .auto: return "agy usage --json · passive statusLine"
            case .cliOnly: return "agy usage --json"
            case .statusLineOnly: return "Passive statusLine"
            }
        }
        if item.kind.category == .subscription { return "CodexBar CLI" }
        return masked ? "API key" : URL(string: item.effectiveBaseURL)?.host ?? item.kind.defaultDisplayName
    }

    @ViewBuilder private var catalog: some View {
        let kinds = ProviderKind.allCases.filter { $0 != .customRelay && (query.isEmpty || $0.defaultDisplayName.localizedCaseInsensitiveContains(query)) }
        let custom = "Custom · API key / Access token · OpenAI-compatible · OneAPI · NewAPI · Relay · 自定义中转站"
        if query.isEmpty || custom.localizedCaseInsensitiveContains(query) {
            Button { editor = APIAccountConfig(kind: .customRelay, name: "") } label: {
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
                                editor = APIAccountConfig(id: "subscription-\(kind.rawValue)", kind: kind)
                            } else { editor = APIAccountConfig(kind: kind) }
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

private extension UsageViewModel {
    func saveProvider(_ item: APIAccountConfig) {
        if item.kind.category == .subscription {
            if !item.isEnabled { config.enabledSubscriptions.removeAll { $0 == item.kind } }
            else if !config.enabledSubscriptions.contains(item.kind) { config.enabledSubscriptions.append(item.kind) }
        } else if let index = config.apiAccounts.firstIndex(where: { $0.id == item.id }) {
            config.apiAccounts[index] = item
        } else { config.apiAccounts.append(item) }
        saveConfig()
        if item.isEnabled { refreshSingle(id: item.id) }
    }
}

struct ProviderEditor: View {
    let model: UsageViewModel
    let initial: APIAccountConfig
    let close: () -> Void
    @State private var draft: APIAccountConfig
    @State private var source: AntigravitySourceMode
    @State private var path: String
    @State private var reveal = false
    @State private var customQuery: Bool
    @State private var query: BalanceQuery
    @State private var testTask: Task<Void, Never>?
    @State private var testResult: String?
    @State private var testFailed = false
    private enum Confirmation { case remove, discard }
    @State private var confirmation: Confirmation?
    @State private var bodyHeight: CGFloat = 200
    @FocusState private var keyFocused: Bool

    init(model: UsageViewModel, initial: APIAccountConfig, close: @escaping () -> Void) {
        self.model = model; self.initial = initial; self.close = close
        _draft = State(initialValue: initial)
        _customQuery = State(initialValue: initial.balanceQuery != nil)
        _query = State(initialValue: initial.balanceQuery ?? BalanceQuery())
        _source = State(initialValue: model.config.antigravitySourceMode)
        _path = State(initialValue: model.config.antigravityCLIPath)
    }

    private var api: Bool { initial.kind.category == .apiBalance }
    private var new: Bool { api && !model.config.apiAccounts.contains(where: { $0.id == initial.id }) }
    private var account: APIAccountConfig {
        var value = draft
        value.balanceQuery = customQuery ? query : nil
        return value
    }

    private var queryError: String? {
        guard customQuery else { return nil }
        do { _ = try query.request(for: draft); return nil }
        catch { return error.localizedDescription }
    }

    private var valid: Bool {
        guard api else { return true }
        if customQuery { return queryError == nil }
        guard draft.validBaseURL else { return false }
        if let format = draft.relayFormat, format != .automatic, draft.relayEndpoint(format) == nil { return false }
        return !draft.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(new ? "‹  Add a provider" : "‹  Providers", action: cancel)
                    .buttonStyle(MagpieButton(.ghost)).padding(.leading, -7).disabled(confirmation != nil)
                ProviderBrandIconView(kind: draft.kind, size: 20)
                Text(new && initial.kind == .customRelay ? "Custom relay" : initial.effectiveDisplayName)
                    .fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Toggle("Enabled", isOn: $draft.isEnabled).toggleStyle(MagpieToggle()).disabled(confirmation != nil)
            }.padding(.horizontal, 18).frame(minHeight: 48)
            Divider()
            if let confirmation {
                Text(confirmation == .remove ? "Remove \(initial.effectiveDisplayName) and its saved API key from this Mac?" : "Discard unsaved changes?")
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(18)
            } else {
                EdgeScrollView {
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 10) {
                        if api { apiFields } else { subscriptionFields }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 14)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bodyHeight = ceil($0) }
                }.frame(maxHeight: bodyHeight)
            }
            if confirmation == nil, let result = testResult ?? queryError {
                Text(result).font(.caption).monospacedDigit().foregroundStyle(testFailed || testResult == nil ? MagpieTheme.red : MagpieTheme.green)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.vertical, 6).textSelection(.enabled)
            }
            Divider()
            HStack(spacing: 10) {
                if let confirmation {
                    Spacer()
                    Button(confirmation == .remove ? "Cancel" : "Keep editing") { self.confirmation = nil }
                        .buttonStyle(MagpieButton(.secondary)).keyboardShortcut(.cancelAction)
                    Button(confirmation == .remove ? "Remove" : "Discard", role: .destructive,
                           action: confirmation == .remove ? delete : close)
                        .buttonStyle(MagpieButton(.danger))
                } else {
                    if api && !new {
                        Button("Remove…", role: .destructive) { confirmation = .remove }.buttonStyle(MagpieButton(.danger))
                    }
                    Spacer()
                    if api {
                        if testTask != nil { ProgressView().controlSize(.mini) }
                        Button("Test", action: test).buttonStyle(MagpieButton(.secondary))
                            .disabled(!valid || testTask != nil)
                    }
                    Button("Cancel", action: cancel).buttonStyle(MagpieButton(.secondary)).keyboardShortcut(.cancelAction)
                    Button(new ? "Add" : "Save", action: save)
                        .buttonStyle(MagpieButton(.primary)).keyboardShortcut(.defaultAction).disabled(!valid)
                }
            }.padding(.horizontal, 18).frame(height: 48)
        }.buttonStyle(.plain).frame(maxWidth: 600).font(.system(size: 13)).foregroundStyle(MagpieTheme.fg)
            .background(MagpieTheme.settingsCard).clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(MagpieTheme.line, lineWidth: 1).allowsHitTesting(false))
            .shadow(color: .black.opacity(0.24), radius: 24, y: 12)
            .onAppear { keyFocused = new }
            .onChange(of: account) { resetTest() }
            .onDisappear { resetTest() }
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
            } else if case .error(let message) = snapshot.status, customQuery {
                testResult = message
            } else {
                testResult = testFailed ? "Check your API key, URL and balance format." : "Received \(snapshot.windows.count) allowance windows."
            }
        }
    }

    @ViewBuilder private var apiFields: some View {
        let custom = initial.kind == .customRelay
        let keyHint = custom ? "API key or access token" : "Paste an API key"
        GridRow { Text("Name"); TextField(custom ? "My relay" : initial.kind.defaultDisplayName, text: $draft.name).editorInput() }
        GridRow {
            Text("API key")
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Group {
                        if reveal { TextField(keyHint, text: $draft.apiKey) }
                        else { SecureField(keyHint, text: $draft.apiKey) }
                    }.focused($keyFocused)
                    PanelAction(symbol: reveal ? "eye.slash" : "eye", title: reveal ? "Hide key" : "Show key", size: 20) { reveal.toggle() }
                }.editorInput()
                if new { Text("Kept in ~/.config/magpie-usage/config.json, readable by you alone.").font(.caption).foregroundStyle(.secondary) }
            }
        }
        GridRow { Text("Base URL"); TextField(initial.kind == .customRelay ? "https://your-relay.example" : initial.effectiveBaseURL, text: $draft.baseURL).editorInput() }
        if !customQuery && !draft.baseURL.isEmpty && !draft.validBaseURL {
            GridRow { Color.clear.frame(width: 1, height: 1); Text("Use HTTPS or local HTTP without credentials, a query or a fragment.").font(.caption).foregroundStyle(MagpieTheme.red) }
        }
        GridRow {
            Text("Query")
            Segments(options: [false, true], value: $customQuery, title: { $0 ? "Custom" : "Preset" })
        }
        if customQuery {
            queryFields
        } else if custom {
            let format = draft.relayFormat ?? .automatic
            GridRow {
                Text("Balance")
                Segments(options: RelayFormat.allCases, value: Binding(get: { draft.relayFormat ?? .automatic }, set: {
                    draft.relayFormat = $0
                    draft.relayPath = nil
                }), title: { $0.rawValue })
            }
            if format != .automatic {
                GridRow {
                    Text(format == .billing ? "Billing prefix" : "Balance path")
                    VStack(alignment: .leading, spacing: 3) {
                        TextField(format.defaultPath, text: Binding(get: { draft.relayPath ?? "" }, set: { draft.relayPath = $0 })).editorInput()
                        if draft.validBaseURL && draft.relayEndpoint(format) == nil {
                            Text("Enter a path starting with /, not a URL.").font(.caption).foregroundStyle(MagpieTheme.red)
                        } else if format == .billing {
                            Text("Reads /subscription and /usage under this prefix.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if format == .automatic || format == .user {
                GridRow { Text("User ID"); TextField("Optional for NewAPI and OneAPI", text: $draft.userID).editorInput() }
            }
        }
    }

    @ViewBuilder private var queryFields: some View {
        GridRow {
            Text("Balance URL")
            VStack(alignment: .leading, spacing: 3) {
                TextField("HTTPS URL or /path", text: $query.endpoint).editorInput()
                if let host = (try? query.request(for: draft))?.url?.host {
                    Text("GET · Sends credentials to \(host)").font(.caption).foregroundStyle(MagpieTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        GridRow {
            Text("API key header")
            TextField("Blank: Bearer token · Enter a name for the raw key", text: $query.keyHeader).editorInput()
        }
        GridRow {
            Text("Extra headers")
            VStack(alignment: .leading, spacing: 5) {
                ForEach($query.headers) { $header in
                    HStack(spacing: 5) {
                        TextField("New-Api-User", text: $header.name).editorInput()
                        SecureField("Value", text: $header.value).editorInput()
                        PanelAction(symbol: "minus.circle", title: "Remove header") {
                            let id = header.id
                            query.headers.removeAll { $0.id == id }
                        }
                    }
                }
                Button("Add header") { query.headers.append(.init()) }.buttonStyle(MagpieButton(.secondary))
            }
        }
        GridRow { Text("JSON path"); TextField("balance_infos.0.total_balance", text: $query.field).editorInput() }
        GridRow {
            Text("Divisor")
            HStack(spacing: 8) {
                TextField("1", text: $query.divisor).editorInput()
                Segments(options: ["USD", "CNY", "Credits"], value: $query.currency, title: { $0 == "USD" ? "$" : $0 == "CNY" ? "¥" : $0 })
            }
        }
    }

    @ViewBuilder private var subscriptionFields: some View {
        GridRow {
            Text("Accounts")
            Text(initial.kind == .antigravity ? "Read the current local account with agy usage --json or a passive statusLine snapshot." : "Reads the account signed in to \(initial.kind.defaultDisplayName) through the local CodexBar CLI.")
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
        if initial.kind == .antigravity {
            GridRow {
                Text("Source")
                Segments(options: AntigravitySourceMode.allCases, value: $source, title: {
                    switch $0 { case .auto: "Automatic"; case .cliOnly: "CLI only"; case .statusLineOnly: "statusLine only" }
                })
            }
            if source != .statusLineOnly {
                GridRow { Text("CLI path"); TextField("Detect agy automatically", text: $path).editorInput() }
            }
        }
    }

    private func cancel() {
        if account != initial || path != model.config.antigravityCLIPath || source != model.config.antigravitySourceMode { confirmation = .discard }
        else { close() }
    }

    private func save() {
        if draft.kind == .antigravity {
            model.config.antigravitySourceMode = source
            model.config.antigravityCLIPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        draft.apiKey = draft.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        model.saveProvider(account)
        close()
    }

    private func delete() {
        model.config.apiAccounts.removeAll { $0.id == initial.id }
        model.config.hiddenMenuBarIDs?.remove(initial.id)
        model.config.hiddenPanelIDs?.remove(initial.id)
        model.config.providerOrder?.removeAll { $0 == initial.id }
        model.config.panelOrder?.removeAll { $0 == initial.id }
        model.config.menuBarOrder?.removeAll { $0 == initial.id }
        model.config.menuBarWindows?[initial.id] = nil
        model.saveConfig()
        close()
    }
}

private extension View {
    func editorInput() -> some View {
        textFieldStyle(.plain).font(.system(size: 12.5)).padding(.horizontal, 9).frame(height: 27)
            .background(MagpieTheme.settingsCard, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(MagpieTheme.line, lineWidth: 1).allowsHitTesting(false))
    }
}
