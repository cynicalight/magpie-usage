import Foundation

/// Read-only parser for `codexbar usage --provider <name> --json` output (used optionally for Codex / Claude / Gemini).
public enum CodexBarCLIParser {
    public static func parseUsageJSON(_ data: Data, kind: ProviderKind) throws -> ProviderSnapshot {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        // CodexBar CLI outputs either a single object or an array of provider entries.
        let entry: Entry
        if let list = try? decoder.decode([Entry].self, from: data), let first = list.first {
            entry = first
        } else {
            entry = try decoder.decode(Entry.self, from: data)
        }

        var snapshot = quota(entry, kind: kind)
        snapshot.subscription = .reported(data)
        return snapshot
    }

    private static func quota(_ entry: Entry, kind: ProviderKind) -> ProviderSnapshot {
        if let err = entry.error?.message, !err.isEmpty {
            return ProviderSnapshot(
                id: "subscription-\(kind.rawValue)",
                kind: kind,
                displayName: kind.defaultDisplayName,
                badgeText: entry.usage?.planName ?? "CLI",
                sourceLabel: entry.source ?? "codexbar",
                status: .unavailable(reason: err, actionHint: nil)
            )
        }

        guard let usage = entry.usage else {
            return ProviderSnapshot(
                id: "subscription-\(kind.rawValue)",
                kind: kind,
                displayName: kind.defaultDisplayName,
                sourceLabel: entry.source ?? "codexbar",
                status: .unavailable(reason: "No quota data returned.", actionHint: nil)
            )
        }

        var windows: [QuotaWindow] = []
        let prefix = shortProviderPrefix(for: kind)
        if let primary = usage.primary {
            windows.append(makeWindow(id: "primary", defaultTitle: "Session (5h)", shortLabel: "\(prefix) 5h", duration: 5 * 3600, payload: primary))
        }
        if let secondary = usage.secondary {
            windows.append(makeWindow(id: "secondary", defaultTitle: "Weekly", shortLabel: "\(prefix) 7d", duration: 7 * 86_400, payload: secondary))
        }
        if let tertiary = usage.tertiary {
            windows.append(makeWindow(id: "tertiary", defaultTitle: "Model Limit", shortLabel: "\(prefix) Model", duration: nil, payload: tertiary))
        }

        guard !windows.isEmpty else {
            return ProviderSnapshot(
                id: "subscription-\(kind.rawValue)",
                kind: kind,
                displayName: kind.defaultDisplayName,
                badgeText: usage.planName,
                sourceLabel: entry.source ?? "codexbar",
                status: .unavailable(reason: "No active quota windows.", actionHint: nil)
            )
        }

        return ProviderSnapshot(
            id: "subscription-\(kind.rawValue)",
            kind: kind,
            displayName: kind.defaultDisplayName,
            badgeText: usage.planName ?? "Subscription",
            sourceLabel: entry.source ?? "codexbar",
            status: .ready,
            windows: windows,
            updatedAt: Date()
        )
    }

    private static func shortProviderPrefix(for kind: ProviderKind) -> String {
        switch kind {
        case .codex: return "Codex"
        case .claudeCode: return "Claude"
        case .geminiCLI: return "Gemini"
        default: return kind.defaultDisplayName
        }
    }

    private static func makeWindow(
        id: String,
        defaultTitle: String,
        shortLabel: String,
        duration: TimeInterval?,
        payload: WindowPayload
    ) -> QuotaWindow {
        let remainingFraction: Double?
        if let rem = payload.remainingPercent {
            remainingFraction = rem / 100.0
        } else if let used = payload.usedPercent {
            remainingFraction = (100.0 - used) / 100.0
        } else if let remFrac = payload.remainingFraction {
            remainingFraction = remFrac
        } else {
            remainingFraction = nil
        }

        let resetDate = UsageFormatters.parseResetISO8601(payload.resetsAt ?? payload.resetTime)
        let title = payload.label?.isEmpty == false ? payload.label! : defaultTitle
        return QuotaWindow(
            id: id,
            title: title,
            shortLabel: shortLabel,
            remainingFraction: remainingFraction,
            resetAt: resetDate,
            resetDescription: payload.resetDescription,
            windowDurationSeconds: duration
        )
    }

