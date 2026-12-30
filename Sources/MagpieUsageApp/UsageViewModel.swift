import Foundation
import MagpieUsageCore
import Observation

enum PanelFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case subscriptions = "Subscriptions"
    case balances = "Balances"

    var id: String { rawValue }
}

struct MenuBarCell {
    let kind: ProviderKind
    let name: String
    let rows: [String]

    init(snapshot: ProviderSnapshot, config: AppConfig) {
        kind = snapshot.kind
        name = snapshot.displayName
        guard config.showMenuBarPercentage else { rows = []; return }
        let windows = snapshot.windows.filter { !$0.disabled && $0.remainingFraction != nil }
            .sorted { ($0.windowDurationSeconds ?? .infinity) < ($1.windowDurationSeconds ?? .infinity) }
        if !windows.isEmpty {
            rows = windows.map { window in
                UsageFormatters.formatPercentage(config.percentageMode == .remaining ? window.remainingFraction : window.usedFraction)
            }
        } else if let balance = snapshot.balance {
            rows = [UsageFormatters.formatCurrency(amount: balance.primaryAmount, currency: balance.currency)]
        } else {
            rows = []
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
    var selectedFilter: PanelFilter = .all
    var collapsedIDs: Set<String> = []
    var copiedHint: String?

    let configStore: ConfigStore
    let historyStore: UsageHistoryStore
    private let apiClient = APIBalanceClient()
    private var autoRefreshTask: Task<Void, Never>?
    var onStatusBarUpdate: (@MainActor ([MenuBarCell]) -> Void)?
    var onAppearanceChange: (@MainActor (AppAppearance) -> Void)?

    init(
        configStore: ConfigStore = ConfigStore(),
        historyStore: UsageHistoryStore = UsageHistoryStore()
    ) {
        self.configStore = configStore
        self.historyStore = historyStore
        self.config = configStore.load()
        seedPlaceholders()
        rebuildPacingSeries()
        scheduleAutoRefresh()
    }

    var filteredSnapshots: [ProviderSnapshot] {
        switch selectedFilter {
        case .all:
            return snapshots
        case .subscriptions:
            return snapshots.filter { $0.kind.category == .subscription }
        case .balances:
            return snapshots.filter { $0.kind.category == .apiBalance }
        }
    }

    var readyCount: Int {
        filteredSnapshots.count { $0.status == .ready }
    }

    var lowestVisibleRemaining: Double? {
        filteredSnapshots.lazy.compactMap(\.lowestRemainingFraction).min()
    }

    var totalBalancesByCurrency: [(currency: String, amount: Double)] {
        var totals: [String: Double] = [:]
        for snap in filteredSnapshots where snap.status == .ready {
            if let bal = snap.balance, !bal.isSpendOnly {
                totals[bal.currency, default: 0] += bal.primaryAmount
            }
        }
        return totals
            .map { (currency: $0.key, amount: $0.value) }
            .sorted { $0.currency < $1.currency }
    }

    var statusBarState: [MenuBarCell] {
        snapshots.compactMap { snapshot in
            guard config.hiddenMenuBarIDs?.contains(snapshot.id) != true else { return nil }
            return MenuBarCell(snapshot: snapshot, config: config)
        }
    }

    func togglePercentageMode() {
        config.percentageMode = (config.percentageMode == .remaining) ? .used : .remaining
        saveConfig()
    }

    func saveConfig() {
        syncSnapshotsWithConfig()
        try? configStore.save(config)
        scheduleAutoRefresh()
        rebuildPacingSeries()
        onStatusBarUpdate?(statusBarState)
    }

    func toggleCollapse(_ id: String) {
        if collapsedIDs.contains(id) {
            collapsedIDs.remove(id)
        } else {
            collapsedIDs.insert(id)
        }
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

    private func seedPlaceholders() {
        var list: [ProviderSnapshot] = []
        for kind in config.enabledSubscriptions {
            list.append(ProviderSnapshot(
                id: "subscription-\(kind.rawValue)",
                kind: kind,
                displayName: kind.defaultDisplayName,
                status: .idle
            ))
        }
        for account in config.apiAccounts where account.isEnabled {
            list.append(ProviderSnapshot(
                id: account.id,
                kind: account.kind,
                displayName: account.effectiveDisplayName,
                status: .idle
            ))
        }
        snapshots = list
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
