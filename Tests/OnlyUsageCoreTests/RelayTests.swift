import XCTest
@testable import OnlyUsageCore

final class RelayTests: XCTestCase {
    func testRelayRoots() {
        for suffix in ["/v1beta", "/v1beta/", "/v1", "/v1/chat/completions", "/v1/responses", "/v1beta/models", "/v1/messages"] {
            let account = APIAccountConfig(kind: .customRelay, baseURL: "https://relay.test:8443/gateway" + suffix)
            XCTAssertEqual(account.relayEndpoint(.token), "https://relay.test:8443/gateway/api/usage/token")
            XCTAssertEqual(account.relayEndpoint(.user), "https://relay.test:8443/gateway/api/user/self")
            XCTAssertEqual(account.relayEndpoint(.billing), "https://relay.test:8443/gateway/v1/dashboard/billing")
        }
    }

    func testNewAPIQuota() throws {
        let limited = try APIBalanceParsers.parseOneAPITokenUsage(Data(#"{"code":200,"data":{"total_available":"500","total_granted":1000,"total_used":500}}"#.utf8))
        XCTAssertEqual(limited.primaryAmount, 0.001)
        XCTAssertEqual(limited.totalLimit, 0.002)
        XCTAssertEqual(limited.usedAmount, 0.001)
        let unlimited = try APIBalanceParsers.parseOneAPITokenUsage(Data(#"{"data":{"total_available":-1200,"unlimited_quota":true,"user_quota":{"total_available":"500000","subscription_available":250000}}}"#.utf8))
        XCTAssertEqual(unlimited.primaryAmount, 1.5)
        let derived = try APIBalanceParsers.parseOneAPITokenUsage(Data(#"{"data":{"total_granted":2000000,"total_used":"1500000"}}"#.utf8))
        XCTAssertEqual(derived.primaryAmount, 1)
        for json in [#"{"data":{}}"#, #"{"success":false,"data":{"total_available":100}}"#, #"{"data":{"unlimited_quota":true,"total_available":0}}"#] {
            XCTAssertThrowsError(try APIBalanceParsers.parseOneAPITokenUsage(Data(json.utf8)))
        }
    }

    func testLegacyBalanceCredentialRemainsRestrictedAfterEditing() throws {
        var account = APIAccountConfig(kind: .customRelay, name: "Work · Balance", apiKey: "fixture", baseURL: "https://relay.test")
        account.relayFormat = .user
        XCTAssertTrue(account.isBalanceCredential)
        var group = try XCTUnwrap(ProviderGroup.grouped([account]).first)
        group.settings.name = "Renamed"
        XCTAssertTrue(try XCTUnwrap(group.accounts.first).isBalanceCredential)
    }

    func testModels() throws {
        XCTAssertEqual(try APIBalanceClient.modelIDs(Data(#"{"data":[{"id":"x"},{"id":" y "},{"id":"x"}]}"#.utf8)), ["x", "y"])
        XCTAssertEqual(try APIBalanceClient.modelIDs(Data(#"{"models":[{"name":"models/foo"}]}"#.utf8)), ["foo"])
        XCTAssertEqual(try APIBalanceClient.modelIDs(Data(#"["a","b"]"#.utf8)), ["a", "b"])
        XCTAssertThrowsError(try APIBalanceClient.modelIDs(Data(#"{"error":{"message":"secret"}}"#.utf8)))
        XCTAssertThrowsError(try APIBalanceClient.modelIDs(Data(#"{"data":[{}]}"#.utf8)))
        XCTAssertTrue(APIBalanceClient.reason(URLError(.serverCertificateUntrusted)).contains("TLS"))
    }

    func testIconDiscovery() throws {
        let site = try XCTUnwrap(URL(string: "https://site.test/welcome"))
        let links = WebsiteIcon.links(in: """
            <link rel="apple-touch-icon" href="/touch.png">
            <link href='assets/brand.svg' rel='shortcut icon'>
            <link rel='icon' href='file:///private.png'>
            <link rel='icon' href='https://other.test/remote.png'>
            """, site: site)
        XCTAssertEqual(links.map(\.absoluteString), ["https://site.test/assets/brand.svg", "https://site.test/touch.png"])
    }

    func testCanonicalRedirectOnlyAddsSlash() throws {
        let base = "https://relay.test/api/usage/token"
        var request = URLRequest(url: try XCTUnwrap(URL(string: base)))
        request.setValue("Bearer fixture", forHTTPHeaderField: "Authorization")
        let target = try XCTUnwrap(URL(string: base + "/"))
        let next = try XCTUnwrap(APIBalanceClient.canonicalRedirect(request, to: target))
        XCTAssertEqual(next.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
        for address in ["https://other.test/api/usage/token/", "http://relay.test/api/usage/token/", "https://relay.test/elsewhere", base + "/?x=y"] {
            XCTAssertNil(APIBalanceClient.canonicalRedirect(request, to: try XCTUnwrap(URL(string: address))))
        }
    }

    func testUnlimitedSentinelAndWallet() throws {
        for limit in [100000000, 100000001] {
            XCTAssertThrowsError(try APIBalanceParsers.parseOpenAICompatibleBilling(
                subscriptionData: Data("{\"hard_limit_usd\":\(limit)}".utf8), usageData: Data(#"{"total_usage":6448}"#.utf8))) {
                XCTAssertEqual($0 as? APIBalanceParseError, .unlimited)
            }
        }
        let wallet = Data(#"{"data":{"user_quota":{"total_available":45270000}}}"#.utf8)
        XCTAssertEqual(try APIBalanceParsers.parseOneAPITokenUsage(wallet).primaryAmount, 90.54)
    }

    func testPlanAndPanelClassification() throws {
        let plan = try ZhipuPlan.parse(Data("""
        {"success":true,"code":200,"data":{"level":"max","limits":[
          {"type":"TOKENS_LIMIT","unit":6,"number":7,"percentage":58,"nextResetTime":1800000000000},
          {"type":"TIME_LIMIT","unit":5,"number":1,"percentage":75},
          {"type":"TOKENS_LIMIT","unit":3,"number":5,"percentage":34,"nextResetTime":1799900000000}
        ]}}
        """.utf8))
        XCTAssertEqual(plan.level, "max")
        XCTAssertEqual(plan.windows.map(\.title), ["5h", "7d"])
        XCTAssertEqual(plan.windows.map(\.windowDurationSeconds), [18000, 604800])
        XCTAssertEqual(plan.windows.map { UsageFormatters.formatPercentage($0.remainingFraction) }, ["66%", "42%"])
        XCTAssertEqual(plan.windows.last?.resetAt, Date(timeIntervalSince1970: 1800000000))
        XCTAssertEqual(ZhipuPlan.term(Data(#"{"data":[{"status":"VALID","valid":"2026-12-03 00:00:00-2027-01-03 00:00:00"}]}"#.utf8)), "Expires Jan 3")
        XCTAssertThrowsError(try ZhipuPlan.parse(Data(#"{"success":false,"code":"1000"}"#.utf8))) {
            XCTAssertEqual($0 as? APIBalanceParseError, .http(401))
        }
        let unavailable = ProviderSnapshot(id: "relay", kind: .customRelay, displayName: "R", status: .unsupported(reason: "404"))
        let failure = ProviderSnapshot(id: "key", kind: .deepSeek, displayName: "D", status: .error(message: "HTTP 401"))
        let quota = ProviderSnapshot(id: "glm", kind: .customRelay, displayName: "GLM", status: .ready, windows: plan.windows)
        let wallet = ProviderSnapshot(id: "pay", kind: .customRelay, displayName: "P", status: .ready, balance: BalanceSummary(primaryAmount: 0, currency: "USD"))
        let visible = [unavailable, failure, quota, wallet].filter(\.showInPanel)
        XCTAssertEqual(visible.map(\.id), ["key", "glm", "pay"])
        XCTAssertEqual(visible.filter { $0.overviewCard(showDepleted: true) != nil }.map(\.id), ["glm", "pay"])
        XCTAssertNil(wallet.overviewCard(showDepleted: false))
        XCTAssertEqual(quota.overviewCard(showDepleted: false), .quota)
        let history = UsageHistoryStore(fileURL: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let series = history.queryPacingSeries(snapshots: visible, now: Date(timeIntervalSince1970: 1799890000))
        XCTAssertEqual(series.map { Int($0.currentUsedPercent.rounded()) }, [34, 58])
        XCTAssertEqual(series.map { $0.points.count }, [2, 2])
    }

    func testOverviewExcludesFailuresAndUnknownOrDisabledQuota() {
        let unknown = QuotaWindow(id: "unknown", title: "Unknown", remainingFraction: nil)
        let disabled = QuotaWindow(id: "off", title: "Off", remainingFraction: 1, disabled: true)
        let empty = QuotaWindow(id: "empty", title: "Empty", remainingFraction: 0)
        for status: ProviderStatus in [.idle, .loading, .error(message: "HTTP 403"), .unavailable(reason: "Offline", actionHint: nil)] {
            let item = ProviderSnapshot(id: "test", kind: .codex, displayName: "Codex", status: status, windows: [empty])
            XCTAssertNil(item.overviewCard(showDepleted: true))
            XCTAssertTrue(item.showInPanel)
        }
        let unknownOnly = ProviderSnapshot(id: "unknown", kind: .codex, displayName: "Codex", status: .ready, windows: [unknown, disabled])
        XCTAssertNil(unknownOnly.overviewCard(showDepleted: true))
        let item = ProviderSnapshot(id: "empty", kind: .codex, displayName: "Codex", status: .ready, windows: [unknown, disabled, empty])
        XCTAssertEqual(item.overviewWindows(selectedIDs: nil).map(\.id), ["empty"])
        XCTAssertEqual(item.overviewCard(showDepleted: true), .quota)
        XCTAssertNil(item.overviewCard(showDepleted: false))
    }

    @MainActor func testIconAndModelPersistence() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ConfigStore(fileURL: dir.appendingPathComponent("config.json"))
        var account = APIAccountConfig(kind: .customRelay, name: "Mediocre", baseURL: "https://relay.test/v1beta")
        XCTAssertNil(account.insecureSkipVerify)
        let (letter, _) = try await ProviderIcon.create(.letter(account.name), account: account, store: store)
        account.icon = letter
        account.insecureSkipVerify = true
        account.modelIDs = ["model-1", "model-2"]
        try store.save(AppConfig(apiAccounts: [account]))
        let saved = try XCTUnwrap(store.load().apiAccounts.first)
        XCTAssertEqual(saved, account)
        XCTAssertEqual(saved.icon?.load(from: store)?.width, 128)
        let files = try FileManager.default.contentsOfDirectory(at: dir.appending(path: "icons"), includingPropertiesForKeys: nil)
        let url = try XCTUnwrap(files.first)
        let (picture, _) = try await ProviderIcon.create(.picture(url), account: account, store: store)
        try FileManager.default.removeItem(at: url)
        XCTAssertNil(letter.load(from: store))
        account.icon = picture
        try store.save(AppConfig(apiAccounts: [account]))
        XCTAssertEqual(store.load().apiAccounts.first?.icon?.load(from: store)?.height, 128)
    }

    func testRelayBillingUnits() throws {
        XCTAssertEqual(try APIBalanceParsers.parseCreditGrants(Data(#"{"total_available":12000}"#.utf8)).primaryAmount, 12000)
        XCTAssertEqual(try APIBalanceParsers.parseRelayUsage(Data(#"{"remaining":"4.25"}"#.utf8)).primaryAmount, 4.25)
        XCTAssertThrowsError(try APIBalanceParsers.parseRelayUsage(Data(#"{"remaining":0,"mode":"subscription"}"#.utf8)))
        let user = try APIBalanceParsers.parseOneAPIUserSelf(Data(#"{"data":{"quota":"125000","used_quota":500000}}"#.utf8))
        XCTAssertEqual(user.primaryAmount, 0.25)
        XCTAssertEqual(user.usedAmount, 1)
        let sub = Data(#"{"hard_limit_usd":"25"}"#.utf8)
        let bill = try APIBalanceParsers.parseOpenAICompatibleBilling(subscriptionData: sub, usageData: Data(#"{"total_usage":"151"}"#.utf8))
        XCTAssertEqual(bill.primaryAmount, 23.49, accuracy: 0.0001)
        XCTAssertThrowsError(try APIBalanceParsers.parseOpenAICompatibleBilling(subscriptionData: sub, usageData: nil))
    }
}
