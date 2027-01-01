import Foundation

/// Keep the API's UTC bucket boundaries; don't redistribute spending into local days.
struct OpenAICosts {
    private struct Page: Decodable {
        struct Bucket: Decodable {
            struct Result: Decodable {
                struct Amount: Decodable {
                    let currency: String?
                    let value: Decimal

                    init(from decoder: Decoder) throws {
                        let fields = try decoder.container(keyedBy: CodingKeys.self)
                        currency = try fields.decodeIfPresent(String.self, forKey: .currency)
                        if let text = try? fields.decode(String.self, forKey: .value) {
                            guard text.wholeMatch(of: #/-?[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?/#) != nil,
                                  let parsed = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) else {
                                throw APIBalanceParseError.invalidResponse("Invalid cost amount")
                            }
                            value = parsed
                        } else {
                            value = try fields.decode(Decimal.self, forKey: .value)
                        }
                    }

                    private enum CodingKeys: String, CodingKey { case currency, value }
                }
                let amount: Amount
            }
            let start_time: Int?
            let results: [Result]
        }
        let data: [Bucket]
        let has_more: Bool?
        let next_page: String?
    }

    private var total: Decimal = 0
    private var currency: String?
    private var daily: [Int: Decimal] = [:]
    private var cursors: Set<String> = []

    mutating func append(_ data: Data) throws -> String? {
        let page = try JSONDecoder().decode(Page.self, from: data)
        for bucket in page.data {
            var subtotal: Decimal = 0
            for result in bucket.results {
                let code = result.amount.currency?.uppercased() ?? "USD"
                guard currency == nil || currency == code else {
                    throw APIBalanceParseError.invalidResponse("Mixed currencies in cost report")
                }
                currency = code
                subtotal += result.amount.value
            }
            total += subtotal
            if let start = bucket.start_time {
                daily[start / 86400, default: 0] += subtotal
            }
        }
        guard page.has_more == true else { return nil }
        guard let cursor = page.next_page, !cursor.isEmpty, cursors.count < 31, cursors.insert(cursor).inserted else {
            throw APIBalanceParseError.invalidResponse("Incomplete organization cost report")
        }
        return cursor
    }

    func summary(label: String) -> BalanceSummary {
        var balance = BalanceSummary(primaryAmount: NSDecimalNumber(decimal: total).doubleValue,
                                     currency: currency ?? "USD", primaryLabel: label, isSpendOnly: true)
        if !daily.isEmpty {
            balance.dailySpend = daily.sorted { $0.key < $1.key }.map { day, amount in
                .init(date: Date(timeIntervalSince1970: Double(day) * 86400), amount: NSDecimalNumber(decimal: amount).doubleValue)
            }
        }
        return balance
    }

    static func fetch(base: String, now: Date = .now, read: (String) async throws -> Data) async throws -> BalanceSummary {
        let start = Int(now.timeIntervalSince1970) - 30 * 86400
        let url = "\(base)/v1/organization/costs?start_time=\(start)&limit=31"
        var report = OpenAICosts()
        var cursor: String?
        repeat {
            try Task.checkCancellation()
            var request = url
            if let cursor {
                guard let escaped = cursor.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else {
                    throw APIBalanceParseError.invalidResponse("Invalid cost report cursor")
                }
                request += "&page=" + escaped
            }
            let data = try await read(request)
            cursor = try report.append(data)
        } while cursor != nil
        return report.summary(label: "30d spend")
    }
}
