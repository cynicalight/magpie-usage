import Foundation

public enum AntigravitySourceMode: String, Codable, Sendable, CaseIterable {
    /// Tries `agy usage --json` first; falls back to passive statusLine snapshot if available.
    case auto
    /// Only runs `agy usage --json`.
    case cliOnly
    /// Only reads passive statusLine JSON snapshot (zero subprocesses).
    case statusLineOnly
}

public enum AntigravityParseError: LocalizedError, Equatable, Sendable {
    case unsuccessfulReport(String)
    case missingQuotaGroups
    case noKnownQuota
    case invalidStatusLine

    public var errorDescription: String? {
        switch self {
        case .unsuccessfulReport(let reason):
            return "Antigravity CLI report failed: \(reason)"
        case .missingQuotaGroups:
            return "Antigravity usage report did not contain quota groups."
        case .noKnownQuota:
            return "Antigravity usage report had no active quota readings."
        case .invalidStatusLine:
            return "Antigravity statusLine snapshot could not be parsed."
        }
    }
}

public enum AntigravityVersion {
    public static let minimumSupported = (major: 1, minor: 5, patch: 22)

    /// Parses semantic version string such as "1.6.5" or "agy 1.5.22-beta.1" and checks >= 1.5.22.
    public static func isSupported(_ raw: String) -> Bool {
        guard let parsed = parseSemVer(raw) else { return false }
        if parsed.major != minimumSupported.major { return parsed.major > minimumSupported.major }
        if parsed.minor != minimumSupported.minor { return parsed.minor > minimumSupported.minor }
        return parsed.patch >= minimumSupported.patch
    }

    public static func parseSemVer(_ raw: String) -> (major: Int, minor: Int, patch: Int)? {
        let pattern = #"(\d+)\.(\d+)\.(\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
              match.numberOfRanges == 4,
              let r1 = Range(match.range(at: 1), in: raw),
              let r2 = Range(match.range(at: 2), in: raw),
              let r3 = Range(match.range(at: 3), in: raw),
              let major = Int(raw[r1]),
              let minor = Int(raw[r2]),
              let patch = Int(raw[r3])
        else {
            return nil
        }
        return (major, minor, patch)
    }
}

public enum AntigravityUsageParser {
    /// Parses official `agy usage --json` output into normalized `QuotaWindow` entries.
    /// Supports both `{ status, command: { name: "usage", data: { groups } } }` and direct `{ groups }` payloads,
    /// with either snake_case or camelCase keys.
    public static func parseCLIUsageJSON(_ data: Data) throws -> [QuotaWindow] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        let report = try decoder.decode(CLIUsageReport.self, from: data)
        let payload: QuotaSummaryPayload

        if let command = report.command {
            guard report.status?.uppercased() == "SUCCESS", command.name == "usage" else {
                throw AntigravityParseError.unsuccessfulReport(report.status ?? "unknown")
            }
            payload = command.data
        } else {
            if let status = report.status, status.uppercased() != "SUCCESS" {
                throw AntigravityParseError.unsuccessfulReport(status)
            }
            let direct = try decoder.decode(DirectQuotaResponse.self, from: data)
            guard let resolved = direct.resolvedPayload else {
                throw AntigravityParseError.missingQuotaGroups
            }
            payload = resolved
        }

        let groups = payload.groups ?? []
        guard !groups.isEmpty else {
            throw AntigravityParseError.missingQuotaGroups
        }

        var windows: [QuotaWindow] = []
        var usedTitles: Set<String> = []
        var usedShortLabels: Set<String> = []

