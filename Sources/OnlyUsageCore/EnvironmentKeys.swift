import CryptoKit
import Foundation

package enum EnvironmentKeys {
    private struct Source {
        let kind: ProviderKind
        let name: String?
        let base: String?

        init(_ kind: ProviderKind, _ name: String? = nil, _ base: String? = nil) {
            self.kind = kind
            self.name = name
            self.base = base
        }
    }

    private static let sources: [String: Source] = [
        "OPENAI_API_KEY": Source(.openAIAdmin), "ANTHROPIC_API_KEY": Source(.anthropicAdmin),
        "DEEPSEEK_API_KEY": Source(.deepSeek), "OPENROUTER_API_KEY": Source(.openRouter),
        "MOONSHOT_API_KEY": Source(.moonshot), "KIMI_API_KEY": Source(.moonshot),
        "SILICONFLOW_API_KEY": Source(.siliconFlow), "MINIMAX_API_KEY": Source(.miniMax),
        "GEMINI_API_KEY": Source(.customRelay, "Google Gemini", "https://generativelanguage.googleapis.com/v1beta"),
        "GOOGLE_API_KEY": Source(.customRelay, "Google Gemini", "https://generativelanguage.googleapis.com/v1beta"),
        "ZHIPU_API_KEY": Source(.customRelay, "Zhipu GLM", "https://open.bigmodel.cn/api/paas/v4"),
        "QWEN_API_KEY": Source(.customRelay, "Qwen", "https://dashscope.aliyuncs.com/compatible-mode/v1"),
        "AIHUBMIX_API_KEY": Source(.customRelay, "AIHubMix", "https://aihubmix.com/v1"),
        "ARK_API_KEY": Source(.customRelay, "Volcengine Ark", "https://ark.cn-beijing.volces.com/api/v3")
    ]

    private static func adminKind(_ value: String) -> ProviderKind? {
        if value.hasPrefix("sk-admin-"), value.count > "sk-admin-".count { return .openAIAdmin }
        if value.hasPrefix("sk-ant-admin"), value.count > "sk-ant-admin".count { return .anthropicAdmin }
        return nil
    }

    private static func source(for variable: String, value: String) -> Source? {
        if let kind = adminKind(value) {
            return Source(kind, kind == .openAIAdmin ? "OpenAI Admin" : "Anthropic Admin")
        }
        if let known = sources[variable] { return known }
        let name = variable.uppercased()
        guard name.contains("OPENAI"), !value.contains("://"),
              value.hasPrefix("sk-") || name.contains("KEY") || name.contains("TOKEN") else { return nil }
        return Source(.openAIAdmin)
    }

    // Accept only standalone literal assignments. Never source a profile or expand shell syntax.
    static func exports(_ text: String) -> [String: String] {
        let assignment = #/^[ \t]*export[ \t]+([A-Za-z_][A-Za-z0-9_]*)=(['"]?)([A-Za-z0-9_.+/=:@%-]+)\2(?:[ \t]+#.*)?[ \t]*$/#
        var result: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let match = line.wholeMatch(of: assignment),
                  source(for: String(match.1), value: String(match.3)) != nil else { continue }
            result[String(match.1)] = String(match.3)
        }
        return result
    }

    package static func scan(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                             environment: [String: String] = ProcessInfo.processInfo.environment) -> [APIAccountConfig] {
        var values: [String: String] = [:]
        for name in [".bash_profile", ".bashrc", ".zshenv", ".zprofile", ".zshrc"] {
            let url = home.appending(path: name)
            guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  info.isRegularFile == true, let size = info.fileSize, size <= 1_048_576,
                  let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            values.merge(exports(text)) { _, latest in latest }
        }
        values.merge(environment) { _, process in process }
        var accounts: [APIAccountConfig] = []
        for (variable, raw) in values {
            let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, let source = source(for: variable, value: key),
                  key.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil else { continue }
            // Only provider-specific admin credentials may be sent without manual activation.
            let enabled = adminKind(key) != nil
            var account = APIAccountConfig(kind: source.kind, name: source.name, apiKey: key, baseURL: source.base, isEnabled: enabled)
            account.membership = .init(providerID: account.id, providerName: account.name, keyName: variable,
                                       keyEnabled: true, providerEnabled: enabled)
            if source.kind == .customRelay {
                if variable == "ZHIPU_API_KEY" { account.icon = .zhipu }
                if variable == "GEMINI_API_KEY" || variable == "GOOGLE_API_KEY" { account.icon = .builtin(.geminiCLI) }
            }
            accounts.append(account)
        }
        return accounts.sorted {
            if $0.isEnabled != $1.isEnabled { return $0.isEnabled }
            return ($0.membership?.keyName ?? "") < ($1.membership?.keyName ?? "")
        }
    }
}

extension AppConfig {
    private func fingerprint(_ key: String) -> String {
        Data(SHA256.hash(data: Data(key.utf8))).base64EncodedString()
    }

    private mutating func disableImportedProjectKeys() {
        for i in apiAccounts.indices {
            let account = apiAccounts[i]
            guard account.kind == .openAIAdmin, account.isEnabled, account.apiKey.hasPrefix("sk-proj-"),
                  account.baseURL == account.kind.defaultBaseURL, account.balanceQuery == nil,
                  let member = account.membership, member.providerID == account.id,
                  member.providerName == account.kind.defaultDisplayName, member.keyName == "OPENAI_API_KEY",
                  account.name == member.providerName || account.name == "\(member.providerName) · \(member.keyName)",
                  importedKeyFingerprints?.contains(fingerprint(account.apiKey)) == true,
                  !apiAccounts.contains(where: { $0.id != account.id && $0.membership?.providerID == member.providerID })
            else { continue }
            apiAccounts[i].isEnabled = false
            apiAccounts[i].membership = .init(providerID: member.providerID, providerName: member.providerName,
                                              keyName: member.keyName, keyEnabled: member.keyEnabled, providerEnabled: false)
        }
    }

    @discardableResult
    package mutating func importEnvironment(_ candidates: [APIAccountConfig], restoreRemoved: Bool = false) -> Int {
        guard !candidates.isEmpty else { return 0 }
        var keys = Set(apiAccounts.map { $0.apiKey.trimmingCharacters(in: .whitespacesAndNewlines) })
        var seen = importedKeyFingerprints ?? []
        let previous = apiAccounts.count
        for candidate in candidates where keys.insert(candidate.apiKey).inserted {
            // Remember each import even after its account is removed or the key is replaced.
            guard seen.insert(fingerprint(candidate.apiKey)).inserted || restoreRemoved else { continue }
            apiAccounts.append(candidate)
        }
        if apiAccounts.count != previous {
            if apiAccounts[previous...].contains(where: { $0.kind == .openAIAdmin && $0.isEnabled }) {
                disableImportedProjectKeys()
            }
            importedKeyFingerprints = seen
        }
        return apiAccounts.count - previous
    }
}
