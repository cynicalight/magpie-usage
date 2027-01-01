import Foundation

public enum ProviderCategory: String, Codable, Sendable, CaseIterable {
    case subscription
    case apiBalance
}

public enum ProviderKind: String, Codable, Sendable, CaseIterable, Identifiable {
    // Subscriptions (read-only CLI / passive local)
    case antigravity
    case codex
    case claudeCode
    case geminiCLI

    // API Key balance providers (read-only HTTP)
    case openRouter
    case deepSeek
    case siliconFlow
    case moonshot
    case miniMax
    case openAIAdmin
    case anthropicAdmin
    case customRelay

    public var id: String { rawValue }

    public var category: ProviderCategory {
        switch self {
        case .antigravity, .codex, .claudeCode, .geminiCLI:
            return .subscription
        case .openRouter, .deepSeek, .siliconFlow, .moonshot, .miniMax, .openAIAdmin, .anthropicAdmin, .customRelay:
            return .apiBalance
        }
    }

    public var defaultDisplayName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .codex: return "Codex"
        case .claudeCode: return "Claude Code"
        case .geminiCLI: return "Gemini CLI"
        case .openRouter: return "OpenRouter"
        case .deepSeek: return "DeepSeek"
        case .siliconFlow: return "SiliconFlow"
        case .moonshot: return "Moonshot / Kimi"
        case .miniMax: return "MiniMax"
        case .openAIAdmin: return "OpenAI API"
        case .anthropicAdmin: return "Anthropic API"
        case .customRelay: return "OpenAI Relay"
        }
    }

    public var defaultBaseURL: String? {
        switch self {
        case .openRouter: return "https://openrouter.ai"
        case .deepSeek: return "https://api.deepseek.com"
        case .siliconFlow: return "https://api.siliconflow.cn"
        case .moonshot: return "https://api.moonshot.cn"
        case .miniMax: return "https://www.minimaxi.com"
        case .openAIAdmin: return "https://api.openai.com"
        case .anthropicAdmin: return "https://api.anthropic.com"
        case .customRelay: return ""
        case .antigravity, .codex, .claudeCode, .geminiCLI: return nil
        }
    }

    public var shortMonogram: String {
        switch self {
        case .antigravity: return "AG"
        case .codex: return "CX"
        case .claudeCode: return "CL"
        case .geminiCLI: return "GM"
        case .openRouter: return "OR"
        case .deepSeek: return "DS"
        case .siliconFlow: return "SF"
        case .moonshot: return "KM"
        case .miniMax: return "MM"
        case .openAIAdmin: return "OA"
        case .anthropicAdmin: return "AN"
        case .customRelay: return "RL"
        }
    }

    public static var apiBalanceKinds: [ProviderKind] {
        allCases.filter { $0.category == .apiBalance }
    }

    public static var subscriptionKinds: [ProviderKind] {
        allCases.filter { $0.category == .subscription }
    }
}

public enum QuotaSeverity: String, Codable, Sendable, Equatable {
    case healthy
    case warning
    case critical
    case unknown

    public static func from(remainingFraction: Double?) -> QuotaSeverity {
        guard let fraction = remainingFraction, fraction.isFinite else { return .unknown }
        if fraction <= 0.10 { return .critical }
        if fraction <= 0.25 { return .warning }
        return .healthy
    }
}

