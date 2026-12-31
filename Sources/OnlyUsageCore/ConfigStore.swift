import Foundation

public enum PercentageDisplayMode: String, Codable, Sendable, CaseIterable {
    case remaining
    case used

    public var label: String {
        switch self {
        case .remaining: return "Remaining %"
        case .used: return "Used %"
        }
    }
}

public enum AppAppearance: String, Codable, Sendable, CaseIterable {
    case system
    case light
    case dark

    public var label: String {
        switch self {
        case .system: return "Follow System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

public enum RelayFormat: String, Codable, CaseIterable, Sendable {
    case automatic = "Auto"
    case token = "OneAPI"
    case user = "NewAPI"
    case billing = "OpenAI"

    public var defaultPath: String {
        switch self {
        case .automatic: ""
        case .token: "/api/usage/token"
        case .user: "/api/user/self"
        case .billing: "/v1/dashboard/billing"
        }
    }
}

public struct APIAccountConfig: Identifiable, Codable, Sendable, Equatable {
    public var id: String
    public var kind: ProviderKind
    public var name: String
    public var apiKey: String
    public var baseURL: String
    /// Optional user ID header for NewAPI / OneAPI (`/api/user/self` requires `New-Api-User` / `Rix-Api-User`).
    public var userID: String
    public var relayFormat: RelayFormat?
    public var relayPath: String?
    public var balanceQuery: BalanceQuery?
    package var insecureSkipVerify: Bool?
    package var modelIDs: [String]?
    package var icon: ProviderIcon?
    package var balanceOnly: Bool?
    package var noBalanceProbe: Bool?

    // Older imports marked dedicated balance tokens only in their name and relay format.
    package var isBalanceCredential: Bool {
        balanceOnly ?? (membership == nil && relayFormat == .user && name.hasSuffix(" · Balance"))
    }
    package var membership: ProviderGroup.Membership?
    public var isEnabled: Bool

    public init(
        id: String = UUID().uuidString,
        kind: ProviderKind,
        name: String? = nil,
        apiKey: String = "",
        baseURL: String? = nil,
        userID: String = "",
        isEnabled: Bool = true
    ) {
        self.id = id
        self.kind = kind
        self.name = name ?? kind.defaultDisplayName
        self.apiKey = apiKey
        self.baseURL = baseURL ?? kind.defaultBaseURL ?? ""
        self.userID = userID
        self.isEnabled = isEnabled
    }

    public var effectiveDisplayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? kind.defaultDisplayName : trimmed
    }

    public var effectiveBaseURL: String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = trimmed.isEmpty ? (kind.defaultBaseURL ?? "") : trimmed
        return raw.hasSuffix("/") ? String(raw.dropLast()) : raw
    }

    public var validBaseURL: Bool {
        guard let url = URL(string: effectiveBaseURL), let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return false }
        return scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host))
    }

    /// Preserve deployment prefixes, ports and the original URL shown in the editor.
    package var apiRoot: String {
        var base = effectiveBaseURL
        guard let path = URLComponents(string: base)?.percentEncodedPath else { return base }
        for version in ["/v1beta", "/v1"] {
            for endpoint in ["/chat/completions", "/responses", "/messages", "/models", ""] {
                let suffix = version + endpoint
                if path.hasSuffix(suffix) {
                    base.removeLast(suffix.count)
                    return base
                }
            }
        }
        return base
    }
    /// Paths are relative to the configured relay, never a second credential destination.
    public func relayEndpoint(_ format: RelayFormat) -> String? {
        guard validBaseURL, format != .automatic else { return nil }
        let custom = relayFormat == format ? relayPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" : ""
        let path = custom.isEmpty ? format.defaultPath : custom
        guard path.hasPrefix("/"), !path.hasPrefix("//"), !path.contains("\\"),
              !path.contains("?"), !path.contains("#"), !path.split(separator: "/").contains("..") else { return nil }
        let base = custom.isEmpty || path.hasPrefix("/v1/") ? apiRoot : effectiveBaseURL
        return base + (path.hasSuffix("/") ? String(path.dropLast()) : path)
    }

    public var maskedKey: String {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 8 else { return trimmed.isEmpty ? "Not set" : "••••" }
        let prefix = trimmed.prefix(4)
        let suffix = trimmed.suffix(4)
        return "\(prefix)••••\(suffix)"
    }
}

public struct AppConfig: Codable, Sendable, Equatable {
    public static let refreshOptions = [0, 3, 5, 15, 30, 60]
    public var refreshInterval: Duration? {
        refreshIntervalMinutes > 0 ? .seconds(Double(refreshIntervalMinutes) * 60) : nil
    }