        for (groupIdx, group) in groups.enumerated() {
            let rawGroup = nonEmpty(group.displayName ?? group.name) ?? "Group \(groupIdx + 1)"
            let buckets = group.buckets ?? []
            for bucket in buckets {
                let bucketId = nonEmpty(bucket.bucketId ?? bucket.id) ?? "\(groupIdx)-\(windows.count)"
                let rawBucket = nonEmpty(bucket.displayName ?? bucket.name) ?? rawGroup
                let fraction = bucket.remainingFraction ?? bucket.remaining?.remainingFraction
                let resetAt = UsageFormatters.parseResetISO8601(bucket.resetTime)
                let disabled = bucket.disabled ?? false

                let family = shortFamilyName(rawGroup: rawGroup, bucketId: bucketId)
                let periodTag = shortPeriodTag(windowHint: bucket.window, bucketId: bucketId, title: rawBucket)
                let duration = QuotaWindow.inferDurationSeconds(windowHint: bucket.window, id: bucketId, title: rawBucket)

                var cardTitle: String
                var subtitle: String?
                if let periodTag {
                    cardTitle = "\(family) · \(periodTag)"
                    subtitle = rawBucket.caseInsensitiveCompare(cardTitle) == .orderedSame ? nil : rawGroup
                } else if rawBucket.caseInsensitiveCompare(rawGroup) != .orderedSame {
                    cardTitle = rawBucket
                    subtitle = rawGroup
                } else {
                    cardTitle = rawBucket
                    subtitle = nonEmpty(bucket.window ?? group.description)
                }

                // Guarantee unique card title even if multiple buckets share generic names.
                if usedTitles.contains(cardTitle.lowercased()) {
                    cardTitle = "\(cardTitle) (\(bucketId))"
                }
                usedTitles.insert(cardTitle.lowercased())

                let chartFamily = family.replacingOccurrences(of: "Claude / GPT", with: "Claude")
                    .replacingOccurrences(of: "Claude/GPT", with: "Claude")
                var shortLabel = periodTag != nil ? "AGY \(chartFamily) \(periodTag!)" : "AGY \(chartFamily)"
                if usedShortLabels.contains(shortLabel.lowercased()) {
                    shortLabel = "AGY \(bucketId)"
                }
                usedShortLabels.insert(shortLabel.lowercased())

                windows.append(QuotaWindow(
                    id: bucketId,
                    title: cardTitle,
                    subtitle: subtitle,
                    shortLabel: shortLabel,
                    remainingFraction: disabled ? nil : fraction,
                    resetAt: resetAt,
                    resetDescription: nonEmpty(bucket.description),
                    windowDurationSeconds: duration,
                    disabled: disabled
                ))
            }
        }

