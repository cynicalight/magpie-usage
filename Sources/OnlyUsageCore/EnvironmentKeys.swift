import CryptoKit
import Foundation

package enum EnvironmentKeys {
    private struct Source {
        let variable: String
        let kind: ProviderKind
        let name: String?
        let base: String?

        init(_ prefix: String, _ kind: ProviderKind, _ name: String? = nil, _ base: String? = nil) {
            variable = prefix + "_API_KEY"
            self.kind = kind
            self.name = name
            self.base = base
        }
    }

    private static let sources: [Source] = [
        Source("OPENAI", .openAIAdmin), Source("ANTHROPIC", .anthropicAdmin),
        Source("DEEPSEEK", .deepSeek), Source("OPENROUTER", .openRouter),
        Source("MOONSHOT", .moonshot), Source("KIMI", .moonshot),
        Source("SILICONFLOW", .siliconFlow), Source("MINIMAX", .miniMax),
        Source("GEMINI", .customRelay, "Google Gemini", "https://generativelanguage.googleapis.com/v1beta"),
        Source("GOOGLE", .customRelay, "Google Gemini", "https://generativelanguage.googleapis.com/v1beta"),
        Source("ZHIPU", .customRelay, "Zhipu GLM", "https://open.bigmodel.cn/api/paas/v4"),
        Source("QWEN", .customRelay, "Qwen", "https://dashscope.aliyuncs.com/compatible-mode/v1"),
        Source("AIHUBMIX", .customRelay, "AIHubMix", "https://aihubmix.com/v1"),
        Source("ARK", .customRelay, "Volcengine Ark", "https://ark.cn-beijing.volces.com/api/v3")
    ]

    // Accept only standalone literal assignments. Never source a profile or expand shell syntax.
    static func exports(_ text: String) -> [String: String] {
        let assignment = #/^[ \t]*export[ \t]+([A-Z_]+)=(['"]?)([A-Za-z0-9_.+/=:@%-]+)\2(?:[ \t]+#.*)?[ \t]*$/#
        var result: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let match = line.wholeMatch(of: assignment), sources.contains(where: { $0.variable == match.1 }) else { continue }
            result[String(match.1)] = String(match.3)
        }
        return result
    }

    package static func scan(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                             environment: [String: String] = ProcessInfo.processInfo.environment) -> [APIAccountConfig] {
        var values: [String: String] = [:]
        for name in [".bash_profile", ".bashrc", ".zprofile", ".zshrc"] {
            let url = home.appending(path: name)
            guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  info.isRegularFile == true, let size = info.fileSize, size <= 1_048_576,
                  let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            values.merge(exports(text)) { _, latest in latest }
        }
        return sources.compactMap { source in
            guard let key = (environment[source.variable] ?? values[source.variable])?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !key.isEmpty, key.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil else { return nil }
            // A standard variable may actually belong to a proxy. Require activation before any request.
            var account = APIAccountConfig(kind: source.kind, name: source.name, apiKey: key, baseURL: source.base, isEnabled: false)
            account.membership = .init(providerID: account.id, providerName: account.name, keyName: source.variable,
                                       keyEnabled: true, providerEnabled: false)
            if source.variable == "ZHIPU_API_KEY" { account.icon = .zhipu }
            if source.variable == "GEMINI_API_KEY" || source.variable == "GOOGLE_API_KEY" { account.icon = .builtin(.geminiCLI) }
            return account
        }
    }
}

extension AppConfig {
    @discardableResult
    package mutating func importEnvironment(_ candidates: [APIAccountConfig], restoreRemoved: Bool = false) -> Int {
        guard !candidates.isEmpty else { return 0 }
        var keys = Set(apiAccounts.map { $0.apiKey.trimmingCharacters(in: .whitespacesAndNewlines) })
        var seen = importedKeyFingerprints ?? []
        let previous = apiAccounts.count
        for candidate in candidates where keys.insert(candidate.apiKey).inserted {
            // Remember each import even after its account is removed or the key is replaced.
            let fingerprint = Data(SHA256.hash(data: Data(candidate.apiKey.utf8))).base64EncodedString()
            guard seen.insert(fingerprint).inserted || restoreRemoved else { continue }
            apiAccounts.append(candidate)
        }
        if apiAccounts.count != previous { importedKeyFingerprints = seen }
        return apiAccounts.count - previous
    }
}
