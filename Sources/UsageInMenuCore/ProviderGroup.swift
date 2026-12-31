import Foundation

/// Keep panel order without copying credentials into the navigation model.
package struct PanelProvider: Identifiable {
    package enum ID: Hashable {
        case saved(String)
        case legacy(ProviderKind, String, String)
        case subscription(ProviderKind)
    }

    package let id: ID
    package let name: String
    package private(set) var items: [ProviderSnapshot]

    package static func grouped(_ snapshots: [ProviderSnapshot], accounts: [APIAccountConfig]) -> [Self] {
        var byID: [String: Int] = [:]
        for index in accounts.indices { byID[accounts[index].id] = index }
        var result: [Self] = []
        var indices: [ID: Int] = [:]
        for item in snapshots {
            let account = byID[item.id].map { accounts[$0] }
            let name = account?.membership?.providerName ?? item.providerName
            let id: ID
            if let membership = account?.membership {
                id = .saved(membership.providerID)
            } else if item.kind.category == .apiBalance {
                id = .legacy(item.kind, account?.effectiveBaseURL ?? "", name)
            } else {
                id = .subscription(item.kind)
            }
            if let index = indices[id] {
                result[index].items.append(item)
            } else {
                indices[id] = result.count
                result.append(Self(id: id, name: name, items: [item]))
            }
        }
        return result
    }
}

/// Editing groups keys; storage, refresh, history and menu selections remain per account.
package struct ProviderGroup: Identifiable, Equatable, Sendable {
    package struct Membership: Codable, Equatable, Sendable {
        let providerID: String
        let providerName: String
        let keyName: String
        let keyEnabled: Bool
        let providerEnabled: Bool

        package init(providerID: String, providerName: String, keyName: String, keyEnabled: Bool, providerEnabled: Bool) {
            self.providerID = providerID
            self.providerName = providerName
            self.keyName = keyName
            self.keyEnabled = keyEnabled
            self.providerEnabled = providerEnabled
        }
    }

    package struct Key: Identifiable, Equatable, Sendable {
        package let id: String
        package var name: String
        package var value: String
        package var enabled: Bool

        package init(id: String = UUID().uuidString, name: String = "", value: String = "", enabled: Bool = true) {
            self.id = id
            self.name = name
            self.value = value
            self.enabled = enabled
        }

        package var shortCode: String {
            guard value.count > 8 else { return value.isEmpty ? "Not set" : "••••" }
            return "\(value.prefix(4))…\(value.suffix(4))"
        }
    }

    package var settings: APIAccountConfig
    package var keys: [Key]
    package var id: String { settings.id }
    package var kind: ProviderKind { settings.kind }
    package var effectiveDisplayName: String { settings.effectiveDisplayName }
    package var effectiveBaseURL: String { settings.effectiveBaseURL }
    package var isEnabled: Bool {
        get { settings.isEnabled }
        set { settings.isEnabled = newValue }
    }

    package init(_ account: APIAccountConfig) {
        settings = account
        if account.isBalanceCredential { settings.balanceOnly = true }
        keys = [Key(id: account.id, value: account.apiKey)]
    }

    /// Old imports used “provider · key”. Only infer groups for matching, uncustomized
    /// endpoints. In particular a separate “· Balance” token is never an API key.
    package static func grouped(_ accounts: [APIAccountConfig]) -> [Self] {
        enum Identity: Hashable {
            case saved(String), single(String), legacy(ProviderKind, String, String)
        }
        let legacyNames = Set(accounts.compactMap { account -> String? in
            guard account.membership == nil, let split = account.name.range(of: " · ") else { return nil }
            return String(account.name[..<split.lowerBound])
        })
        var result: [Self] = []
        var indices: [Identity: Int] = [:]
        for account in accounts {
            var title = account.name
            var keyName = ""
            let identity: Identity
            if let membership = account.membership {
                identity = .saved(membership.providerID)
                title = membership.providerName
                keyName = membership.keyName
            } else if account.balanceQuery == nil, account.relayFormat == nil, account.relayPath == nil,
                      account.userID.isEmpty, !title.hasSuffix(" · Balance"), !title.isEmpty,
                      !account.effectiveBaseURL.isEmpty, title.contains(" · ") || legacyNames.contains(title) {
                if let split = title.range(of: " · ") {
                    keyName = String(title[split.upperBound...])
                    title = String(title[..<split.lowerBound])
                }
                identity = .legacy(account.kind, account.effectiveBaseURL, title)
            } else {
                identity = .single(account.id)
            }
            let key = Key(id: account.id, name: keyName, value: account.apiKey,
                          enabled: account.membership?.keyEnabled ?? account.isEnabled)
            if let index = indices[identity] {
                result[index].keys.append(key)
                if account.isEnabled { result[index].isEnabled = true }
            } else {
                var group = Self(account)
                group.settings.name = title
                group.isEnabled = account.membership?.providerEnabled ?? account.isEnabled
                group.keys = [key]
                indices[identity] = result.count
                result.append(group)
            }
        }
        for index in result.indices where result[index].settings.membership == nil && !result[index].isEnabled {
            // With no provider flag in old backups, restoring the provider restores its keys.
            for key in result[index].keys.indices { result[index].keys[key].enabled = true }
        }
        return result
    }

    package var accounts: [APIAccountConfig] {
        keys.map { key in
            var account = settings
            account.id = key.id
            account.apiKey = key.value.trimmingCharacters(in: .whitespacesAndNewlines)
            account.isEnabled = isEnabled && key.enabled
            let label = key.name.trimmingCharacters(in: .whitespacesAndNewlines)
            account.name = label.isEmpty ? effectiveDisplayName : "\(effectiveDisplayName) · \(label)"
            account.membership = Membership(providerID: id, providerName: effectiveDisplayName,
                                            keyName: label, keyEnabled: key.enabled, providerEnabled: isEnabled)
            return account
        }
    }
}