        guard !windows.isEmpty else {
            throw AntigravityParseError.missingQuotaGroups
        }
        guard windows.contains(where: { !$0.disabled && $0.remainingFraction != nil }) else {
            throw AntigravityParseError.noKnownQuota
        }
        return windows
    }

    /// Parses a passive `statusLine` JSON snapshot (CodexBar / OnlyUsage compatible format).
    public static func parseStatusLineSnapshot(_ data: Data) throws -> (windows: [QuotaWindow], capturedAt: Date) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        let snapshot: StatusLineSnapshot
        do {
            snapshot = try decoder.decode(StatusLineSnapshot.self, from: data)
        } catch {
            // Also try numeric epoch seconds date decoding (Swift's default JSONEncoder date strategy).
            let fallbackDecoder = JSONDecoder()
            fallbackDecoder.keyDecodingStrategy = .convertFromSnakeCase
            do {
                snapshot = try fallbackDecoder.decode(StatusLineSnapshot.self, from: data)
            } catch {
                throw AntigravityParseError.invalidStatusLine
            }
        }

        var windows: [QuotaWindow] = []
        for (id, bucket) in snapshot.quota.sorted(by: { $0.key < $1.key }) {
            let family = statusLineGroupName(for: id)
            let periodTag = shortPeriodTag(windowHint: nil, bucketId: id, title: id)
            let duration = QuotaWindow.inferDurationSeconds(windowHint: nil, id: id, title: id)
            let cardTitle = periodTag != nil ? "\(family) · \(periodTag!)" : family
            let chartFamily = family.replacingOccurrences(of: "Claude / GPT", with: "Claude")
            let shortLabel = periodTag != nil ? "AGY \(chartFamily) \(periodTag!)" : "AGY \(chartFamily)"

            let resetDate: Date?
            if let r = bucket.reset, r.timeIntervalSince1970 > 86_400 {
                resetDate = r
            } else {
                resetDate = nil
            }
            if let fraction = bucket.fraction, fraction.isFinite {
                windows.append(QuotaWindow(
                    id: id,
                    title: cardTitle,
                    subtitle: id,
                    shortLabel: shortLabel,
                    remainingFraction: fraction,
                    resetAt: resetDate,
                    windowDurationSeconds: duration
                ))
            } else if let amount = bucket.amount, amount.isFinite {
                windows.append(QuotaWindow(
                    id: id,
                    title: cardTitle,
                    shortLabel: shortLabel,
                    remainingFraction: nil,
                    resetAt: resetDate,
                    windowDurationSeconds: duration,
                    detailText: String(format: "%.0f left", amount)
                ))
            }
        }

        guard !windows.isEmpty else {
            throw AntigravityParseError.noKnownQuota
        }
        return (windows, snapshot.capturedAt)
    }

    private static func shortFamilyName(rawGroup: String, bucketId: String?) -> String {
        if let id = bucketId?.lowercased() {
            if id.hasPrefix("gemini") { return "Gemini" }
            if id.hasPrefix("3p") || id.contains("claude") || id.contains("third-party") || id.contains("third_party") {
                return "Claude / GPT"
            }
        }
        let lower = rawGroup.lowercased()
        if lower.contains("gemini") { return "Gemini" }
        if lower.contains("claude") || lower.contains("3p") || lower.contains("third") || lower.contains("gpt") {
            return "Claude / GPT"
        }
        return rawGroup
    }

    private static func shortPeriodTag(windowHint: String?, bucketId: String, title: String) -> String? {
        let combined = [windowHint ?? "", bucketId, title]
            .joined(separator: " ")
            .lowercased()
            .replacingOccurrences(of: "_", with: "-")
        if combined.contains("5h") || combined.contains("5-hour") || combined.contains("five hour") || combined.contains("five-hour") || combined.contains("session") {
            return "5h"
        }
        if combined.contains("7d") || combined.contains("weekly") || combined.contains("week") {
            return "7d"
        }
        if combined.contains("24h") || combined.contains("daily") {
            return "24h"
        }
        if combined.contains("30d") || combined.contains("monthly") {
            return "30d"
        }
        return nil
    }

    private static func statusLineGroupName(for id: String) -> String {
        let normalized = id.lowercased().replacingOccurrences(of: "_", with: "-")
        let suffixes = ["-five-hour", "-5-hour", "-5h", "-session", "-weekly"]
        var base = normalized
        for suffix in suffixes where base.hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count))
            break
        }
        switch base {
        case "gemini": return "Gemini"
        case "3p", "third-party", "claude-gpt": return "Claude / GPT"
        default: return base.replacingOccurrences(of: "-", with: " ").capitalized
        }
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    // MARK: - Decodable wire types

    private struct CLIUsageReport: Decodable {
        let status: String?
        let command: Command?

        struct Command: Decodable {
            let name: String
            let data: QuotaSummaryPayload
        }
    }

    private struct DirectQuotaResponse: Decodable {
        let response: QuotaSummaryPayload?
        let summary: QuotaSummaryPayload?
        let groups: [QuotaSummaryGroupPayload]?

        var resolvedPayload: QuotaSummaryPayload? {
            if let response { return response }
            if let summary { return summary }
            if let groups { return QuotaSummaryPayload(description: nil, groups: groups) }
            return nil
        }
    }

    private struct QuotaSummaryPayload: Decodable {
        let description: String?
        let groups: [QuotaSummaryGroupPayload]?
    }

    private struct QuotaSummaryGroupPayload: Decodable {
        let displayName: String?
        let name: String?
        let description: String?
        let buckets: [QuotaSummaryBucketPayload]?
    }

    private struct QuotaSummaryBucketPayload: Decodable {
        let bucketId: String?
        let id: String?
        let displayName: String?
        let name: String?
        let description: String?
        let disabled: Bool?
        let remainingFraction: Double?
        let remaining: QuotaSummaryRemainingPayload?
        let resetTime: String?
        let window: String?
    }

    private struct QuotaSummaryRemainingPayload: Decodable {
        let remainingFraction: Double?

        private enum CodingKeys: String, CodingKey {
            case remainingFraction
            case oneofCase = "case"
            case value
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let direct = try container.decodeIfPresent(Double.self, forKey: .remainingFraction) {
                self.remainingFraction = direct
                return
            }
            let oneofCase = try container.decodeIfPresent(String.self, forKey: .oneofCase)
            self.remainingFraction = oneofCase == "remainingFraction"
                ? try container.decodeIfPresent(Double.self, forKey: .value)
                : nil
        }
    }

    private struct StatusLineSnapshot: Decodable {
        let capturedAt: Date
        let quota: [String: StatusLineBucket]
    }

    private struct StatusLineBucket: Decodable {
        let fraction: Double?
        let amount: Double?
        let reset: Date?
    }
}

