import Foundation

/// Display metadata only. Never persist it with quota history or configuration.
package struct SubscriptionAccount: Equatable, Sendable {
    package var email: String?
    package var plan: String?
    package var organization: String?
    package var profile: String?
    package var cliPath: String?
    package var version: String?
    package var signedIn = false

    package init() {}

    package var identity: String? { email ?? (signedIn ? profile : nil) ?? organization }
    package var hasAccount: Bool { signedIn || identity != nil || plan != nil }

    package func label(masked: Bool) -> String {
        guard let identity else { return hasAccount ? "Signed in" : "Not signed in" }
        guard masked else { return identity }
        guard let email, let at = email.firstIndex(of: "@") else { return "••••" }
        let name = email[..<at]
        return String(name.prefix(min(2, max(0, name.count - 1)))) + "***" + email[at...]
    }

    package func summary(masked: Bool) -> String {
        plan ?? (identity == nil ? "Local" : label(masked: masked))
    }

    package func supplementing(with fallback: Self) -> Self {
        var result = self
        result.cliPath = cliPath ?? fallback.cliPath
        result.version = version ?? fallback.version
        if let email, let other = fallback.email, email.caseInsensitiveCompare(other) != .orderedSame { return result }
        result.email = email ?? fallback.email
        result.organization = organization ?? fallback.organization
        result.plan = plan ?? fallback.plan
        if result.email == nil, signedIn {
            result.profile = profile ?? fallback.profile
            result.email = Self.address(result.profile)
        }
        return result
    }

    private static func text(_ value: Any?) -> String? {
        guard let s = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !s.isEmpty, s.count <= 254, !s.contains(where: \.isNewline) else { return nil }
        return s
    }

    private static func address(_ value: Any?) -> String? {
        guard let s = text(value), !s.contains(where: \.isWhitespace),
              s.split(separator: "@", omittingEmptySubsequences: false).count == 2,
              !s.hasPrefix("@"), !s.hasSuffix("@") else { return nil }
        return s
    }

    private typealias Object = [String: Any]
    private static func json(_ data: Data) -> Object? { try? JSONSerialization.jsonObject(with: data) as? Object }

    static func metadata(_ object: [String: Any]) -> Self {
        var account = Self()
        let plan = object["plan"] as? Object
        let tier = object["tier"] as? Object
        for key in ["email", "emailAddress", "email_address", "accountEmail", "account_email", "userEmail", "user_email", "account", "active"] {
            if let email = address(object[key]) { account.email = email; break }
        }
        for key in ["planName", "plan_name", "plan", "tierName", "tier_name", "tier", "subscriptionTier", "subscription_tier", "loginMethod", "login_method"] {
            if let s = text(object[key]), !s.contains("@"), s.count <= 64 { account.plan = s; break }
        }
        if account.plan == nil, let name = text(plan?["name"] ?? tier?["name"]), !name.contains("@"), name.count <= 64 {
            account.plan = name
        }
        account.organization = text(object["organizationName"] ?? object["accountOrganization"])
        if let raw = text(object["agyVersion"] ?? object["agy_version"]),
           let version = AntigravityVersion.parseSemVer(raw) {
            account.version = "agy \(version.major).\(version.minor).\(version.patch)"
        }
        return account
    }

    static func reported(_ data: Data) -> Self {
        guard let value = try? JSONSerialization.jsonObject(with: data),
              let root = value as? Object ?? (value as? [Object])?.first else { return Self() }
        let command = root["command"] as? Object
        var result = Self()
        let sources: [Any?] = [command?["data"], root["response"], root["summary"], root["data"], root["usage"], root]
        for case let node as Object in sources {
            result = result.supplementing(with: metadata(node))
            for key in ["identity", "account", "user", "profile", "userInfo", "user_info"] {
                if let nested = node[key] as? Object { result = result.supplementing(with: metadata(nested)) }
            }
        }
        return result
    }

    static func codex(_ data: Data) -> Self {
        guard let tokens = json(data)?["tokens"] as? Object, let jwt = tokens["id_token"] as? String else { return Self() }
        let parts = jwt.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, !parts[1].isEmpty else { return Self() }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.utf8.count % 4) % 4)
        guard let decoded = Data(base64Encoded: payload), let claims = json(decoded) else { return Self() }
        var result = Self()
        result.email = address(claims["email"])
        let auth = claims["https://api.openai.com/auth"] as? Object
        if let plan = text(auth?["chatgpt_plan_type"] ?? claims["https://api.openai.com/auth.chatgpt_plan_type"]),
           plan.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) {
            result.plan = "ChatGPT " + plan.replacingOccurrences(of: "_", with: " ").capitalized
        }
        return result
    }

    static func state(_ data: Data) -> Self {
        var fields: Object = [:]
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            guard let match = line.wholeMatch(of: /\s*(email|email_address|account_email|user_email|plan|tier|plan_name|tier_name):\s*"([^"\n]+)"\s*/) else { continue }
            fields[String(match.1)] = String(match.2)
        }
        return metadata(fields)
    }

    package static func local(_ kind: ProviderKind, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                              cliPath: String? = nil) -> Self {
        func read(_ path: String) -> Data? {
            let url = home.appending(path: path)
            guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size <= 8_388_608 else { return nil }
            return try? Data(contentsOf: url, options: .mappedIfSafe)
        }
        var result = Self()
        switch kind {
        case .codex:
            if let data = read(".codex/auth.json") { return codex(data) }
        case .claudeCode:
            if let data = read(".claude.json"), let account = json(data)?["oauthAccount"] as? Object {
                result.email = address(account["emailAddress"])
                result.organization = text(account["organizationName"])
            }
        case .geminiCLI:
            if let data = read(".gemini/google_accounts.json") { result.email = address(json(data)?["active"]) }
        case .antigravity:
            if let data = read(".gemini/antigravity-cli/cache/onboarding.json") { result = reported(data) }
            for path in [".gemini/antigravity-cli/jetski_state.pbtxt", ".gemini/antigravity/antigravity_state.pbtxt"] where result.email == nil || result.plan == nil {
                if let data = read(path) { result = result.supplementing(with: state(data)) }
            }
            result.cliPath = SafeProcessRunner.executable("agy", override: cliPath, envKey: "ANTIGRAVITY_CLI_PATH")
            if result.email == nil, let users = try? FileManager.default.contentsOfDirectory(at: home.appending(path: ".gemini/users"), includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles),
               users.count == 1, let user = users.first, (try? user.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
               user.lastPathComponent.wholeMatch(of: /user[0-9]+/) != nil || address(user.lastPathComponent) != nil {
                // A directory can outlive sign-out. Only expose it alongside a successful usage report.
                result.profile = user.lastPathComponent
            }
        default: break
        }
        return result
    }
}
