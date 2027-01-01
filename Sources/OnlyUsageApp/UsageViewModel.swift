import AppKit
import OnlyUsageCore
import Observation

extension QuotaWindow {
    func share(_ mode: PercentageDisplayMode) -> Double? {
        mode == .remaining ? remainingFraction : usedFraction
    }

    func pace(_ mode: PercentageDisplayMode, at date: Date) -> String? {
        guard let elapsed = elapsedFraction(at: date), let used = usedFraction else { return nil }
        let n = Int(((used - elapsed) * (mode == .used ? 100 : -100)).rounded())
        return (n > 0 ? "+" : n < 0 ? "−" : "±") + "\(abs(n))%"
    }
}

extension ProviderSnapshot {
    func selectedWindows(in config: AppConfig) -> Set<String>? {
        guard let ids = config.menuBarWindows?[id], windows.contains(where: { ids.contains($0.id) }) else { return nil }
        return ids
    }
}

struct MenuBarCell: Equatable {
    let mark: ProviderMark
    let name: String
    let rows: [String]
    let plain: Bool

    init(snapshot: ProviderSnapshot, config: AppConfig) {
        mark = config.mark(for: snapshot, menuBar: true)
        name = snapshot.displayName
        plain = config.menuBarNumbersOnly == true && config.showMenuBarPercentage
        guard config.showMenuBarPercentage else { rows = []; return }
        let picks = snapshot.selectedWindows(in: config)
        let windows = snapshot.windows.filter {
            !$0.disabled && $0.remainingFraction != nil && (picks?.contains($0.id) ?? true)
        }.sorted { ($0.windowDurationSeconds ?? .infinity) < ($1.windowDurationSeconds ?? .infinity) }
        if !windows.isEmpty {
            let now = Date()
            rows = windows.map { window in
                let value = UsageFormatters.formatPercentage(window.share(config.percentageMode))
                if config.menuBarPace == true, let pace = window.pace(config.percentageMode, at: now) {
                    return "\(value) \(pace)"
                }
                return value
            }
        } else if let balance = snapshot.balance {
            rows = [UsageFormatters.formatCurrency(amount: balance.primaryAmount, currency: balance.currency)]
        } else {
            rows = plain ? ["—"] : []
        }
    }
}

@MainActor
@Observable
final class UsageViewModel {
    var config: AppConfig {
        didSet {
            if oldValue.appearance != config.appearance {
                onAppearanceChange?(config.appearance)
            }
        }
    }
    var snapshots: [ProviderSnapshot] = []
    var hideAccounts = UserDefaults.standard.bool(forKey: "hideAccounts") {
        didSet { UserDefaults.standard.set(hideAccounts, forKey: "hideAccounts") }
    }
    private var localAccounts: [ProviderKind: SubscriptionAccount] = [:]
    @ObservationIgnored private var accountScan: Task<Void, Never>?

    func detectAccounts() {
        accountScan?.cancel()
        let path = config.antigravityCLIPath
        accountScan = Task {
            let detected = await Task.detached(priority: .utility) {
                Dictionary(uniqueKeysWithValues: ProviderKind.subscriptionKinds.map {
                    ($0, SubscriptionAccount.local($0, cliPath: path))
                })
            }.value
            guard !Task.isCancelled else { return }
            if detected != localAccounts { localAccounts = detected }
        }
    }

    func subscription(_ kind: ProviderKind) -> SubscriptionAccount {
        let local = localAccounts[kind] ?? SubscriptionAccount()
        guard let snapshot = snapshots.first(where: { $0.kind == kind }) else { return local }
        if kind == .antigravity {
            if case .unavailable(_, let hint) = snapshot.status, hint == "agy login" { return snapshot.subscription }
            return snapshot.subscription.supplementing(with: local)
        }
        return local.supplementing(with: snapshot.subscription)
    }
    var previewingAppearance = false
    var requestedAccount: String?
    private(set) var tokens = TokenHistory()
    private let tokenReader = TokenReader()
    @ObservationIgnored private var tokenScan: Task<Void, Never>?