    private struct Entry: Decodable {
        let provider: String?
        let source: String?
        let usage: UsagePayload?
        let error: ErrorPayload?
    }

    private struct ErrorPayload: Decodable {
        let message: String?
    }

    private struct UsagePayload: Decodable {
        let planName: String?
        let primary: WindowPayload?
        let secondary: WindowPayload?
        let tertiary: WindowPayload?
    }

    private struct WindowPayload: Decodable {
        let label: String?
        let usedPercent: Double?
        let remainingPercent: Double?
        let remainingFraction: Double?
        let resetsAt: String?
        let resetTime: String?
        let resetDescription: String?
    }
}

/// Read-only subscription provider client for Codex, Claude Code, and Gemini CLI.
/// Delegates read-only queries to `codexbar` CLI when available, without modifying any agent config or running proxies.
public struct SubscriptionCLIProviderClient: Sendable {
    public let kind: ProviderKind

    public init(kind: ProviderKind) {
        self.kind = kind
    }

    private var codexBarProviderArg: String {
        switch kind {
        case .codex: return "codex"
        case .claudeCode: return "claude"
        case .geminiCLI: return "gemini"
        default: return kind.rawValue
        }
    }

    public func fetch() async -> ProviderSnapshot {
        let name = codexBarProviderArg
        let key = "\(name.uppercased())_CLI_PATH"
        let native = SafeProcessRunner.executable(name, envKey: key)
        if let codexbar = SafeProcessRunner.executable("codexbar") {
            // Supply resolved paths instead of letting each CodexBar invocation
            // rediscover them through the user's interactive zsh startup files.
            var environment = ["SHELL": "/bin/sh"]
            if let native { environment[key] = native }
            let arguments = ["usage", "--provider", name, "--json", "--no-color", "--no-credits"]
            let start = ProcessInfo.processInfo.systemUptime
            // A locally installed Codex may be signed out. Keep automatic discovery
            // available in that case, sharing the original 12-second budget.
            if kind == .codex, native != nil,
               let result = try? await SafeProcessRunner.run(executablePath: codexbar,
                   arguments: arguments + ["--source", "cli"], extraEnvironment: environment, timeoutSeconds: 12),
               !result.timedOut, let snapshot = try? CodexBarCLIParser.parseUsageJSON(result.stdout, kind: kind),
               snapshot.status == .ready {
                return snapshot
            }
            do {
                let remaining = 12 - (ProcessInfo.processInfo.systemUptime - start)
                guard remaining > 0.5 else {
                    return ProviderSnapshot(id: "subscription-\(kind.rawValue)", kind: kind, displayName: kind.defaultDisplayName,
                                            sourceLabel: "codexbar", status: .error(message: "CodexBar timed out after 12s."))
                }
                let result = try await SafeProcessRunner.run(executablePath: codexbar, arguments: arguments,
                                                             extraEnvironment: environment, timeoutSeconds: remaining)
                if result.timedOut {
                    return ProviderSnapshot(id: "subscription-\(kind.rawValue)", kind: kind, displayName: kind.defaultDisplayName,
                                            sourceLabel: "codexbar", status: .error(message: "CodexBar timed out after 12s."))
                }
                return try CodexBarCLIParser.parseUsageJSON(result.stdout, kind: kind)
            } catch {
                return ProviderSnapshot(id: "subscription-\(kind.rawValue)", kind: kind, displayName: kind.defaultDisplayName,
                                        sourceLabel: "codexbar", status: .error(message: "Could not read \(kind.defaultDisplayName) usage from CodexBar."))
            }
        }

        if native != nil {
            return ProviderSnapshot(
                id: "subscription-\(kind.rawValue)",
                kind: kind,
                displayName: kind.defaultDisplayName,
                badgeText: "CLI",
                sourceLabel: name,
                status: .unavailable(
                    reason: "CLI installed. Install codexbar CLI for read-only quota metrics.",
                    actionHint: "brew install steipete/tap/codexbar"
                )
            )
        }

        return ProviderSnapshot(
            id: "subscription-\(kind.rawValue)",
            kind: kind,
            displayName: kind.defaultDisplayName,
            sourceLabel: name,
            status: .unavailable(
                reason: "\(kind.defaultDisplayName) CLI not detected on this Mac.",
                actionHint: nil
            )
        )
    }
}