    /// Conservative refresh cadence in minutes. 0 = Manual Only (default).
    public var refreshIntervalMinutes: Int
    public var percentageMode: PercentageDisplayMode
    public var showMenuBarPercentage: Bool
    /// Older configurations omit this key and show all enabled providers.
    public var hiddenMenuBarIDs: Set<String>?
    public var menuBarOrder: [String]?
    public var menuBarWindows: [String: Set<String>]?
    public var menuBarNumbersOnly: Bool?
    public var menuBarPace: Bool?
    public var menuBarBird: Bool?
    public var menuBarAnthropicLogo: Bool?
    public var providerOrder: [String]?
    public var panelOrder: [String]?
    public var hiddenPanelIDs: Set<String>?
    public var panelCompact: Bool?
    public var panelShowEmpty: Bool?
    package var backdropOpacity: Double?
    package var effectiveBackdropOpacity: Double { min(1, max(0, backdropOpacity ?? 0.65)) }
    public var appearance: AppAppearance
    public var antigravitySourceMode: AntigravitySourceMode
    public var antigravityCLIPath: String
    public var enabledSubscriptions: [ProviderKind]
    public var apiAccounts: [APIAccountConfig]
    package var importedKeyFingerprints: Set<String>?

    public init(
        refreshIntervalMinutes: Int = 0,
        percentageMode: PercentageDisplayMode = .remaining,
        showMenuBarPercentage: Bool = true,
        appearance: AppAppearance = .system,
        antigravitySourceMode: AntigravitySourceMode = .auto,
        antigravityCLIPath: String = "",
        enabledSubscriptions: [ProviderKind] = [.antigravity, .codex, .claudeCode, .geminiCLI],
        apiAccounts: [APIAccountConfig] = []
    ) {
        self.refreshIntervalMinutes = refreshIntervalMinutes
        self.percentageMode = percentageMode
        self.showMenuBarPercentage = showMenuBarPercentage
        self.appearance = appearance
        self.antigravitySourceMode = antigravitySourceMode
        self.antigravityCLIPath = antigravityCLIPath
        self.enabledSubscriptions = enabledSubscriptions
        self.apiAccounts = apiAccounts
    }

    public static let `default` = AppConfig()
}

public struct ConfigStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let home = FileManager.default.homeDirectoryForCurrentUser
            self.fileURL = home
                .appendingPathComponent(".config", isDirectory: true)
                .appendingPathComponent("only-usage", isDirectory: true)
                .appendingPathComponent("config.json", isDirectory: false)
        }
    }

    package static func legacyDirectory(in root: URL) -> URL? {
        for name in ["usage-in-menu", "magpie-usage"] {
            let candidate = root.appending(path: name)
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    /// Publish a complete copy in one rename. Never merge into or replace an existing installation.
    package static func migrateLegacy(in root: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config")) throws {
        let fm = FileManager.default
        let new = root.appending(path: "only-usage")
        guard !fm.fileExists(atPath: new.path), let old = legacyDirectory(in: root) else { return }
        let stage = root.appending(path: ".only-usage-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: stage) }
        func copy(_ source: URL, to destination: URL) throws {
            let kind = try fm.attributesOfItem(atPath: source.path)[.type] as? FileAttributeType
            switch kind {
            case .typeDirectory:
                try fm.createDirectory(at: destination, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                for item in try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) {
                    try copy(item, to: destination.appending(path: item.lastPathComponent))
                }
            case .typeRegular:
                try fm.copyItem(at: source, to: destination)
                try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
            default:
                throw CocoaError(.fileReadUnsupportedScheme)
            }
        }
        try copy(old, to: stage)
        do { try fm.moveItem(at: stage, to: new) }
        catch CocoaError.fileWriteFileExists { return }
    }
    package func readConfig() throws -> AppConfig {
        do { return try JSONDecoder().decode(AppConfig.self, from: Data(contentsOf: fileURL)) }
        catch CocoaError.fileReadNoSuchFile { return .default }
    }

    public func load() -> AppConfig { (try? readConfig()) ?? .default }

    public func save(_ config: AppConfig) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)
        // Never expose a plaintext temporary file, even in an existing shared directory.
        let temp = dir.appending(path: ".config-\(UUID().uuidString)")
        let fd = open(temp.path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        defer { unlink(temp.path) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try file.write(contentsOf: data)
        try file.close()
        guard rename(temp.path, fileURL.path) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    }
}
