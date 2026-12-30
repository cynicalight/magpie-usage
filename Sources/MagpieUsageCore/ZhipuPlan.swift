import Foundation

/// GLM Coding Plan: both console endpoints use the bare API key, not Bearer.
struct ZhipuPlan {
    let level: String
    let windows: [QuotaWindow]

    static func origin(for account: APIAccountConfig) -> String? {
        guard account.kind == .customRelay, (account.relayFormat ?? .automatic) == .automatic,
              let base = URL(string: account.effectiveBaseURL), base.scheme == "https", base.port == nil || base.port == 443,
              let host = base.host?.lowercased(), ["open.bigmodel.cn", "api.z.ai"].contains(host) else { return nil }
        return "https://" + host
    }

    static func parse(_ data: Data) throws -> Self {
        struct Response: Decodable {
            struct Plan: Decodable {
                struct Limit: Decodable {
                    let type: String?
                    let unit: Int
                    let number: Int?
                    let percentage, nextResetTime: FlexibleDouble?
                }
                let level: String?
                let limits: [Limit]
            }
            let success: Bool?
            let code: FlexibleDouble?
            let data: Plan?
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard response.success != false, let plan = response.data else {
            let code = response.code?.value ?? 0
            if (1000...1005).contains(code) || code == 401 { throw APIBalanceParseError.http(401) }
            if (1302...1399).contains(code) { throw APIBalanceParseError.http(429) }
            throw APIBalanceParseError.apiError("GLM Coding Plan unavailable (code \(code.formatted())).")
        }
        var windows: [QuotaWindow] = []
        for limit in plan.limits where limit.type?.uppercased() != "TIME_LIMIT" {
            let title: String, span: TimeInterval
            switch limit.unit {
            case 3:
                let hours = max(0, limit.number ?? 0)
                title = "\(hours == 0 ? 5 : hours)h"
                span = Double(hours == 0 ? 5 : hours) * 3600
            case 6: title = "7d"; span = 604800
            default: continue
            }
            guard !windows.contains(where: { $0.id == title }), let used = limit.percentage?.value, used.isFinite else { continue }
            let reset = (limit.nextResetTime?.value).flatMap { $0 > 0 && $0.isFinite ? Date(timeIntervalSince1970: $0 / 1000) : nil }
            windows.append(QuotaWindow(id: title, title: title, remainingFraction: 1 - used / 100,
                                       resetAt: reset, windowDurationSeconds: span))
        }
        guard !windows.isEmpty else { throw APIBalanceParseError.apiError("No GLM Coding Plan windows reported.") }
        return Self(level: plan.level ?? "GLM Coding Plan", windows: windows.sorted { ($0.windowDurationSeconds ?? 0) < ($1.windowDurationSeconds ?? 0) })
    }

    static func term(_ data: Data) -> String? {
        guard let response = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = response["data"] as? [[String: Any]],
              let item = items.first(where: { ($0["status"] as? String)?.uppercased() == "VALID" }) else { return nil }
        let renew = (item["autoRenew"] as? NSNumber)?.boolValue == true
        let next = item["nextRenewTime"] as? String ?? ""
        let valid = item["valid"] as? String ?? ""
        let date = /\d{4}-\d{2}-\d{2}/
        guard let value = next.firstMatch(of: date)?.output ?? (renew ? nil : valid.matches(of: date).last?.output) else { return nil }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(secondsFromGMT: 28800)
        parser.dateFormat = "yyyy-MM-dd"
        guard let day = parser.date(from: String(value)) else { return nil }
        parser.dateFormat = "MMM d"
        return (renew ? "Renews " : "Expires ") + parser.string(from: day)
    }
}