    func readTokenHistory() {
        guard tokenScan == nil else { return }
        tokenScan = Task(priority: .utility) {
            let next = await tokenReader.scan()
            if tokens != next { tokens = next }
            tokenScan = nil
        }
    }
    private(set) var pacingSeries: [String: [PacingSeries]] = [:]
    @ObservationIgnored private(set) var configWrite: Task<Void, Never>?
    var isRefreshing: Bool { !refreshingIDs.isEmpty }
    private(set) var refreshingIDs: Set<String> = []
    private var historyWrite: Task<Void, Never>?
    var lastRefreshAt: Date?
    var menuBarImage: NSImage?

    let configStore: ConfigStore
    let historyStore: UsageHistoryStore
    private let apiClient = APIBalanceClient()
    private var savedConfig: AppConfig
    private(set) var scanningEnvironment = false
    private(set) var canScanEnvironment: Bool
    private var autoRefreshTask: Task<Void, Never>?
    var onStatusBarUpdate: (@MainActor ([MenuBarCell]) -> Void)?
    var onAppearanceChange: (@MainActor (AppAppearance) -> Void)?

    init(
        configStore: ConfigStore = ConfigStore(),
        historyStore: UsageHistoryStore = UsageHistoryStore()
    ) async {
        self.configStore = configStore
        self.historyStore = historyStore
        let loaded = await Task.detached { try? configStore.readConfig() }.value
        canScanEnvironment = loaded != nil
        let initial = loaded ?? .default
        await BrandIconLoader.preload(initial.apiAccounts, store: configStore)
        self.config = initial
        self.savedConfig = initial
        syncSnapshotsWithConfig()
        scheduleAutoRefresh()
    }

    func scanEnvironment(restoreRemoved: Bool = false) async -> Int {
        guard canScanEnvironment, !scanningEnvironment else { return 0 }
        scanningEnvironment = true
        defer { scanningEnvironment = false }
        let candidates = await Task.detached(priority: .utility) { EnvironmentKeys.scan() }.value
        let count = config.importEnvironment(candidates, restoreRemoved: restoreRemoved)
        if count > 0 {
            saveConfig()
            for account in config.apiAccounts.suffix(count) where account.isEnabled {
                refreshSingle(id: account.id)
            }
        }
        return count
    }

    func ordered(by order: [String]?) -> [ProviderSnapshot] {
        guard let ids = order ?? config.providerOrder else { return snapshots }
        return snapshots.sorted { (ids.firstIndex(of: $0.id) ?? .max) < (ids.firstIndex(of: $1.id) ?? .max) }
    }

