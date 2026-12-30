import Combine
import Foundation
import MagpieUsageCore
import Observation

enum PanelFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case subscriptions = "Subscriptions"
    case balances = "Balances"

    var id: String { rawValue }
}

@MainActor
@Observable
final class UsageViewModel {
    var config: AppConfig
    var snapshots: [ProviderSnapshot] = []
    var isRefreshing: Bool = false
    var refreshingIDs: Set<String> = []
    var lastRefreshAt: Date?
    var selectedFilter: PanelFilter = .all
    var collapsedIDs: Set<String> = []
    var copiedHint: String?

    let configStore: ConfigStore
    private let apiClient = APIBalanceClient()
    private var autoRefreshTask: Task<Void, Never>?
    var onStatusBarUpdate: (@MainActor (String?) -> Void)?

    init(configStore: ConfigStore = ConfigStore()) {
        self.configStore = configStore
        self.config = configStore.load()
        seedPlaceholders()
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

    var menuBarLabel: String? {
        guard config.showMenuBarPercentage else { return nil }
        // Prefer Antigravity's lowest remaining fraction, otherwise first ready subscription.
        if let agy = snapshots.first(where: { $0.kind == .antigravity }),
           let frac = agy.lowestRemainingFraction
        {
            let shown = config.percentageMode == .remaining ? frac : (1.0 - frac)
            return UsageFormatters.formatPercentage(shown)
        }
        if let anySub = snapshots.first(where: { $0.kind.category == .subscription && $0.lowestRemainingFraction != nil }),
           let frac = anySub.lowestRemainingFraction
        {
            let shown = config.percentageMode == .remaining ? frac : (1.0 - frac)
            return UsageFormatters.formatPercentage(shown)
        }
        return nil
    }

    func saveConfig() {
        try? configStore.save(config)
        scheduleAutoRefresh()
        syncSnapshotsWithConfig()
        onStatusBarUpdate?(menuBarLabel)
    }

    func toggleCollapse(_ id: String) {
        if collapsedIDs.contains(id) {
            collapsedIDs.remove(id)
        } else {
            collapsedIDs.insert(id)
        }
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

            // Preserve stable display order: subscriptions first, then API accounts.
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
            self.lastRefreshAt = Date()
            self.isRefreshing = false
            self.onStatusBarUpdate?(self.menuBarLabel)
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
            }
            self.refreshingIDs.remove(id)
            self.lastRefreshAt = Date()
            self.onStatusBarUpdate?(self.menuBarLabel)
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