public struct QuotaWindow: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let subtitle: String?
    /// Concise, unique label for charts and tooltips (e.g. "AGY Gemini 5h", "Codex 7d").
    public let shortLabel: String?
    /// Remaining fraction in [0, 1]. Nil if unknown or disabled.
    public let remainingFraction: Double?
    public let resetAt: Date?
    public let resetDescription: String?
    /// Cycle duration in seconds (e.g., 18000 for 5h, 604800 for 7d), used to compute elapsed % and pacing curves.
    public let windowDurationSeconds: TimeInterval?
    /// Optional numeric label such as "420 / 500" or "$8.50 / $10.00"
    public let detailText: String?
    public let disabled: Bool

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        shortLabel: String? = nil,
        remainingFraction: Double?,
        resetAt: Date? = nil,
        resetDescription: String? = nil,
        windowDurationSeconds: TimeInterval? = nil,
        detailText: String? = nil,
        disabled: Bool = false
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.shortLabel = shortLabel
        if let f = remainingFraction, f.isFinite {
            self.remainingFraction = min(max(f, 0.0), 1.0)
        } else {
            self.remainingFraction = nil
        }
        self.resetAt = resetAt
        self.resetDescription = resetDescription
        self.windowDurationSeconds = windowDurationSeconds
            ?? Self.inferDurationSeconds(windowHint: nil, id: id, title: title)
        self.detailText = detailText
        self.disabled = disabled
    }

    public var usedFraction: Double? {
        remainingFraction.map { min(max(1.0 - $0, 0.0), 1.0) }
    }

    public var severity: QuotaSeverity {
        if disabled { return .unknown }
        return QuotaSeverity.from(remainingFraction: remainingFraction)
    }

    /// Fraction of the current quota window's time that has elapsed in [0, 1].
    public func elapsedFraction(at now: Date = Date()) -> Double? {
        guard let resetAt, resetAt.timeIntervalSince1970 > 86_400,
              let duration = windowDurationSeconds, duration > 0
        else {
            return nil
        }
        let windowStart = resetAt.addingTimeInterval(-duration)
        let elapsed = now.timeIntervalSince(windowStart) / duration
        return min(max(elapsed, 0.0), 1.0)
    }

    package func paceTickFraction(_ mode: PercentageDisplayMode, at now: Date) -> Double? {
        guard !disabled, let elapsed = elapsedFraction(at: now), elapsed.isFinite else { return nil }
        return mode == .remaining ? 1 - elapsed : elapsed
    }

    /// Clockwise from twelve o'clock, matching the quota arc.
    package func paceTickDegrees(_ mode: PercentageDisplayMode, at now: Date) -> Double? {
        paceTickFraction(mode, at: now).map { $0 * 360 }
    }

    /// Pacing ratio = usedFraction / elapsedFraction. > 1.0 means burning faster than even pace.
    public func paceRatio(at now: Date = Date()) -> Double? {
        guard let used = usedFraction,
              let elapsed = elapsedFraction(at: now),
              elapsed > 0.01
        else {
            return nil
        }
        return used / elapsed
    }

    public static func inferDurationSeconds(windowHint: String?, id: String, title: String) -> TimeInterval? {
        let combined = [windowHint ?? "", id, title]
            .joined(separator: " ")
            .lowercased()
            .replacingOccurrences(of: "_", with: "-")
        if combined.contains("5h") || combined.contains("5-hour") || combined.contains("five hour") || combined.contains("five-hour") || combined.contains("session") {
            return 5 * 3600
        }
        if combined.contains("7d") || combined.contains("weekly") || combined.contains("week") {
            return 7 * 86_400
        }
        if combined.contains("24h") || combined.contains("daily") || combined.contains("day") {
            return 86_400
        }
        if combined.contains("30d") || combined.contains("monthly") || combined.contains("month") {
            return 30 * 86_400
        }
        return nil
    }
}

public struct BalanceBreakdownItem: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let label: String
    public let value: String

    public init(id: String? = nil, label: String, value: String) {
        self.id = id ?? label
        self.label = label
        self.value = value
    }
}

public struct BalanceSummary: Codable, Sendable, Equatable {
    public let primaryAmount: Double
    public let currency: String
    public let primaryLabel: String
    public let isSpendOnly: Bool
    public let totalLimit: Double?
    public let usedAmount: Double?
    public let breakdown: [BalanceBreakdownItem]
    package struct DailySpend: Codable, Equatable, Sendable {
        package let date: Date
        package let amount: Double
    }
    package var dailySpend: [DailySpend]?

