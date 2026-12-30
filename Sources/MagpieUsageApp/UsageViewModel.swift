import AppKit
import MagpieUsageCore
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

struct MenuBarCell {
    let kind: ProviderKind
    let name: String
    let rows: [String]
    let plain: Bool

    init(snapshot: ProviderSnapshot, config: AppConfig) {
        kind = snapshot.kind == .claudeCode && config.menuBarAnthropicLogo == true ? .anthropicAdmin : snapshot.kind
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
    var pacingSeries: [PacingSeries] = []
    var isRefreshing: Bool = false
    var refreshingIDs: Set<String> = []
    var lastRefreshAt: Date?
    var menuBarImage: NSImage?

    let configStore: ConfigStore
    let historyStore: UsageHistoryStore
    private let apiClient = APIBalanceClient()
    private var savedConfig: AppConfig
    private var autoRefreshTask: Task<Void, Never>?
    var onStatusBarUpdate: (@MainActor ([MenuBarCell]) -> Void)?
    var onAppearanceChange: (@MainActor (AppAppearance) -> Void)?

    init(
        configStore: ConfigStore = ConfigStore(),
        historyStore: UsageHistoryStore = UsageHistoryStore()
    ) {
        self.configStore = configStore
        self.historyStore = historyStore
        let initial = configStore.load()
        self.config = initial
        self.savedConfig = initial
        syncSnapshotsWithConfig()
        rebuildPacingSeries()
        scheduleAutoRefresh()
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
        try? configStore.save(config)
        if config.enabledSubscriptions != savedConfig.enabledSubscriptions || config.apiAccounts != savedConfig.apiAccounts {
            syncSnapshotsWithConfig()
            rebuildPacingSeries()
        }
        if config.refreshIntervalMinutes != savedConfig.refreshIntervalMinutes { scheduleAutoRefresh() }
        savedConfig = config
        onStatusBarUpdate?(statusBarState)
    }

    func rebuildPacingSeries() {
        pacingSeries = historyStore.queryPacingSeries(snapshots: snapshots)
    }

    func refreshAll() {
        guard !isRefreshing else { return }
        isRefreshing = true
        let currentConfig = config
        let subKinds = currentConfig.enabledSubscriptions
        let apiAccounts = currentConfig.apiAccounts.filter(\.isEnabled)

        Task {
            var results: [String: ProviderSnapshot] = [:]

            await withTaskGroup(of: ProviderSnapshot.self) { group in
                for kind in subKinds {
                    group.addTask {
                        if kind == .antigravity {
                            let client = AntigravityProviderClient(
                                sourceMode: currentConfig.antigravitySourceMode,
                                customCLIPath: currentConfig.antigravityCLIPath.isEmpty ? nil : currentConfig.antigravityCLIPath
                            )
                            return await client.fetch()
                        } else {
                            let client = SubscriptionCLIProviderClient(kind: kind)
                            return await client.fetch()
                        }
                    }
                }

                for account in apiAccounts {
                    let client = self.apiClient
                    group.addTask {
                        await client.fetch(account: account)
                    }
                }

                for await snapshot in group {
                    results[snapshot.id] = snapshot
                }
            }

            var ordered: [ProviderSnapshot] = []
            for kind in subKinds {
                let id = "subscription-\(kind.rawValue)"
                if let snap = results[id] {
                    ordered.append(snap)
                }
            }
            for account in apiAccounts {
                if let snap = results[account.id] {
                    ordered.append(snap)
                }
            }

            self.snapshots = ordered
            if self.config != currentConfig { self.syncSnapshotsWithConfig() }
            self.lastRefreshAt = Date()
            _ = try? self.historyStore.record(snapshots: ordered)
            self.rebuildPacingSeries()
            self.isRefreshing = false
            self.onStatusBarUpdate?(self.statusBarState)
        }
    }

    func refreshSingle(id: String) {
        guard !refreshingIDs.contains(id) else { return }
        refreshingIDs.insert(id)
        let currentConfig = config

        Task {
            let updated: ProviderSnapshot?
            if id == "subscription-antigravity" {
                let client = AntigravityProviderClient(
                    sourceMode: currentConfig.antigravitySourceMode,
                    customCLIPath: currentConfig.antigravityCLIPath.isEmpty ? nil : currentConfig.antigravityCLIPath
                )
                updated = await client.fetch()
            } else if id.hasPrefix("subscription-"),
                      let raw = id.split(separator: "-").last.map(String.init),
                      let kind = ProviderKind(rawValue: raw)
            {
                updated = await SubscriptionCLIProviderClient(kind: kind).fetch()
            } else if let account = currentConfig.apiAccounts.first(where: { $0.id == id }) {
                updated = await apiClient.fetch(account: account)
            } else {
                updated = nil
            }

            if let updated, let idx = self.snapshots.firstIndex(where: { $0.id == id }) {
                self.snapshots[idx] = updated
                _ = try? self.historyStore.record(snapshots: [updated])
                self.rebuildPacingSeries()
            }
            self.refreshingIDs.remove(id)
            self.lastRefreshAt = Date()
            self.onStatusBarUpdate?(self.statusBarState)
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
        let minutes = config.refreshIntervalMinutes
        guard minutes > 0 else { return }
        autoRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(minutes * 60))
                guard !Task.isCancelled else { break }
                self?.refreshAll()
            }
        }
    }
}
