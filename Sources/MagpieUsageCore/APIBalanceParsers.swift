import Foundation

public enum APIBalanceParseError: LocalizedError, Equatable, Sendable {
    case invalidResponse(String)
    case http(Int)
    case apiError(String)
    case unlimited

    public var errorDescription: String? {
        switch self {
        case .invalidResponse(let detail): return "Unexpected API response: \(detail)"
        case .http(let status): return "HTTP \(status)" + ([401, 403].contains(status) ? " (check credentials)" : "")
        case .apiError(let message): return message
        case .unlimited: return "Unlimited key. Enable user quota queries or configure an account access token and user ID."
        }
    }
}

public enum APIBalanceParsers {
    // MARK: - OpenRouter

    /// Parses `GET https://openrouter.ai/api/v1/credits`
    public static func parseOpenRouterCredits(_ data: Data) throws -> BalanceSummary {
        struct Response: Decodable {
            struct Payload: Decodable {
                let totalCredits: Double
                let totalUsage: Double
            }
            let data: Payload
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let resp = try decoder.decode(Response.self, from: data)
        let remaining = max(0, resp.data.totalCredits - resp.data.totalUsage)
        return BalanceSummary(
            primaryAmount: remaining,
            currency: "USD",
            primaryLabel: "Remaining",
            totalLimit: resp.data.totalCredits,
            usedAmount: resp.data.totalUsage,
            breakdown: [
                BalanceBreakdownItem(label: "Total", value: UsageFormatters.formatCurrency(amount: resp.data.totalCredits, currency: "USD")),
                BalanceBreakdownItem(label: "Used", value: UsageFormatters.formatCurrency(amount: resp.data.totalUsage, currency: "USD"))
            ]
        )
    }

    /// Parses `GET https://openrouter.ai/api/v1/auth/key` fallback when credits endpoint is unavailable.
    public static func parseOpenRouterAuthKey(_ data: Data) throws -> BalanceSummary {
        struct Response: Decodable {
            struct Payload: Decodable {
                let label: String?
                let usage: Double?
                let limit: Double?
                let limitRemaining: Double?
            }
            let data: Payload
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let resp = try decoder.decode(Response.self, from: data)
        let used = resp.data.usage ?? 0
        if let limit = resp.data.limit {
            let remaining = resp.data.limitRemaining ?? max(0, limit - used)
            return BalanceSummary(
                primaryAmount: remaining,
                currency: "USD",
                primaryLabel: "Key Limit Remaining",
                totalLimit: limit,
                usedAmount: used,
                breakdown: [
                    BalanceBreakdownItem(label: "Limit", value: UsageFormatters.formatCurrency(amount: limit, currency: "USD")),
                    BalanceBreakdownItem(label: "Used", value: UsageFormatters.formatCurrency(amount: used, currency: "USD"))
                ]
            )
        }
        return BalanceSummary(
            primaryAmount: used,
            currency: "USD",
            primaryLabel: "Key Usage",
            isSpendOnly: true,
            breakdown: [
                BalanceBreakdownItem(label: "Limit", value: "Unlimited")
            ]
        )
    }

    // MARK: - DeepSeek

    /// Parses `GET https://api.deepseek.com/user/balance`
    public static func parseDeepSeekBalance(_ data: Data) throws -> BalanceSummary {
        struct BalanceInfo: Decodable {
            let currency: String
            let totalBalance: String
            let grantedBalance: String?
            let toppedUpBalance: String?
        }
        struct Response: Decodable {
            let isAvailable: Bool?
            let balanceInfos: [BalanceInfo]?
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let resp = try decoder.decode(Response.self, from: data)
        guard let infos = resp.balanceInfos, !infos.isEmpty else {
            throw APIBalanceParseError.invalidResponse("Missing balance_infos")
        }

        // Prefer USD if present and positive, else first currency (typically CNY).
        let primary = infos.first(where: { $0.currency.uppercased() == "USD" && (Double($0.totalBalance) ?? 0) > 0 })
            ?? infos.first(where: { (Double($0.totalBalance) ?? 0) > 0 })
            ?? infos[0]

        let total = Double(primary.totalBalance) ?? 0
        var breakdown: [BalanceBreakdownItem] = []
        if let topped = primary.toppedUpBalance.flatMap(Double.init) {
            breakdown.append(BalanceBreakdownItem(
                label: "Topped up",
                value: UsageFormatters.formatCurrency(amount: topped, currency: primary.currency)
            ))
        }
        if let granted = primary.grantedBalance.flatMap(Double.init), granted > 0 {
            breakdown.append(BalanceBreakdownItem(
                label: "Granted",
                value: UsageFormatters.formatCurrency(amount: granted, currency: primary.currency)
            ))
        }
        for other in infos where other.currency != primary.currency {
            if let amt = Double(other.totalBalance), amt > 0 {
                breakdown.append(BalanceBreakdownItem(
                    label: other.currency.uppercased(),
                    value: UsageFormatters.formatCurrency(amount: amt, currency: other.currency)
                ))
            }
        }

        return BalanceSummary(
            primaryAmount: total,
            currency: primary.currency.uppercased(),
            primaryLabel: "Balance",
            breakdown: breakdown
        )
    }

    // MARK: - SiliconFlow (硅基流动)

    /// Parses `GET https://api.siliconflow.cn/v1/user/info` (or `.com`)
    public static func parseSiliconFlowUserInfo(_ data: Data, currency: String = "CNY") throws -> BalanceSummary {
        struct Payload: Decodable {
            let balance: FlexibleDouble?
            let chargeBalance: FlexibleDouble?
            let totalBalance: FlexibleDouble?
        }
        struct Response: Decodable {
            let code: Int?
            let message: String?
            let status: Bool?
            let data: Payload?
        }
        let resp = try JSONDecoder().decode(Response.self, from: data)
        if let status = resp.status, !status {
            throw APIBalanceParseError.apiError(resp.message ?? "SiliconFlow API error")
        }
        guard let payload = resp.data else {
            throw APIBalanceParseError.invalidResponse("Missing data")
        }
        let total = payload.totalBalance?.value ?? payload.balance?.value ?? 0
        var breakdown: [BalanceBreakdownItem] = []
        if let charge = payload.chargeBalance?.value {
            breakdown.append(BalanceBreakdownItem(
                label: "Paid",
                value: UsageFormatters.formatCurrency(amount: charge, currency: currency)
            ))
        }
        if let gift = payload.balance?.value {
            breakdown.append(BalanceBreakdownItem(
                label: "Gift",
                value: UsageFormatters.formatCurrency(amount: gift, currency: currency)
            ))
        }
        return BalanceSummary(
            primaryAmount: total,
            currency: currency,
            primaryLabel: "Total Balance",
            breakdown: breakdown
        )
    }

    // MARK: - Moonshot / Kimi

    /// Parses `GET https://api.moonshot.cn/v1/users/me/balance` (or `.ai`)
    public static func parseMoonshotBalance(_ data: Data, currency: String = "CNY") throws -> BalanceSummary {
        struct Payload: Decodable {
            let availableBalance: FlexibleDouble?
            let voucherBalance: FlexibleDouble?
            let cashBalance: FlexibleDouble?
        }
        struct Response: Decodable {
            let code: Int?
            let status: Bool?
            let scode: String?
            let data: Payload?
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let resp = try decoder.decode(Response.self, from: data)
        if let status = resp.status, !status {
            throw APIBalanceParseError.apiError(resp.scode ?? "Moonshot API error")
        }
        guard let payload = resp.data, let available = payload.availableBalance?.value else {
            throw APIBalanceParseError.invalidResponse("Missing available_balance")
        }
        var breakdown: [BalanceBreakdownItem] = []
        if let cash = payload.cashBalance?.value {
            breakdown.append(BalanceBreakdownItem(
                label: "Cash",
                value: UsageFormatters.formatCurrency(amount: cash, currency: currency)
            ))
        }
        if let voucher = payload.voucherBalance?.value, voucher > 0 {
            breakdown.append(BalanceBreakdownItem(
                label: "Voucher",
                value: UsageFormatters.formatCurrency(amount: voucher, currency: currency)
            ))
        }
        return BalanceSummary(
            primaryAmount: available,
            currency: currency,
            primaryLabel: "Available",
            breakdown: breakdown
        )
    }

    // MARK: - MiniMax Coding Plan

    /// Parses `GET https://www.minimaxi.com/v1/api/openplatform/coding_plan/remains`
    public static func parseMiniMaxRemains(_ data: Data) throws -> [QuotaWindow] {
        struct BaseResp: Decodable {
            let statusCode: Int?
            let statusMsg: String?
        }
        struct ModelRemain: Decodable {
            let modelName: String?
            let currentIntervalTotalCount: Double?
            let currentIntervalUsageCount: Double?
            let remainsTime: Double?
            let endTime: Double?
        }
        struct Response: Decodable {
            let baseResp: BaseResp?
            let modelRemains: [ModelRemain]?
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let resp = try decoder.decode(Response.self, from: data)
        if let code = resp.baseResp?.statusCode, code != 0 {
            throw APIBalanceParseError.apiError(resp.baseResp?.statusMsg ?? "MiniMax error \(code)")
        }
        guard let items = resp.modelRemains, !items.isEmpty else {
            throw APIBalanceParseError.invalidResponse("Missing model_remains")
        }

        return items.enumerated().map { idx, item in
            let title = item.modelName ?? "Coding Plan \(idx + 1)"
            let total = item.currentIntervalTotalCount ?? 0
            // MiniMax `current_interval_usage_count` is remaining count in current window (or used count);
            // when total > 0, compute remaining fraction safely.
            let remainingCount = item.currentIntervalUsageCount ?? 0
            let fraction: Double? = total > 0 ? min(max(remainingCount / total, 0), 1) : nil
            let resetDate: Date?
            if let endMs = item.endTime, endMs > 1_000_000_000_000 {
                resetDate = Date(timeIntervalSince1970: endMs / 1000.0)
            } else if let endSec = item.endTime, endSec > 86_400 {
                resetDate = Date(timeIntervalSince1970: endSec)
            } else if let remainsMs = item.remainsTime, remainsMs > 0 {
                resetDate = Date().addingTimeInterval(remainsMs / 1000.0)
            } else {
                resetDate = nil
            }
            let detail = total > 0 ? "\(Int(remainingCount)) / \(Int(total))" : nil
            return QuotaWindow(
                id: "minimax-\(idx)-\(title)",
                title: title,
                remainingFraction: fraction,
                resetAt: resetDate,
                detailText: detail
            )
        }
    }

    // MARK: - OpenAI Admin Costs

    /// Parses `GET https://api.openai.com/v1/organization/costs`
    public static func parseOpenAIAdminCosts(_ data: Data, periodLabel: String = "This Month") throws -> BalanceSummary {
        struct Amount: Decodable {
            let value: FlexibleDouble?
            let currency: String?
        }
        struct CostResult: Decodable {
            let amount: Amount?
        }
        struct Bucket: Decodable {
            let results: [CostResult]?
        }
        struct Response: Decodable {
            let data: [Bucket]?
        }
        let resp = try JSONDecoder().decode(Response.self, from: data)
        guard let buckets = resp.data else {
            throw APIBalanceParseError.invalidResponse("Missing data array")
        }
        var total: Double = 0
        var currency = "USD"
        for bucket in buckets {
            for result in bucket.results ?? [] {
                if let val = result.amount?.value?.value {
                    total += val
                }
                if let cur = result.amount?.currency, !cur.isEmpty {
                    currency = cur.uppercased()
                }
            }
        }
        return BalanceSummary(
            primaryAmount: total,
            currency: currency,
            primaryLabel: "\(periodLabel) Spend",
            isSpendOnly: true,
            breakdown: [
                BalanceBreakdownItem(label: "Buckets", value: "\(buckets.count)d")
            ]
        )
    }

    // MARK: - Anthropic Admin Cost Report

    /// Parses `GET https://api.anthropic.com/v1/organizations/cost_report`
    public static func parseAnthropicAdminCosts(_ data: Data, periodLabel: String = "This Month") throws -> BalanceSummary {
        struct CostResult: Decodable {
            let amount: FlexibleDouble?
            let currency: String?
        }
        struct Bucket: Decodable {
            let results: [CostResult]?
        }
        struct Response: Decodable {
            let data: [Bucket]?
        }
        let resp = try JSONDecoder().decode(Response.self, from: data)
        guard let buckets = resp.data else {
            throw APIBalanceParseError.invalidResponse("Missing data array")
        }
        var totalCents: Double = 0
        var currency = "USD"
        for bucket in buckets {
            for result in bucket.results ?? [] {
                if let val = result.amount?.value {
                    // Anthropic cost_report returns decimal cents (e.g. "123.45" cents = $1.2345).
                    totalCents += val
                }
                if let cur = result.currency, !cur.isEmpty {
                    currency = cur.uppercased()
                }
            }
        }
        let usd = totalCents / 100.0
        return BalanceSummary(
            primaryAmount: usd,
            currency: currency,
            primaryLabel: "\(periodLabel) Spend",
            isSpendOnly: true,
            breakdown: [
                BalanceBreakdownItem(label: "Buckets", value: "\(buckets.count)d")
            ]
        )
    }

    // MARK: - Custom Relay (OneAPI / NewAPI / OpenAI-Compatible Billing)

    private static func relayObject(_ data: Data) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIBalanceParseError.invalidResponse("expected a JSON object")
        }
        guard object["success"] as? Bool != false, object["error"] == nil || object["error"] is NSNull else {
            throw APIBalanceParseError.apiError("Relay refused the request. Check credentials and user ID.")
        }
        return object
    }

    private static func number(_ value: Any?) -> Double? {
        let result: Double?
        if let text = value as? String { result = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        else if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { result = n.doubleValue }
        else { return nil }
        return result?.isFinite == true ? result : nil
    }

    public static func parseOneAPIUserSelf(_ data: Data, quotaPerDollar: Double = 500_000.0) throws -> BalanceSummary {
        guard let user = try relayObject(data)["data"] as? [String: Any], let quota = number(user["quota"]) else {
            throw APIBalanceParseError.invalidResponse("missing data.quota")
        }
        let amount = quota / quotaPerDollar
        let used = number(user["used_quota"]).map { $0 / quotaPerDollar }
        var breakdown: [BalanceBreakdownItem] = []
        if let used { breakdown.append(.init(label: "Used", value: UsageFormatters.formatCurrency(amount: used, currency: "USD"))) }
        if let name = user["username"] as? String, !name.isEmpty { breakdown.append(.init(label: "User", value: name)) }
        return BalanceSummary(primaryAmount: amount, currency: "USD", primaryLabel: "Remaining",
                              totalLimit: used.map { amount + $0 }, usedAmount: used, breakdown: breakdown)
    }

    public static func parseOneAPITokenUsage(_ data: Data, quotaPerDollar: Double = 500_000.0) throws -> BalanceSummary {
        let root = try relayObject(data)
        guard let token = root["data"] as? [String: Any] else {
            throw APIBalanceParseError.invalidResponse("missing token data")
        }
        // A panel may expose only the account wallet, even without an unlimited_quota flag.
        let unlimited = token["unlimited_quota"] as? Bool == true ||
            ["1", "true"].contains((token["unlimited_quota"] as? String)?.lowercased() ?? "")
        if unlimited || number(token["total_available"]) == nil {
            let account = token["user_quota"] as? [String: Any]
            let wallet = number(account?["total_available"])
            let plan = number(account?["subscription_available"])
            if wallet != nil || plan != nil {
                return BalanceSummary(primaryAmount: ((wallet ?? 0) + (plan ?? 0)) / quotaPerDollar, currency: "USD")
            }
            if unlimited { throw APIBalanceParseError.unlimited }
        }
        return try credits(token, scale: quotaPerDollar)
    }

    private static func credits(_ values: [String: Any], scale: Double) throws -> BalanceSummary {
        let granted = number(values["total_granted"])
        let used = number(values["total_used"])
        let difference = granted.flatMap { limit in used.map { limit - $0 } }
        guard let available = number(values["total_available"]) ?? difference else {
            throw APIBalanceParseError.invalidResponse("missing total_available or granted/used")
        }
        if (granted ?? available) / scale >= 100_000_000 { throw APIBalanceParseError.unlimited }
        let limit = granted.map { $0 / scale }
        let spent = used.map { $0 / scale }
        var breakdown: [BalanceBreakdownItem] = []
        if let limit { breakdown.append(.init(label: "Granted", value: UsageFormatters.formatCurrency(amount: limit, currency: "USD"))) }
        if let spent { breakdown.append(.init(label: "Used", value: UsageFormatters.formatCurrency(amount: spent, currency: "USD"))) }
        return BalanceSummary(primaryAmount: available / scale, currency: "USD", primaryLabel: "Available",
                              totalLimit: limit, usedAmount: spent, breakdown: breakdown)
    }

    static func parseCreditGrants(_ data: Data) throws -> BalanceSummary {
        try credits(relayObject(data), scale: 1)
    }

    static func parseRelayUsage(_ data: Data) throws -> BalanceSummary {
        let root = try relayObject(data)
        guard root["subscription"] == nil || root["subscription"] is NSNull,
              root["mode"] as? String != "subscription", let amount = number(root["remaining"]) else {
            throw APIBalanceParseError.invalidResponse("missing wallet remaining")
        }
        return BalanceSummary(primaryAmount: amount, currency: "USD")
    }

    static func billingLimit(_ data: Data) throws -> Double {
        let sub = try relayObject(data)
        guard let limit = number(sub["hard_limit_usd"]) ?? number(sub["system_hard_limit_usd"]) else {
            throw APIBalanceParseError.invalidResponse("missing hard_limit_usd")
        }
        // NewAPI uses a synthetic $100M hard limit for keys without a spending cap.
        guard limit >= 0, limit < 100_000_000 else { throw APIBalanceParseError.unlimited }
        return limit
    }

    public static func parseOpenAICompatibleBilling(subscriptionData: Data, usageData: Data?) throws -> BalanceSummary {
        try billing(limit: billingLimit(subscriptionData), usageData: usageData)
    }

    static func billing(limit: Double, usageData: Data?) throws -> BalanceSummary {
        guard let usageData, let cents = try number(relayObject(usageData)["total_usage"]) else {
            throw APIBalanceParseError.invalidResponse("missing total_usage")
        }
        let used = cents / 100
        return BalanceSummary(primaryAmount: max(0, limit - used), currency: "USD", primaryLabel: "Remaining",
                              totalLimit: limit, usedAmount: used, breakdown: [
            .init(label: "Limit", value: UsageFormatters.formatCurrency(amount: limit, currency: "USD")),
            .init(label: "Used", value: UsageFormatters.formatCurrency(amount: used, currency: "USD"))
        ])
    }
}

/// Decodes JSON numbers that may be encoded as either String or Double/Int.
public struct FlexibleDouble: Decodable, Sendable {
    public let value: Double

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let doubleVal = try? container.decode(Double.self) {
            self.value = doubleVal
            return
        }
        if let strVal = try? container.decode(String.self),
           let parsed = Double(strVal.trimmingCharacters(in: .whitespacesAndNewlines))
        {
            self.value = parsed
            return
        }
        throw DecodingError.typeMismatch(
            Double.self,
            DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Expected Double or numeric String")
        )
    }
}
