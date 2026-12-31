import Foundation

/// An explicit read-only override. Never probe preset endpoints when one is configured.
public struct BalanceQuery: Codable, Equatable, Sendable {
    public struct Header: Codable, Equatable, Sendable, Identifiable {
        public let id: UUID
        public var name: String
        public var value: String

        public init(name: String = "", value: String = "") {
            id = UUID()
            self.name = name
            self.value = value
        }
    }

    public var endpoint = "/api/user/self"
    public var keyHeader = ""
    public var headers: [Header] = []
    public var field = "data.quota"
    public var divisor = "500000"
    public var currency = "USD"

    public init() {}

    private var components: [String] {
        let path = field.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(path.hasPrefix("$.") ? path.dropFirst(2) : path[...]).components(separatedBy: ".")
    }

    private func scale() throws -> Double {
        guard let value = Double(divisor), value.isFinite, value > 0 else {
            throw APIBalanceParseError.apiError("Divisor must be a positive number.")
        }
        guard !components.contains("") else { throw APIBalanceParseError.apiError("Enter a dot-separated JSON path.") }
        return value
    }

    public func request(for account: APIAccountConfig) throws -> URLRequest {
        _ = try scale()
        let path = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        let absolute = URLComponents(string: path)?.scheme != nil
        let base = account.effectiveBaseURL
        guard !path.isEmpty, !path.hasPrefix("//"), !path.contains("\\"),
              absolute || account.validBaseURL,
              let url = URL(string: absolute ? path : base + (path.hasPrefix("/") ? "" : "/") + path),
              let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil, url.fragment == nil,
              url.scheme?.lowercased() == "https" || (url.scheme?.lowercased() == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host))
        else { throw APIBalanceParseError.apiError("Use an HTTPS URL or a path under a valid Base URL.") }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var reserved: Set<String> = ["host", "cookie", "content-length", "transfer-encoding", "connection", "proxy-authorization", "upgrade", "x-http-method-override"]
        func set(_ name: String, _ value: String) throws {
            let name = name.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }),
                  reserved.insert(name.lowercased()).inserted, !value.isEmpty,
                  value.utf8.allSatisfy({ (32...126).contains($0) }) else {
                throw APIBalanceParseError.apiError("Check header names, duplicates and values. Use one line per value.")
            }
            request.setValue(value, forHTTPHeaderField: name)
        }
        let key = account.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw APIBalanceParseError.apiError("Enter an API key.") }
        if keyHeader.isEmpty { try set("Authorization", account.isBalanceCredential ? key : "Bearer \(key)") }
        else { try set(keyHeader, key) }
        for header in headers { try set(header.name, header.value) }
        return request
    }

    func parse(_ data: Data, status: Int) throws -> BalanceSummary {
        guard data.count <= 1_048_576 else { throw APIBalanceParseError.apiError("Response exceeds 1 MiB.") }
        guard let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            throw APIBalanceParseError.apiError("HTTP \(status) · Not JSON (\(data.count) bytes).")
        }
        func failure(_ reason: String) -> APIBalanceParseError {
            .apiError("HTTP \(status) · \(reason) · \(Self.shape(json, depth: 0).prefix(200))")
        }
        guard (200...299).contains(status) else {
            throw failure([401, 403].contains(status) ? "Check credentials and headers" : "Request failed")
        }
        let divisor = try scale()
        var current = json
        for key in components {
            if let object = current as? [String: Any], let child = object[key] { current = child }
            else if let array = current as? [Any], let index = Int(key), array.indices.contains(index) { current = array[index] }
            else { throw failure("Field not found") }
        }
        let number: Double?
        if let text = current as? String { number = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        else if let n = current as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { number = n.doubleValue }
        else { number = nil }
        guard let number, (number / divisor).isFinite else { throw failure("Expected a finite number") }
        return BalanceSummary(primaryAmount: number / divisor, currency: currency)
    }

    // Never echo body values or arbitrary keys (some APIs index accounts by token).
    private static let publicFields: Set<String> = ["data", "quota", "balance", "balance_infos", "total_balance", "total_available", "remaining", "usage", "available", "error", "message", "code", "result", "credits", "amount", "success"]
    private static func shape(_ value: Any, depth: Int) -> String {
        guard depth < 4 else { return "…" }
        if let map = value as? [String: Any] {
            let keys = publicFields.filter { map[$0] != nil }.sorted().prefix(6)
            var parts = keys.compactMap { key in map[key].map { key + ": " + shape($0, depth: depth + 1) } }
            if keys.count < map.count { parts.append("…") }
            return "{" + parts.joined(separator: ", ") + "}"
        }
        if let list = value as? [Any] { return "[" + (list.first.map { shape($0, depth: depth + 1) } ?? "") + "]" }
        return value is String ? "string" : value is NSNull ? "null" : "scalar"
    }
}