    public init(
        primaryAmount: Double,
        currency: String,
        primaryLabel: String = "Balance",
        isSpendOnly: Bool = false,
        totalLimit: Double? = nil,
        usedAmount: Double? = nil,
        breakdown: [BalanceBreakdownItem] = []
    ) {
        self.primaryAmount = primaryAmount
        self.currency = currency
        self.primaryLabel = primaryLabel
        self.isSpendOnly = isSpendOnly
        self.totalLimit = totalLimit
        self.usedAmount = usedAmount
        self.breakdown = breakdown
    }

    public var remainingFraction: Double? {
        guard let total = totalLimit, total > 0 else { return nil }
        if let used = usedAmount {
            return min(max((total - used) / total, 0.0), 1.0)
        }
        return min(max(primaryAmount / total, 0.0), 1.0)
    }
}

public enum ProviderStatus: Codable, Sendable, Equatable {
    case idle
    case loading
    case ready
    case unavailable(reason: String, actionHint: String?)
    case unsupported(reason: String)
    case error(message: String)

    public var isErrorOrUnavailable: Bool {
        switch self {
        case .unavailable, .unsupported, .error: return true
        default: return false
        }
    }
}

public struct ProviderSnapshot: Identifiable, Codable, Sendable, Equatable {
    package var subscription = SubscriptionAccount()
    private enum CodingKeys: String, CodingKey {
        case id, kind, displayName, badgeText, sourceLabel, status, windows, balance, updatedAt
    }
    public let id: String
    public let kind: ProviderKind
    public let displayName: String
    public let badgeText: String?
    public let sourceLabel: String?
    public let status: ProviderStatus
    public let windows: [QuotaWindow]
    public let balance: BalanceSummary?
    public let updatedAt: Date

    public init(
        id: String,
        kind: ProviderKind,
        displayName: String,
        badgeText: String? = nil,
        sourceLabel: String? = nil,
        status: ProviderStatus,
        windows: [QuotaWindow] = [],
        balance: BalanceSummary? = nil,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.displayName = displayName
        self.badgeText = badgeText
        self.sourceLabel = sourceLabel
        self.status = status
        self.windows = windows
        self.balance = balance
        self.updatedAt = updatedAt
    }

    package var providerName: String {
        guard kind.category == .apiBalance, let split = displayName.range(of: " · ") else { return displayName }
        return String(displayName[..<split.lowerBound])
    }

    package func overviewWindows(selectedIDs: Set<String>?) -> ArraySlice<QuotaWindow> {
        var active = windows.filter { !$0.disabled && $0.remainingFraction != nil }
        if kind == .antigravity {
            let picks = active.filter { selectedIDs?.contains($0.id) == true }
            if !picks.isEmpty { active = picks }
            if picks.isEmpty || picks.count > 2 {
                let gemini = active.filter {
                    $0.id.lowercased().hasPrefix("gemini") || ($0.shortLabel ?? $0.title).localizedCaseInsensitiveContains("gemini")
                }
                if !gemini.isEmpty { active = gemini }
            }
        }
        active.sort { ($0.windowDurationSeconds ?? .infinity) < ($1.windowDurationSeconds ?? .infinity) }
        return active.prefix(2)
    }

    package var showInPanel: Bool {
        if case .unsupported = status { return false }
        return kind.category != .apiBalance || balance != nil || !windows.isEmpty || status.isErrorOrUnavailable
    }

    package enum OverviewCard { case quota, balance }

    package func overviewCard(showDepleted: Bool) -> OverviewCard? {
        guard status == .ready else { return nil }
        if windows.contains(where: { !$0.disabled && $0.remainingFraction != nil }) {
            if showDepleted || windows.contains(where: { !$0.disabled && ($0.remainingFraction ?? 0) > 0 }) { return .quota }
        }
        guard let balance, balance.primaryAmount.isFinite,
              showDepleted || balance.isSpendOnly || balance.primaryAmount != 0 else { return nil }
        return .balance
    }

    /// Lowest remaining fraction across all active quota windows (useful for menu bar badge).
    public var lowestRemainingFraction: Double? {
        let fractions = windows.compactMap { $0.disabled ? nil : $0.remainingFraction }
        if let minWindow = fractions.min() {
            return minWindow
        }
        return balance?.remainingFraction
    }
}
