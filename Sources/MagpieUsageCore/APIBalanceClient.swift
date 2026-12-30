import Foundation

// URLSession can forward custom API-key headers across redirects.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Pure read-only HTTP client for API key balance & spend queries.
public struct APIBalanceClient: Sendable {
    private let session: URLSession

    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 20
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        self.session = URLSession(configuration: config)
    }

    public func fetch(account: APIAccountConfig) async -> ProviderSnapshot {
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

        let base = account.effectiveBaseURL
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
                let (bytes, response) = try await session.bytes(for: request, delegate: NoRedirects())
                guard let http = response as? HTTPURLResponse else { throw APIBalanceParseError.apiError("Non-HTTP response") }
                var data = Data()
                for try await byte in bytes {
                    guard data.count < 1_048_576 else {
                        bytes.task.cancel()
                        throw APIBalanceParseError.apiError("Response exceeds 1 MiB.")
                    }
                    data.append(byte)
                }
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
                status: .error(message: account.balanceQuery == nil || error is APIBalanceParseError
                    ? error.localizedDescription : "Network error (\((error as NSError).code)). Check the URL and connection.")
            )
        }
    }

    // MARK: - Provider Fetchers

    private func fetchOpenRouter(account: APIAccountConfig, base: String, key: String) async throws -> ProviderSnapshot {
        do {
            let data = try await get(urlString: "\(base)/api/v1/credits", bearer: key)
            let summary = try APIBalanceParsers.parseOpenRouterCredits(data)
            return makeBalanceSnapshot(account: account, badge: "Credits", host: base, balance: summary)
        } catch APIBalanceParseError.unauthorized {
            throw APIBalanceParseError.unauthorized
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
        func endpoint(_ kind: RelayFormat) throws -> String {
            guard let path = account.relayEndpoint(kind) else {
                throw APIBalanceParseError.invalidResponse("Invalid relay balance path")
            }
            return path
        }

        // An explicit choice must never silently fall through to a different protocol.
        if format == .user || (format == .automatic && !userID.isEmpty) {
            do {
                let headers = userID.isEmpty ? [:] : ["New-Api-User": userID, "Rix-Api-User": userID]
                let data = try await get(urlString: endpoint(.user), bearer: key, extraHeaders: headers)
                let summary = try APIBalanceParsers.parseOneAPIUserSelf(data)
                return makeBalanceSnapshot(account: account, badge: "NewAPI", host: base, balance: summary)
            } catch where format == .automatic && !Task.isCancelled {
                // Older relays only expose token usage.
            }
        }
        if format == .token || format == .automatic {
            do {
                let data = try await get(urlString: endpoint(.token), bearer: key)
                let summary = try APIBalanceParsers.parseOneAPITokenUsage(data)
                return makeBalanceSnapshot(account: account, badge: "OneAPI", host: base, balance: summary)
            } catch where format == .automatic && !Task.isCancelled {
                // OpenAI-compatible relays expose a pair of billing endpoints.
            }
        }

        let billing = try endpoint(.billing)
        let subData = try await get(urlString: "\(billing)/subscription", bearer: key)
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(identifier: "UTC")
        df.dateFormat = "yyyy-MM-dd"
        let startStr = df.string(from: Self.startOfCurrentMonthUTC())
        let endStr = df.string(from: Date().addingTimeInterval(86_400))
        let usageData = try? await get(
            urlString: "\(billing)/usage?start_date=\(startStr)&end_date=\(endStr)",
            bearer: key
        )
        let summary = try APIBalanceParsers.parseOpenAICompatibleBilling(
            subscriptionData: subData,
            usageData: usageData
        )
        return makeBalanceSnapshot(account: account, badge: "Relay", host: base, balance: summary)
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

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw APIBalanceParseError.invalidResponse("Non-HTTP response")
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw APIBalanceParseError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            throw APIBalanceParseError.apiError("HTTP \(http.statusCode)")
        }
        return data
    }

    private static func startOfCurrentMonthUTC() -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let comps = calendar.dateComponents([.year, .month], from: Date())
        return calendar.date(from: comps) ?? Date()
    }
}
