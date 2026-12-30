import CryptoKit
import Foundation
import MagpieUsageCore

struct BackupProvider: Decodable {
    struct Extra: Decodable {
        let name, key, `protocol`: String?
        let off: Bool?
    }
    struct BalanceAuth: Decodable { let token, user: String? }
    let id, name, displayName, preset, authType, type, kind: String?
    let key, keyName, keyProtocol, baseAPI: String?
    let chat, responses, anthropic, gemini, decide, baseURL: String?
    let keys: [Extra]?
    let off: Bool?
    let balanceURL, balanceToken: String?
    let keyBalanceAuth: [String: BalanceAuth]?
    let headers: [String: String]?

    private static let official: [String: ProviderKind] = [
        "openrouter.ai": .openRouter, "api.deepseek.com": .deepSeek,
        "api.siliconflow.cn": .siliconFlow, "api.siliconflow.com": .siliconFlow,
        "api.moonshot.cn": .moonshot, "api.moonshot.ai": .moonshot,
        "api.minimax.io": .miniMax, "api.minimaxi.com": .miniMax, "www.minimaxi.com": .miniMax,
        "api.openai.com": .openAIAdmin, "api.anthropic.com": .anthropicAdmin
    ]
    private static let presets: [String: ProviderKind] = [
        "openrouter": .openRouter, "deepseek": .deepSeek, "siliconflow": .siliconFlow,
        "moonshot": .moonshot, "kimi": .moonshot, "minimax": .miniMax,
        "openai": .openAIAdmin, "anthropic": .anthropicAdmin
    ]

    private func endpoint(for hint: String?) -> String? {
        let endpoints = ["chat": chat, "responses": responses, "anthropic": anthropic, "gemini": gemini, "decide": decide]
        let preferred = [hint, baseAPI].compactMap { $0 }.compactMap { endpoints[$0] ?? nil }
        let urls = preferred + [baseURL, chat, responses, anthropic, gemini, decide].compactMap { $0 }
        if let url = urls.map(trim).first(where: { !$0.isEmpty }) { return url }
        return Self.presets[trim(preset ?? id).lowercased()]?.defaultBaseURL
    }

    private func trim(_ value: String?) -> String { value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }

    private func allowed(_ value: String) -> Bool {
        !value.isEmpty && !value.contains(where: { $0.isWhitespace || $0.isNewline }) &&
            !["ya29.", "1//", "gocspx-", "sk-ant-oat", "eyj", "oauth:", "{"].contains(where: value.lowercased().hasPrefix)
    }

    func accounts() -> [APIAccountConfig] {
        let identifiers = [id, preset, name, displayName, type, authType, kind].map { trim($0).lowercased() }
        guard !identifiers.contains(where: {
            $0.contains("antigravity") || $0.contains("oauth") || $0 == "subscription" ||
            $0.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains("agy")
        }) else { return [] }
        let title = [displayName, name, id, preset].map(trim).first { !$0.isEmpty } ?? "Relay"
        let primary = Extra(name: keyName, key: key, protocol: keyProtocol, off: false)
        var result: [APIAccountConfig] = []
        var labels = Set<String>()
        var groupIDs: [String: String] = [:]
        for (index, entry) in ([primary] + (keys ?? [])).enumerated() {
            let value = trim(entry.key)
            guard allowed(value), let base = endpoint(for: entry.protocol),
                  let url = URL(string: base), let host = url.host?.lowercased(),
                  !host.contains("antigravity"), !host.contains("cloudcode-pa"),
                  !url.path.lowercased().contains("oauth"), host != "accounts.google.com", host != "oauth2.googleapis.com" else { continue }
            let label = trim(entry.name)
            var accountName = label.isEmpty ? title : "\(title) · \(label)"
            if !labels.insert(accountName.lowercased()).inserted { accountName += " #\(index + 1)" }
            let kind = Self.official[host] ?? .customRelay
            var address = base
            // Official balance clients append their own API version. Relay paths are user-defined.
            if kind != .customRelay, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                parts.path = ""
                address = parts.string ?? base
            }
            var account = APIAccountConfig(kind: kind, name: accountName, apiKey: value, baseURL: address,
                                           isEnabled: off != true && entry.off != true)
            guard account.validBaseURL else { continue }
            let endpoint = account.effectiveBaseURL
            let groupID = groupIDs[endpoint] ?? account.id
            groupIDs[endpoint] = groupID
            account.membership = ProviderGroup.Membership(providerID: groupID, providerName: title, keyName: label,
                                                         keyEnabled: entry.off != true, providerEnabled: off != true)
            result.append(account)
            if let keyBalanceAuth {
                let fingerprint = SHA256.hash(data: Data(value.utf8)).prefix(5).map { String(format: "%02x", $0) }.joined()
                if let auth = keyBalanceAuth[fingerprint], let balance = balanceAccount(auth, name: accountName, enabled: account.isEnabled) {
                    result.append(balance)
                }
            }
        }
        let user = headers?.first { $0.key.lowercased() == "new-api-user" }?.value
        if let balance = balanceAccount(BalanceAuth(token: balanceToken, user: user), name: title, enabled: off != true) {
            result.append(balance)
        }
        return result
    }

    // Never send a balance token to an inferred API host or use it as an inference key.
    private func balanceAccount(_ auth: BalanceAuth, name: String, enabled: Bool) -> APIAccountConfig? {
        let token = trim(auth.token)
        guard allowed(token), let balanceURL, var parts = URLComponents(string: balanceURL),
              let host = parts.host?.lowercased(), !host.contains("google"), !host.contains("antigravity"),
              !parts.path.lowercased().contains("oauth"), !parts.path.isEmpty else { return nil }
        let path = parts.path
        parts.path = ""
        guard let base = parts.string else { return nil }
        var account = APIAccountConfig(kind: .customRelay, name: "\(name) · Balance", apiKey: token,
                                       baseURL: base, userID: trim(auth.user), isEnabled: enabled && path.hasSuffix("/api/user/self"))
        account.relayFormat = .user
        account.relayPath = path
        return account.relayEndpoint(.user) == nil ? nil : account
    }
}