private actor AgyVersionCache {
    static let shared = AgyVersionCache()
    private var cached: (url: URL, modified: Date, version: String)?

    func version(at path: String) async throws -> String {
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        let modified = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if let cached, url == cached.url, modified == cached.modified { return cached.version }
        let result = try await SafeProcessRunner.run(executablePath: path, arguments: ["--version"], timeoutSeconds: 3)
        let version = String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.timedOut, result.exitCode == 0, !version.isEmpty else { throw CocoaError(.executableLoad) }
        if let modified { cached = (url, modified, version) }
        return version
    }
}

/// Only the official `agy usage --json` CLI or a passive statusLine snapshot.
public struct AntigravityProviderClient: Sendable {
    public let sourceMode: AntigravitySourceMode
    public let customCLIPath: String?
    public let customStatusLinePath: String?

    public init(
        sourceMode: AntigravitySourceMode = .auto,
        customCLIPath: String? = nil,
        customStatusLinePath: String? = nil
    ) {
        self.sourceMode = sourceMode
        self.customCLIPath = customCLIPath
        self.customStatusLinePath = customStatusLinePath
    }

    public func fetch() async -> ProviderSnapshot {
        switch sourceMode {
        case .statusLineOnly:
            return readPassiveStatusLine()
        case .cliOnly:
            return await fetchFromCLI()
        case .auto:
            let cliSnapshot = await fetchFromCLI()
            if case .ready = cliSnapshot.status {
                return cliSnapshot
            }
            var passive = readPassiveStatusLine()
            if case .ready = passive.status {
                passive.subscription.version = cliSnapshot.subscription.version ?? passive.subscription.version
                return passive
            }
            return cliSnapshot
        }
    }

    private func fetchFromCLI() async -> ProviderSnapshot {
        guard let agyPath = SafeProcessRunner.executable("agy", override: customCLIPath, envKey: "ANTIGRAVITY_CLI_PATH") else {
            return ProviderSnapshot(
                id: "subscription-antigravity",
                kind: .antigravity,
                displayName: "Antigravity",
                badgeText: "agy CLI",
                sourceLabel: "agy usage --json",
                status: .unavailable(
                    reason: "agy CLI not found. Install v1.5.22+ via Homebrew.",
                    actionHint: "brew install --cask antigravity-cli"
                )
            )
        }

        var snapshot = await readUsage(at: agyPath)
        snapshot.subscription.cliPath = agyPath
        if snapshot.status == .ready, snapshot.subscription.email == nil,
           let banner = await AntigravityBanner.shared.account(at: agyPath) {
            snapshot.subscription = snapshot.subscription.supplementing(with: banner)
        } else if case .unavailable(_, let hint) = snapshot.status, hint == "agy login" {
            await AntigravityBanner.shared.forget(agyPath)
        }
        if let badge = snapshot.badgeText, let version = AntigravityVersion.parseSemVer(badge) {
            snapshot.subscription.version = "agy \(version.major).\(version.minor).\(version.patch)"
        }
        return snapshot
    }