    func move(_ id: String, to target: String, in path: WritableKeyPath<AppConfig, [String]?>) {
        var ids = ordered(by: config[keyPath: path]).map(\.id)
        guard let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: target), from != to else { return }
        ids.insert(ids.remove(at: from), at: to)
        config[keyPath: path] = ids
        saveConfig()
    }

    var statusBarState: [MenuBarCell] {
        ordered(by: config.menuBarOrder).compactMap { snapshot in
            guard config.hiddenMenuBarIDs?.contains(snapshot.id) != true else { return nil }
            return MenuBarCell(snapshot: snapshot, config: config)
        }
    }

    func togglePercentageMode() {
        config.percentageMode = (config.percentageMode == .remaining) ? .used : .remaining
        saveConfig()
    }

    func saveConfig() {
        guard config != savedConfig else { return }
        configWrite = Task.detached(priority: .userInitiated) { [configWrite, configStore, config] in
            await configWrite?.value
            try? configStore.save(config)
        }
        if config.enabledSubscriptions != savedConfig.enabledSubscriptions || config.apiAccounts != savedConfig.apiAccounts {
            BrandIconLoader.discardRemoved(from: savedConfig.apiAccounts, keeping: config.apiAccounts)
            syncSnapshotsWithConfig()
            let active = Set(snapshots.map(\.id))
            if !pacingSeries.keys.allSatisfy(active.contains) {
                pacingSeries = pacingSeries.filter { active.contains($0.key) }
            }
        }
        if config.refreshIntervalMinutes != savedConfig.refreshIntervalMinutes { scheduleAutoRefresh() }
        savedConfig = config
        onStatusBarUpdate?(statusBarState)
    }

    func refreshAll() { refresh(only: nil) }

    func refreshSingle(id: String) { refresh(only: id) }

    private func refresh(only target: String?) {
        let request = config
        let subscriptions = request.enabledSubscriptions.filter { kind in
            let id = "subscription-\(kind.rawValue)"
            return (target == nil || target == id) && refreshingIDs.insert(id).inserted
        }
        if !subscriptions.isEmpty { detectAccounts() }
        let accounts = request.apiAccounts.filter { account in
            account.isEnabled && (target == nil || target == account.id) && refreshingIDs.insert(account.id).inserted
        }
        guard !subscriptions.isEmpty || !accounts.isEmpty else { return }

        Task {
            await withTaskGroup(of: ProviderSnapshot.self) { group in
                for kind in subscriptions {
                    group.addTask {
                        if kind == .antigravity {
                            return await AntigravityProviderClient(sourceMode: request.antigravitySourceMode,
                                                                   customCLIPath: request.antigravityCLIPath).fetch()
                        }
                        return await SubscriptionCLIProviderClient(kind: kind).fetch()
                    }
                }
                for account in accounts {
                    group.addTask { [apiClient] in await apiClient.fetch(account: account) }
                }
                for await snapshot in group {
                    refreshingIDs.remove(snapshot.id)
                    guard let index = snapshots.firstIndex(where: { $0.id == snapshot.id }) else { continue }
                    // An edit can change credentials or the CLI path while a read is in flight.
                    if snapshot.kind == .antigravity && (config.antigravityCLIPath != request.antigravityCLIPath ||
                        config.antigravitySourceMode != request.antigravitySourceMode) ||
                        snapshot.kind.category == .apiBalance && !accounts.contains(where: { $0.id == snapshot.id && config.apiAccounts.contains($0) }) {
                        refreshSingle(id: snapshot.id)
                        continue
                    }
                    snapshots[index] = snapshot
                    lastRefreshAt = Date()
                    onStatusBarUpdate?(statusBarState)
                    record(snapshot)
                }
            }
        }
    }

    // Serialize JSONL read-modify-write operations without blocking UI or other providers.
    private func record(_ snapshot: ProviderSnapshot) {
        let previous = historyWrite
        let store = historyStore
        let now = Date()
        historyWrite = Task { [weak self] in
            await previous?.value
            let series = await Task.detached(priority: .utility) {
                _ = try? store.record(snapshots: [snapshot], at: now)
                guard !snapshot.windows.isEmpty else { return [PacingSeries]() }
                return store.queryPacingSeries(snapshots: [snapshot], now: now)
            }.value
            guard let self, self.snapshots.contains(where: { $0.id == snapshot.id }) else { return }
            guard series != (self.pacingSeries[snapshot.id] ?? []) else { return }
            self.pacingSeries[snapshot.id] = series.isEmpty ? nil : series
        }
    }

    private func syncSnapshotsWithConfig() {
        let existing = Dictionary(uniqueKeysWithValues: snapshots.map { ($0.id, $0) })
        var list: [ProviderSnapshot] = []
        for kind in config.enabledSubscriptions {
            let id = "subscription-\(kind.rawValue)"
            list.append(existing[id] ?? ProviderSnapshot(
                id: id,
                kind: kind,
                displayName: kind.defaultDisplayName,
                status: .idle
            ))
        }
        for account in config.apiAccounts where account.isEnabled {
            if let old = existing[account.id] {
                list.append(ProviderSnapshot(
                    id: old.id,
                    kind: account.kind,
                    displayName: account.effectiveDisplayName,
                    badgeText: old.badgeText,
                    sourceLabel: old.sourceLabel,
                    status: old.status,
                    windows: old.windows,
                    balance: old.balance,
                    updatedAt: old.updatedAt
                ))
            } else {
                list.append(ProviderSnapshot(
                    id: account.id,
                    kind: account.kind,
                    displayName: account.effectiveDisplayName,
                    status: .idle
                ))
            }
        }
        snapshots = list
    }

    private func scheduleAutoRefresh() {
        autoRefreshTask?.cancel()
        autoRefreshTask = nil
        guard let interval = config.refreshInterval else { return }
        autoRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { break }
                self?.refreshAll()
            }
        }
    }
}
