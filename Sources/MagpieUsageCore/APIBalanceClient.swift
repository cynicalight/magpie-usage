import Foundation

// URLSession can forward custom API-key headers across redirects.
private final class ProviderTrust: NSObject, URLSessionTaskDelegate {
    let origin: URL?
    init(origin: URL?) { self.origin = origin }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard let origin, origin.scheme?.lowercased() == "https",
              space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              space.host.lowercased() == origin.host?.lowercased(), space.port == (origin.port ?? 443),
              let trust = space.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Pure read-only HTTP client for API key balance & spend queries.
public struct APIBalanceClient: Sendable {
    private let session: URLSession

    public init() { session = Self.verified }

    private static let verified = makeSession(origin: nil)

    private init(session: URLSession) { self.session = session }

    private static func makeSession(origin: URL?) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 20
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration: config, delegate: ProviderTrust(origin: origin), delegateQueue: nil)
    }

    // Never pool connections authenticated with an exception with verified requests.
    private func scoped<T: Sendable>(_ account: APIAccountConfig,
                                    _ run: (Self) async throws -> T) async rethrows -> T {
        guard account.insecureSkipVerify == true, account.validBaseURL,
              let origin = URL(string: account.effectiveBaseURL) else { return try await run(self) }
        let isolated = Self.makeSession(origin: origin)
        defer { isolated.invalidateAndCancel() }
        return try await run(Self(session: isolated))
    }

    public func fetch(account: APIAccountConfig) async -> ProviderSnapshot {
        await scoped(account) { await $0.balance(account: account) }
    }

    private func balance(account: APIAccountConfig) async -> ProviderSnapshot {
        let key = account.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return ProviderSnapshot(
                id: account.id,
                kind: account.kind,
                displayName: account.effectiveDisplayName,
                badgeText: "API Key",
                status: .unavailable(reason: "API key is empty. Add it in Settings.", actionHint: nil)
            )
        }

        let base = account.apiRoot
        guard account.balanceQuery != nil || account.validBaseURL else {
            return ProviderSnapshot(
                id: account.id,
                kind: account.kind,
                displayName: account.effectiveDisplayName,
                badgeText: "API Key",
                status: .error(message: "Invalid base URL. Use https:// (or http://localhost).")
            )
        }

        do {
            if let query = account.balanceQuery {
                let request = try query.request(for: account)
                let (data, http) = try await read(request, limit: 1_048_576)
                let balance = try query.parse(data, status: http.statusCode)
                return makeBalanceSnapshot(account: account, badge: "Balance", host: request.url?.absoluteString ?? base, balance: balance)
            }
            switch account.kind {
            case .openRouter:
                return try await fetchOpenRouter(account: account, base: base, key: key)
            case .deepSeek:
                return try await fetchDeepSeek(account: account, base: base, key: key)
            case .siliconFlow:
                return try await fetchSiliconFlow(account: account, base: base, key: key)
            case .moonshot:
                return try await fetchMoonshot(account: account, base: base, key: key)
            case .miniMax:
                return try await fetchMiniMax(account: account, base: base, key: key)
            case .openAIAdmin:
                return try await fetchOpenAIAdmin(account: account, base: base, key: key)
            case .anthropicAdmin:
                return try await fetchAnthropicAdmin(account: account, base: base, key: key)
            case .customRelay:
                return try await fetchCustomRelay(account: account, base: base, key: key)
            default:
                return ProviderSnapshot(
                    id: account.id,
                    kind: account.kind,
                    displayName: account.effectiveDisplayName,
                    status: .error(message: "Unsupported API balance provider.")
                )
            }
        } catch {
            return ProviderSnapshot(
                id: account.id,
                kind: account.kind,
                displayName: account.effectiveDisplayName,
                badgeText: "API",
                sourceLabel: URL(string: base)?.host,
                status: .error(message: Self.reason(error))
            )
        }
    }

    // MARK: - Provider Fetchers

    private func fetchOpenRouter(account: APIAccountConfig, base: String, key: String) async throws -> ProviderSnapshot {
        do {
            let data = try await get(urlString: "\(base)/api/v1/credits", bearer: key)
            let summary = try APIBalanceParsers.parseOpenRouterCredits(data)
            return makeBalanceSnapshot(account: account, badge: "Credits", host: base, balance: summary)
        } catch APIBalanceParseError.http(let status) where status == 401 || status == 403 {
            throw APIBalanceParseError.http(status)
        } catch {
            let keyData = try await get(urlString: "\(base)/api/v1/auth/key", bearer: key)
            let summary = try APIBalanceParsers.parseOpenRouterAuthKey(keyData)
            return makeBalanceSnapshot(account: account, badge: "Key", host: base, balance: summary)
        }
    }

    private func fetchDeepSeek(account: APIAccountConfig, base: String, key: String) async throws -> ProviderSnapshot {
        let data = try await get(urlString: "\(base)/user/balance", bearer: key)
        let summary = try APIBalanceParsers.parseDeepSeekBalance(data)
        return makeBalanceSnapshot(account: account, badge: "Prepaid", host: base, balance: summary)
    }

    private func fetchSiliconFlow(account: APIAccountConfig, base: String, key: String) async throws -> ProviderSnapshot {
        let data = try await get(urlString: "\(base)/v1/user/info", bearer: key)
        let currency = base.lowercased().contains(".com") ? "USD" : "CNY"
        let summary = try APIBalanceParsers.parseSiliconFlowUserInfo(data, currency: currency)
        return makeBalanceSnapshot(account: account, badge: currency, host: base, balance: summary)
    }

    private func fetchMoonshot(account: APIAccountConfig, base: String, key: String) async throws -> ProviderSnapshot {
        let data = try await get(urlString: "\(base)/v1/users/me/balance", bearer: key)
        let currency = base.lowercased().contains(".ai") ? "USD" : "CNY"
        let summary = try APIBalanceParsers.parseMoonshotBalance(data, currency: currency)
        return makeBalanceSnapshot(account: account, badge: currency, host: base, balance: summary)
    }

    private func fetchMiniMax(account: APIAccountConfig, base: String, key: String) async throws -> ProviderSnapshot {
        let data = try await get(urlString: "\(base)/v1/api/openplatform/coding_plan/remains", bearer: key)
        let windows = try APIBalanceParsers.parseMiniMaxRemains(data)
        return ProviderSnapshot(
            id: account.id,
            kind: account.kind,
            displayName: account.effectiveDisplayName,
            badgeText: "Coding Plan",
            sourceLabel: URL(string: base)?.host,
            status: .ready,
            windows: windows,
            updatedAt: Date()
        )
    }

    private func fetchOpenAIAdmin(account: APIAccountConfig, base: String, key: String) async throws -> ProviderSnapshot {
        let startOfMonth = Self.startOfCurrentMonthUTC()
        let startTs = Int(startOfMonth.timeIntervalSince1970)
        let url = "\(base)/v1/organization/costs?start_time=\(startTs)&bucket_width=1d&limit=31"
        let data = try await get(urlString: url, bearer: key)
        let summary = try APIBalanceParsers.parseOpenAIAdminCosts(data, periodLabel: "This Month")
        return makeBalanceSnapshot(account: account, badge: "Admin API", host: base, balance: summary)
    }

    private func fetchAnthropicAdmin(account: APIAccountConfig, base: String, key: String) async throws -> ProviderSnapshot {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let startISO = formatter.string(from: Self.startOfCurrentMonthUTC())
        let encodedStart = startISO.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? startISO
        let url = "\(base)/v1/organizations/cost_report?starting_at=\(encodedStart)&bucket_width=1d&limit=31"
        let data = try await get(
            urlString: url,
            extraHeaders: [
                "x-api-key": key,
                "anthropic-version": "2023-06-01"
            ]
        )
        let summary = try APIBalanceParsers.parseAnthropicAdminCosts(data, periodLabel: "This Month")
        return makeBalanceSnapshot(account: account, badge: "Admin API", host: base, balance: summary)
    }

    private func fetchCustomRelay(account: APIAccountConfig, base: String, key: String) async throws -> ProviderSnapshot {
        let userID = account.userID.trimmingCharacters(in: .whitespacesAndNewlines)

        let format = account.relayFormat ?? .automatic
        var probes: [String] = []
        if format == .automatic {
            guard account.noBalanceProbe != true else {
                throw APIBalanceParseError.apiError("Automatic balance checks are off. Select a balance format.")
            }
            if !userID.isEmpty { probes.append(RelayFormat.user.defaultPath) }
            probes += ["/v1/usage", RelayFormat.token.defaultPath, RelayFormat.billing.defaultPath, "/dashboard/billing/credit_grants"]
            if userID.isEmpty { probes.append(RelayFormat.user.defaultPath) }
        } else {
            probes = [format.defaultPath]
        }
        var failures: [String] = []
        for probe in probes {
            try Task.checkCancellation()
            guard let url = format == .automatic ? base + probe : account.relayEndpoint(format) else {
                throw APIBalanceParseError.invalidResponse("Invalid relay balance path")
            }
            var path = probe
            do {
                let summary: BalanceSummary
                switch probe {
                case RelayFormat.user.defaultPath:
                    let headers = userID.isEmpty ? [:] : ["New-Api-User": userID, "Rix-Api-User": userID]
                    let data = try await get(urlString: url, bearer: key, extraHeaders: headers)
                    summary = try APIBalanceParsers.parseOneAPIUserSelf(data)
                case RelayFormat.token.defaultPath:
                    summary = try APIBalanceParsers.parseOneAPITokenUsage(await get(urlString: url, bearer: key))
                case "/v1/usage":
                    summary = try APIBalanceParsers.parseRelayUsage(await get(urlString: url, bearer: key))
                case "/dashboard/billing/credit_grants":
                    summary = try APIBalanceParsers.parseCreditGrants(await get(urlString: url, bearer: key))
                default:
                    path += "/subscription"
                    let limit = try APIBalanceParsers.billingLimit(await get(urlString: url + "/subscription", bearer: key))
                    path = probe + "/usage"
                    let day = Date.ISO8601FormatStyle().year().month().day()
                    let start = Self.startOfCurrentMonthUTC().formatted(day)
                    let end = Date().addingTimeInterval(86_400).formatted(day)
                    let data = try await get(urlString: "\(url)/usage?start_date=\(start)&end_date=\(end)", bearer: key)
                    summary = try APIBalanceParsers.billing(limit: limit, usageData: data)
                }
                return makeBalanceSnapshot(account: account, badge: "Relay", host: base, balance: summary)
            } catch let error as APIBalanceParseError {
                failures.append("\(path): \(error.localizedDescription)")
            }
        }
        let prefix = format == .automatic ? "No matching balance endpoint. " : ""
        throw APIBalanceParseError.apiError(prefix + failures.joined(separator: " · "))
    }

    // MARK: - Helpers

    private func makeBalanceSnapshot(
        account: APIAccountConfig,
        badge: String,
        host: String,
        balance: BalanceSummary
    ) -> ProviderSnapshot {
        ProviderSnapshot(
            id: account.id,
            kind: account.kind,
            displayName: account.effectiveDisplayName,
            badgeText: badge,
            sourceLabel: URL(string: host)?.host,
            status: .ready,
            balance: balance,
            updatedAt: Date()
        )
    }

    private func get(
        urlString: String,
        bearer: String? = nil,
        extraHeaders: [String: String] = [:]
    ) async throws -> Data {
        guard let url = URL(string: urlString) else {
            throw APIBalanceParseError.invalidResponse("Malformed URL")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearer {
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        }
        for (header, value) in extraHeaders {
            request.setValue(value, forHTTPHeaderField: header)
        }

        let (data, http) = try await read(request, limit: 4_194_304)
        guard (200...299).contains(http.statusCode) else {
            throw APIBalanceParseError.http(http.statusCode)
        }
        return data
    }

    func iconData(at url: URL, account: APIAccountConfig) async throws -> Data {
        try await scoped(account) { client in
            let (data, http) = try await client.read(URLRequest(url: url), limit: 4_194_304)
            guard (200...299).contains(http.statusCode) else { throw APIBalanceParseError.http(http.statusCode) }
            return data
        }
    }

    private func read(_ request: URLRequest, limit: Int) async throws -> (Data, HTTPURLResponse) {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIBalanceParseError.apiError("Non-HTTP response") }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else {
                bytes.task.cancel()
                throw APIBalanceParseError.apiError("Response exceeds \(limit / 1_048_576) MiB.")
            }
            data.append(byte)
        }
        return (data, http)
    }

    package static func reason(_ error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
                 .serverCertificateNotYetValid, .secureConnectionFailed:
                return "TLS certificate or handshake failed (\(urlError.errorCode)). Check the certificate and server name."
            case .timedOut: return "The server timed out."
            case .cannotFindHost: return "Cannot resolve the server hostname."
            default: return "Network error (\(urlError.errorCode)). Check the address and connection."
            }
        }
        if error is DecodingError { return "Unexpected response. Check the endpoint and JSON format." }
        return error.localizedDescription
    }

    package func models(account: APIAccountConfig) async throws -> [String] {
        let key = account.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard account.validBaseURL, !key.isEmpty, !account.isBalanceCredential else {
            throw APIBalanceParseError.apiError("Enter an API key and valid Base URL.")
        }
        return try await scoped(account) { client in
            let url = account.apiRoot + "/v1/models"
            let data: Data
            if account.kind == .openRouter && URL(string: url)?.host == "openrouter.ai" && URL(string: account.apiRoot)?.path.isEmpty == true {
                data = try await client.get(urlString: account.apiRoot + "/api/v1/models", bearer: key)
            } else if account.kind == .anthropicAdmin {
                data = try await client.get(urlString: url, extraHeaders: ["x-api-key": key, "anthropic-version": "2023-06-01"])
            } else if URL(string: url)?.host == "generativelanguage.googleapis.com" {
                data = try await client.get(urlString: url, extraHeaders: ["x-goog-api-key": key])
            } else {
                data = try await client.get(urlString: url, bearer: key)
            }
            return try Self.modelIDs(data)
        }
    }

    static func modelIDs(_ data: Data) throws -> [String] {
        let json = try JSONSerialization.jsonObject(with: data)
        let root = json as? [String: Any]
        guard let entries = (root?["data"] ?? root?["models"] ?? json) as? [Any] else {
            throw APIBalanceParseError.invalidResponse("expected a model list at data or models")
        }
        var seen = Set<String>()
        let ids = entries.compactMap { value -> String? in
            let row = value as? [String: Any]
            let raw = value as? String ?? row?["id"] as? String ?? row?["name"] as? String
            guard var id = raw?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
            if root?["models"] != nil && id.hasPrefix("models/") { id.removeFirst(7) }
            return !id.isEmpty && seen.insert(id).inserted ? id : nil
        }
        guard entries.isEmpty || !ids.isEmpty else { throw APIBalanceParseError.invalidResponse("no model IDs") }
        return ids
    }

    private static func startOfCurrentMonthUTC() -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let comps = calendar.dateComponents([.year, .month], from: Date())
        return calendar.date(from: comps) ?? Date()
    }
}