    private func readUsage(at agyPath: String) async -> ProviderSnapshot {
        // Verify version >= 1.5.22 before calling `agy usage --json`.
        do {
            let verText = try await AgyVersionCache.shared.version(at: agyPath)
            if !AntigravityVersion.isSupported(verText) {
                return ProviderSnapshot(
                    id: "subscription-antigravity",
                    kind: .antigravity,
                    displayName: "Antigravity",
                    badgeText: "agy \(verText)",
                    sourceLabel: "agy usage --json",
                    status: .unavailable(
                        reason: "Update agy to v1.5.22 or later for compliant JSON usage.",
                        actionHint: "brew upgrade --cask antigravity-cli"
                    )
                )
            }

            let usageResult = try await SafeProcessRunner.run(
                executablePath: agyPath,
                arguments: ["usage", "--json"],
                timeoutSeconds: 12
            )

            if usageResult.timedOut {
                return ProviderSnapshot(
                    id: "subscription-antigravity",
                    kind: .antigravity,
                    displayName: "Antigravity",
                    badgeText: "agy \(verText)",
                    sourceLabel: "agy usage --json",
                    status: .error(message: "agy usage timed out after 12s.")
                )
            }

            if usageResult.exitCode != 0 {
                let combined = (String(data: usageResult.stderr, encoding: .utf8) ?? "") + "\n" +
                    (String(data: usageResult.stdout, encoding: .utf8) ?? "")
                let lowered = combined.lowercased()
                if lowered.contains("sign in") || lowered.contains("login") || lowered.contains("authenticate") {
                    return ProviderSnapshot(
                        id: "subscription-antigravity",
                        kind: .antigravity,
                        displayName: "Antigravity",
                        badgeText: "agy \(verText)",
                        sourceLabel: "agy usage --json",
                        status: .unavailable(
                            reason: "Not signed in to agy CLI. Sign in via Terminal, then refresh.",
                            actionHint: "agy login"
                        )
                    )
                }
                if lowered.contains("api key") || lowered.contains("api-key") {
                    return ProviderSnapshot(
                        id: "subscription-antigravity",
                        kind: .antigravity,
                        displayName: "Antigravity",
                        badgeText: "agy \(verText)",
                        sourceLabel: "agy usage --json",
                        status: .unavailable(
                            reason: "agy usage is unavailable with Gemini API-key auth.",
                            actionHint: "agy login"
                        )
                    )
                }
                return ProviderSnapshot(
                    id: "subscription-antigravity",
                    kind: .antigravity,
                    displayName: "Antigravity",
                    badgeText: "agy \(verText)",
                    sourceLabel: "agy usage --json",
                    status: .error(message: "agy usage exited with status \(usageResult.exitCode).")
                )
            }

            let windows = try AntigravityUsageParser.parseCLIUsageJSON(usageResult.stdout)
            var snapshot = ProviderSnapshot(
                id: "subscription-antigravity",
                kind: .antigravity,
                displayName: "Antigravity",
                badgeText: verText.isEmpty ? "agy CLI" : "agy \(verText)",
                sourceLabel: "agy usage --json",
                status: .ready,
                windows: windows,
                updatedAt: Date()
            )
            snapshot.subscription = .reported(usageResult.stdout)
            snapshot.subscription.signedIn = true
            return snapshot
        } catch {
            return ProviderSnapshot(
                id: "subscription-antigravity",
                kind: .antigravity,
                displayName: "Antigravity",
                badgeText: "agy CLI",
                sourceLabel: "agy usage --json",
                status: .error(message: error.localizedDescription)
            )
        }
    }

    private func readPassiveStatusLine() -> ProviderSnapshot {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var candidates: [URL] = []
        if let custom = customStatusLinePath?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            candidates.append(URL(fileURLWithPath: (custom as NSString).expandingTildeInPath))
        }
        candidates.append(home.appendingPathComponent(".config/only-usage/antigravity-statusline.json"))
        candidates.append(home.appendingPathComponent(".codexbar/antigravity/statusline.json"))

        for url in candidates where fm.fileExists(atPath: url.path) {
            if let data = try? Data(contentsOf: url),
               let parsed = try? AntigravityUsageParser.parseStatusLineSnapshot(data)
            {
                var snapshot = ProviderSnapshot(
                    id: "subscription-antigravity",
                    kind: .antigravity,
                    displayName: "Antigravity",
                    badgeText: "statusLine",
                    sourceLabel: "Passive snapshot",
                    status: .ready,
                    windows: parsed.windows,
                    updatedAt: parsed.capturedAt
                )
                snapshot.subscription = .reported(data)
                snapshot.subscription.signedIn = true
                return snapshot
            }
        }

        return ProviderSnapshot(
            id: "subscription-antigravity",
            kind: .antigravity,
            displayName: "Antigravity",
            badgeText: "statusLine",
            sourceLabel: "Passive snapshot",
            status: .unavailable(
                reason: "No passive statusLine snapshot found yet.",
                actionHint: nil
            )
        )
    }
}
