import Foundation
import XCTest
@testable import OnlyUsageCore

final class OnlyUsageCoreTests: XCTestCase {
    func testAntigravityOverviewUsesSelectedPairOrGeminiWithoutDiscardingDetails() {
        let ids = ["claude-weekly", "gemini-weekly", "claude-5h", "gemini-5h"]
        let windows = ids.map {
            QuotaWindow(id: $0, title: $0, remainingFraction: 0.85,
                        windowDurationSeconds: $0.hasSuffix("5h") ? 18000 : 604800)
        }
        let item = ProviderSnapshot(id: "subscription-antigravity", kind: .antigravity,
                                    displayName: "Antigravity", status: .ready, windows: windows)
        for picks: Set<String>? in [nil, ["missing"], Set(ids), ["gemini-weekly", "gemini-5h"]] {
            XCTAssertEqual(item.overviewWindows(selectedIDs: picks).map(\.id), ["gemini-5h", "gemini-weekly"])
        }
        XCTAssertEqual(item.overviewWindows(selectedIDs: ["claude-weekly", "claude-5h"]).map(\.id),
                       ["claude-5h", "claude-weekly"])
        XCTAssertEqual(item.windows.map(\.id), ids)
    }

    func testPaceTicksFollowEachWindowClockwiseFromNoon() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func tick(_ duration: Double?, _ reset: Double?, disabled: Bool = false) -> QuotaWindow {
            QuotaWindow(id: "q", title: "Quota", remainingFraction: 0.9,
                        resetAt: reset.map { now.addingTimeInterval($0) }, windowDurationSeconds: duration, disabled: disabled)
        }
        let short = tick(18000, 13500)
        let weekly = tick(604800, 151200)
        XCTAssertEqual(short.paceTickDegrees(.used, at: now), 90)
        XCTAssertEqual(short.paceTickDegrees(.remaining, at: now), 270)
        XCTAssertEqual(weekly.paceTickDegrees(.used, at: now), 270)
        XCTAssertEqual(weekly.paceTickDegrees(.remaining, at: now), 90)
        XCTAssertEqual(tick(18000, -1).paceTickDegrees(.used, at: now), 360)
        XCTAssertEqual(tick(18000, 18001).paceTickDegrees(.used, at: now), 0)
        for window in [tick(nil, 10), tick(0, 10), tick(18000, nil), tick(18000, 10, disabled: true)] {
            XCTAssertNil(window.paceTickDegrees(.remaining, at: now))
        }
    }

    func testPanelMergesAccountsWithoutMergingRelaysOrLosingFailures() {
        let work = APIAccountConfig(id: "w", kind: .deepSeek, name: "DeepSeek · Work")
        let home = APIAccountConfig(id: "h", kind: .deepSeek, name: "DeepSeek · Home")
        let a = APIAccountConfig(id: "a", kind: .customRelay, name: "Relay · auto", baseURL: "https://a.example")
        let b = APIAccountConfig(id: "b", kind: .customRelay, name: "Relay · auto", baseURL: "https://b.example")
        let snapshots = [home, a, work, b].map {
            ProviderSnapshot(id: $0.id, kind: $0.kind, displayName: $0.name,
                             status: $0.id == "h" ? .error(message: "HTTP 401") : .ready)
        }
        for accounts in [[work, home], ProviderGroup.grouped([work, home]).flatMap(\.accounts)] {
            let groups = PanelProvider.grouped(snapshots, accounts: accounts + [a, b])
            XCTAssertEqual(groups.map(\.name), ["DeepSeek", "Relay", "Relay"])
            XCTAssertEqual(groups.map { $0.items.map(\.id) }, [["h", "w"], ["a"], ["b"]])
            XCTAssertEqual(groups[0].items.first?.status, .error(message: "HTTP 401"))
        }
    }

    func testProviderGroupKeepsKeyIDsAndIndependentSwitchesAcrossSave() throws {
        let a = APIAccountConfig(kind: .deepSeek, name: "DeepSeek · Work", apiKey: "key-work-1234")
        let b = APIAccountConfig(kind: .deepSeek, name: "DeepSeek · Home", apiKey: "key-home-2345", isEnabled: false)
        var group = try XCTUnwrap(ProviderGroup.grouped([a, b]).first)
        XCTAssertEqual(group.keys.map(\.name), ["Work", "Home"])
        group.isEnabled = false
        group.settings.name = "Personal"
        group.keys[0].value = "replacement"
        group.keys.append(.init(name: "Team", value: "key-team-4567"))
        let encoded = try JSONEncoder().encode(group.accounts)
        let saved = try JSONDecoder().decode([APIAccountConfig].self, from: encoded)
        XCTAssertEqual(saved.map(\.isEnabled), [false, false, false])
        var restored = try XCTUnwrap(ProviderGroup.grouped(saved).first)
        restored.isEnabled = true
        XCTAssertEqual(restored.accounts.map(\.isEnabled), [true, false, true])
        XCTAssertEqual(restored.accounts.map(\.apiKey), ["replacement", b.apiKey, "key-team-4567"])
        XCTAssertEqual(restored.accounts[0].id, a.id)
        restored.keys.removeFirst()
        XCTAssertEqual(restored.accounts[0].id, b.id)
        XCTAssertEqual(restored.accounts[0].name, "Personal · Home")
    }

    func testLegacyGroupingSeparatesEndpointsAndBalanceCredentials() {
        let a = APIAccountConfig(kind: .customRelay, name: "Relay", apiKey: "primary", baseURL: "https://a.test")
        var b = APIAccountConfig(kind: .customRelay, name: "Relay · B", apiKey: "secondary", baseURL: "https://a.test")
        let c = APIAccountConfig(kind: .customRelay, name: "Relay · C", apiKey: "third", baseURL: "https://c.test")
        let token = APIAccountConfig(kind: .customRelay, name: "Relay · Balance", apiKey: "token", baseURL: "https://a.test")
        XCTAssertEqual(ProviderGroup.grouped([a, b, c, token]).map { $0.keys.map(\.value) },
                       [["primary", "secondary"], ["third"], ["token"]])
        b.balanceQuery = BalanceQuery()
        XCTAssertEqual(ProviderGroup.grouped([a, b]).map { $0.keys.map(\.value) }, [["primary"], ["secondary"]])
    }

    // MARK: - Antigravity (`agy usage --json`) Tests

    @MainActor
    func testRunnerBoundsIgnoringTerminationAndCapturesOutput() async throws {
        let result = try await SafeProcessRunner.run(
            executablePath: "/bin/sh", arguments: ["-c", "trap '' TERM; printf 'abcdef'; exec /bin/sleep 3"],
            timeoutSeconds: 0.25, maxOutputBytes: 4)
        XCTAssertTrue(result.timedOut)
        XCTAssertNotEqual(result.exitCode, 0)
        XCTAssertEqual(result.stdout, Data("abcd".utf8))
    }

    func testParseAntigravityCLIReportSnakeCase() throws {
        let json = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "display_name": "Gemini",
                  "buckets": [
                    {
                      "bucket_id": "gemini-3-pro",
                      "display_name": "Gemini 3 Pro",
                      "remaining_fraction": 0.78,
                      "reset_time": "2026-12-30T18:30:00.000Z"
                    }
                  ]
                },
                {
                  "display_name": "Claude / GPT",
                  "buckets": [
                    {
                      "bucket_id": "claude-sonnet",
                      "display_name": "Claude / GPT",
                      "remaining_fraction": 0.22,
                      "reset_time": "2026-12-30T21:00:00Z"
                    },
                    {
                      "bucket_id": "disabled-bucket",
                      "display_name": "Legacy",
                      "disabled": true,
                      "reset_time": "1970-01-01T00:00:00Z"
                    }
                  ]
                }
              ]
            }
          }
        }
        """

        let windows = try AntigravityUsageParser.parseCLIUsageJSON(Data(json.utf8))
        XCTAssertEqual(windows.count, 3)

        XCTAssertEqual(windows[0].id, "gemini-3-pro")
        XCTAssertEqual(windows[0].title, "Gemini 3 Pro")
        XCTAssertEqual(windows[0].subtitle, "Gemini")
        XCTAssertEqual(windows[0].remainingFraction ?? -1, 0.78, accuracy: 0.0001)
        XCTAssertEqual(windows[0].severity, .healthy)
        XCTAssertNotNil(windows[0].resetAt)

        XCTAssertEqual(windows[1].id, "claude-sonnet")
        XCTAssertEqual(windows[1].remainingFraction ?? -1, 0.22, accuracy: 0.0001)
        XCTAssertEqual(windows[1].severity, .warning)
        XCTAssertNotNil(windows[1].resetAt)

        XCTAssertTrue(windows[2].disabled)
        XCTAssertNil(windows[2].remainingFraction)
        XCTAssertNil(windows[2].resetAt)
    }

    func testParseAntigravityDirectGroupsCamelCaseAndNestedRemaining() throws {
        let json = """
        {
          "groups": [
            {
              "name": "Gemini",
              "buckets": [
                {
                  "id": "gemini-flash",
                  "name": "Gemini Flash",
                  "remaining": {
                    "case": "remainingFraction",
                    "value": 0.08
                  },
                  "resetTime": "1970-01-01T00:00:00Z"
                }
              ]
            }
          ]
        }
        """

        let windows = try AntigravityUsageParser.parseCLIUsageJSON(Data(json.utf8))
        XCTAssertEqual(windows.count, 1)
        XCTAssertEqual(windows[0].remainingFraction ?? -1, 0.08, accuracy: 0.0001)
        XCTAssertEqual(windows[0].severity, .critical)
        XCTAssertNil(windows[0].resetAt)
    }

    func testParseAntigravityRejectsUnsuccessfulReport() {
        let json = """
        {
          "status": "ERROR",
          "command": { "name": "usage", "data": { "groups": [] } }
        }
        """
        XCTAssertThrowsError(try AntigravityUsageParser.parseCLIUsageJSON(Data(json.utf8)))
    }

    func testAntigravityVersionCheck() {
        XCTAssertTrue(AntigravityVersion.isSupported("1.6.5"))
        XCTAssertTrue(AntigravityVersion.isSupported("agy 1.5.22"))
        XCTAssertTrue(AntigravityVersion.isSupported("2.0.0"))
        XCTAssertFalse(AntigravityVersion.isSupported("1.5.21"))
        XCTAssertFalse(AntigravityVersion.isSupported("1.4.9"))
        XCTAssertFalse(AntigravityVersion.isSupported("unknown"))
    }

    func testParseAntigravityStatusLineSnapshot() throws {
        let json = """
        {
          "capturedAt": "2026-12-30T10:00:00Z",
          "quota": {
            "gemini_five_hour": {
              "fraction": 0.64,
              "reset": "2026-12-30T15:00:00Z"
            },
            "3p_weekly": {
              "fraction": 0.91,
              "reset": "2027-01-05T00:00:00Z"
            }
          }
        }
        """
        let parsed = try AntigravityUsageParser.parseStatusLineSnapshot(Data(json.utf8))
        XCTAssertEqual(parsed.windows.count, 2)
        XCTAssertEqual(parsed.windows[0].title, "Claude / GPT · 7d")
        XCTAssertEqual(parsed.windows[0].shortLabel, "AGY Claude 7d")
        XCTAssertEqual(parsed.windows[1].title, "Gemini · 5h")
        XCTAssertEqual(parsed.windows[1].shortLabel, "AGY Gemini 5h")
        XCTAssertEqual(parsed.windows[1].remainingFraction ?? -1, 0.64, accuracy: 0.0001)
    }

    // MARK: - API Key Balance Parsers Tests

    func testParseOpenRouterCredits() throws {
        let json = """
        { "data": { "total_credits": 25.0, "total_usage": 6.45 } }
        """
        let summary = try APIBalanceParsers.parseOpenRouterCredits(Data(json.utf8))
        XCTAssertEqual(summary.primaryAmount, 18.55, accuracy: 0.001)
        XCTAssertEqual(summary.currency, "USD")
        XCTAssertEqual(summary.remainingFraction ?? -1, 18.55 / 25.0, accuracy: 0.001)
    }

    func testParseDeepSeekBalance() throws {
        let json = """
        {
          "is_available": true,
          "balance_infos": [
            {
              "currency": "CNY",
              "total_balance": "84.20",
              "granted_balance": "24.20",
              "topped_up_balance": "60.00"
            }
          ]
        }
        """
        let summary = try APIBalanceParsers.parseDeepSeekBalance(Data(json.utf8))
        XCTAssertEqual(summary.primaryAmount, 84.20, accuracy: 0.001)
        XCTAssertEqual(summary.currency, "CNY")
        XCTAssertEqual(summary.breakdown.count, 2)
    }

    func testParseSiliconFlowUserInfo() throws {
        let json = """
        {
          "code": 20000,
          "status": true,
          "data": {
            "balance": "14.00",
            "chargeBalance": "50.50",
            "totalBalance": "64.50"
          }
        }
        """
        let summary = try APIBalanceParsers.parseSiliconFlowUserInfo(Data(json.utf8), currency: "CNY")
        XCTAssertEqual(summary.primaryAmount, 64.50, accuracy: 0.001)
        XCTAssertEqual(summary.currency, "CNY")
    }

    func testParseMoonshotBalance() throws {
        let json = """
        {
          "code": 0,
          "status": true,
          "data": {
            "available_balance": 42.75,
            "voucher_balance": 10.0,
            "cash_balance": 32.75
          }
        }
        """
        let summary = try APIBalanceParsers.parseMoonshotBalance(Data(json.utf8), currency: "CNY")
        XCTAssertEqual(summary.primaryAmount, 42.75, accuracy: 0.001)
        XCTAssertEqual(summary.breakdown.count, 2)
    }

    func testParseMiniMaxRemains() throws {
        let json = """
        {
          "base_resp": { "status_code": 0, "status_msg": "success" },
          "model_remains": [
            {
              "model_name": "MiniMax-M2",
              "current_interval_total_count": 500,
              "current_interval_usage_count": 350,
              "end_time": 1798675200000
            }
          ]
        }
        """
        let windows = try APIBalanceParsers.parseMiniMaxRemains(Data(json.utf8))
        XCTAssertEqual(windows.count, 1)
        XCTAssertEqual(windows[0].title, "MiniMax-M2")
        XCTAssertEqual(windows[0].remainingFraction ?? -1, 0.70, accuracy: 0.001)
        XCTAssertEqual(windows[0].detailText, "350 / 500")
        XCTAssertNotNil(windows[0].resetAt)
    }

    func testParseOpenAIAdminCosts() throws {
        let json = """
        {
          "data": [
            { "results": [{ "amount": { "value": 12.34, "currency": "usd" } }] },
            { "results": [{ "amount": { "value": "5.66", "currency": "usd" } }] }
          ]
        }
        """
        let summary = try APIBalanceParsers.parseOpenAIAdminCosts(Data(json.utf8))
        XCTAssertEqual(summary.primaryAmount, 18.00, accuracy: 0.001)
        XCTAssertTrue(summary.isSpendOnly)
    }

    func testOpenAICostsFollowEncodedCursorAndAggregateUTCDays() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var requests = [String]()
        let report = try await OpenAICosts.fetch(base: "https://api.openai.com", now: now) { url in
            requests.append(url)
            if requests.count == 1 {
                return Data(#"{"data":[{"start_time":86400,"results":[{"amount":{"value":"12.34","currency":"usd"}},{"amount":{"value":0.01}}]},{"start_time":172800,"results":[]}],"has_more":true,"next_page":"a+/=&b"}"#.utf8)
            }
            return Data(#"{"data":[{"start_time":259200,"results":[{"amount":{"value":72.36}}]}],"has_more":false,"next_page":null}"#.utf8)
        }
        let first = "https://api.openai.com/v1/organization/costs?start_time=1797408000&limit=31"
        XCTAssertEqual(requests, [first, first + "&page=a%2B%2F%3D%26b"])
        XCTAssertEqual(report.primaryAmount, 84.71, accuracy: 1e-12)
        XCTAssertEqual(UsageFormatters.formatCurrency(amount: report.primaryAmount, currency: report.currency), "$84.71")
        XCTAssertEqual(report.dailySpend?.map(\.amount), [12.35, 0, 72.36])
        XCTAssertEqual(report.primaryLabel, "30d spend")
        XCTAssertTrue(report.isSpendOnly)
    }

    func testOpenAICostsRejectIncompleteOrLoopingReports() throws {
        var costs = OpenAICosts()
        let repeatPage = Data(#"{"data":[],"has_more":true,"next_page":"same"}"#.utf8)
        XCTAssertEqual(try costs.append(repeatPage), "same")
        XCTAssertThrowsError(try costs.append(repeatPage))
        XCTAssertThrowsError(try costs.append(Data(#"{"data":[],"has_more":true}"#.utf8)))
        XCTAssertThrowsError(try costs.append(Data(#"{"data":[{"results":[{"amount":{"value":"NaN"}}]}]}"#.utf8)))
        var long = OpenAICosts()
        for i in 1...31 {
            XCTAssertEqual(try long.append(Data("{\"data\":[],\"has_more\":true,\"next_page\":\"\(i)\"}".utf8)), String(i))
        }
        XCTAssertThrowsError(try long.append(repeatPage))
    }

    func testParseAnthropicAdminCosts() throws {
        let json = """
        {
          "data": [
            { "results": [{ "amount": "1250.5", "currency": "USD" }] },
            { "results": [{ "amount": "249.5", "currency": "USD" }] }
          ]
        }
        """
        let summary = try APIBalanceParsers.parseAnthropicAdminCosts(Data(json.utf8))
        XCTAssertEqual(summary.primaryAmount, 15.00, accuracy: 0.001)
        XCTAssertTrue(summary.isSpendOnly)
    }

    func testParseOneAPIUserSelfAndOpenAIBilling() throws {
        let userSelfJSON = """
        {
          "success": true,
          "data": {
            "username": "alice",
            "quota": 5000000,
            "used_quota": 2500000
          }
        }
        """
        let selfSummary = try APIBalanceParsers.parseOneAPIUserSelf(Data(userSelfJSON.utf8))
        XCTAssertEqual(selfSummary.primaryAmount, 10.0, accuracy: 0.001)
        XCTAssertEqual(selfSummary.usedAmount ?? -1, 5.0, accuracy: 0.001)

        let subJSON = """
        { "hard_limit_usd": 100.0 }
        """
        let usageJSON = """
        { "total_usage": 2350.0 }
        """
        let billing = try APIBalanceParsers.parseOpenAICompatibleBilling(
            subscriptionData: Data(subJSON.utf8),
            usageData: Data(usageJSON.utf8)
        )
        XCTAssertEqual(billing.primaryAmount, 76.50, accuracy: 0.001)
        XCTAssertEqual(billing.usedAmount ?? -1, 23.50, accuracy: 0.001)
    }

    // MARK: - CodexBar Subscription Parser Tests

    func testParseCodexBarUsageJSON() throws {
        let json = """
        [
          {
            "provider": "codex",
            "source": "cli",
            "usage": {
              "planName": "Plus",
              "primary": {
                "usedPercent": 28,
                "resetsAt": "2026-12-30T19:00:00Z"
              },
              "secondary": {
                "usedPercent": 61,
                "resetsAt": "2027-01-04T00:00:00Z"
              }
            }
          }
        ]
        """
        let snapshot = try CodexBarCLIParser.parseUsageJSON(Data(json.utf8), kind: .codex)
        XCTAssertEqual(snapshot.status, .ready)
        XCTAssertEqual(snapshot.badgeText, "Plus")
        XCTAssertEqual(snapshot.windows.count, 2)
        XCTAssertEqual(snapshot.windows[0].remainingFraction ?? -1, 0.72, accuracy: 0.001)
        XCTAssertEqual(snapshot.windows[1].remainingFraction ?? -1, 0.39, accuracy: 0.001)
    }

    // MARK: - Formatting & Config Tests

    func testResetCountdownFormatting() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(UsageFormatters.formatResetCountdown(to: nil, now: now), "—")
        XCTAssertEqual(UsageFormatters.formatResetCountdown(to: Date(timeIntervalSince1970: 0), now: now), "—")
        XCTAssertEqual(UsageFormatters.formatResetCountdown(to: now.addingTimeInterval(30), now: now), "< 1m")
        XCTAssertEqual(UsageFormatters.formatResetCountdown(to: now.addingTimeInterval(18 * 60), now: now), "18m")
        XCTAssertEqual(UsageFormatters.formatResetCountdown(to: now.addingTimeInterval(4 * 3600 + 12 * 60), now: now), "4h 12m")
        XCTAssertEqual(UsageFormatters.formatResetCountdown(to: now.addingTimeInterval(2 * 86_400 + 5 * 3600), now: now), "2d 5h")
    }

    func testCurrencyFormatting() {
        XCTAssertEqual(UsageFormatters.formatCurrency(amount: 12.45, currency: "USD"), "$12.45")
        XCTAssertEqual(UsageFormatters.formatCurrency(amount: 84.2, currency: "CNY"), "¥84.20")
        XCTAssertEqual(UsageFormatters.formatCurrency(amount: 0.0042, currency: "USD"), "$0.0042")
    }

    func testShortRefreshIntervalsSurviveRestart() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ConfigStore(fileURL: dir.appendingPathComponent("config.json"))
        for (minutes, seconds) in [(3, 180), (5, 300)] {
            XCTAssertTrue(AppConfig.refreshOptions.contains(minutes))
            try store.save(AppConfig(refreshIntervalMinutes: minutes))
            XCTAssertEqual(store.load().refreshInterval, .seconds(seconds))
        }
        try store.save(AppConfig(refreshIntervalMinutes: 0))
        XCTAssertNil(store.load().refreshInterval)
    }

    func testIndependentRelayPathsAndCredentials() throws {
        var a = APIAccountConfig(kind: .customRelay, name: "A", apiKey: "first", baseURL: "https://a.example/v1/")
        var b = APIAccountConfig(kind: .customRelay, name: "B", apiKey: "second", baseURL: "http://localhost:8080")
        XCTAssertEqual(a.relayEndpoint(.billing), "https://a.example/v1/dashboard/billing")
        XCTAssertEqual(a.relayEndpoint(.token), "https://a.example/api/usage/token")
        a.relayFormat = .user
        a.relayPath = "/account/quota"
        b.relayFormat = .token
        b.relayPath = "/balance"
        let encoded = try JSONEncoder().encode(AppConfig(apiAccounts: [a, b]))
        let accounts = try JSONDecoder().decode(AppConfig.self, from: encoded).apiAccounts
        XCTAssertNotEqual(accounts[0].id, accounts[1].id)
        XCTAssertEqual(accounts, [a, b])
        XCTAssertEqual(accounts[0].relayEndpoint(.user), "https://a.example/v1/account/quota")
        XCTAssertEqual(accounts[1].relayEndpoint(.token), "http://localhost:8080/balance")
        for invalid in ["https://other.example", "//other.example", "/../outside", "/bad?query", "/bad#fragment"] {
            a.relayPath = invalid
            XCTAssertNil(a.relayEndpoint(.user))
        }
        b.baseURL = "http://other.example"
        XCTAssertNil(b.relayEndpoint(.token))
    }

    func testBackdropOpacityPersistsAndMigratesOlderSettings() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ConfigStore(fileURL: directory.appendingPathComponent("config.json"))
        var cfg = AppConfig.default
        try store.save(cfg)
        XCTAssertEqual(store.load().effectiveBackdropOpacity, 0.65)
        for value in [0, 0.35, 1, -0.1, 1.1] {
            cfg.backdropOpacity = value
            try store.save(cfg)
            XCTAssertEqual(store.load().effectiveBackdropOpacity, min(1, max(0, value)))
        }
    }

    func testConfigStoreRoundTrip() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("only-usage-test-\(UUID().uuidString)")
            .appendingPathComponent("config.json")
        defer { try? FileManager.default.removeItem(at: tmp.deletingLastPathComponent()) }

        let store = ConfigStore(fileURL: tmp)
        var cfg = AppConfig.default
        cfg.refreshIntervalMinutes = 15
        cfg.apiAccounts = [
            APIAccountConfig(kind: .deepSeek, name: "My DeepSeek", apiKey: "test-only-value")
        ]
        try store.save(cfg)
        XCTAssertEqual(store.load(), cfg, "Configurations without menu bar preferences must retain their accounts")
        cfg.hiddenMenuBarIDs = [cfg.apiAccounts[0].id]
        cfg.providerOrder = ["subscription-antigravity", cfg.apiAccounts[0].id]
        cfg.menuBarOrder = ["subscription-codex", "subscription-antigravity"]
        cfg.menuBarWindows = ["subscription-codex": ["secondary"]]
        cfg.menuBarNumbersOnly = true
        cfg.menuBarPace = true
        cfg.menuBarBird = true
        cfg.menuBarAnthropicLogo = true
        cfg.panelOrder = [cfg.apiAccounts[0].id, "subscription-codex"]
        cfg.hiddenPanelIDs = ["subscription-antigravity"]
        cfg.panelCompact = true
        cfg.panelShowEmpty = true
        try store.save(cfg)

        let loaded = store.load()
        XCTAssertEqual(loaded, cfg)
        XCTAssertEqual(loaded.apiAccounts[0].maskedKey, "test••••alue")
    }

    func testUsageHistoryStoreRecordQueryAndPruning() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("magpie-history-test-\(UUID().uuidString)")
        let fileURL = tmpDir.appendingPathComponent("snapshots.jsonl")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = UsageHistoryStore(fileURL: fileURL, maxRetentionDays: 30, maxSamples: 100)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let snapOld = ProviderSnapshot(
            id: "subscription-antigravity",
            kind: .antigravity,
            displayName: "Antigravity",
            status: .ready,
            windows: [QuotaWindow(id: "gemini-3-pro", title: "Gemini 3 Pro", remainingFraction: 0.90)],
            updatedAt: now.addingTimeInterval(-3 * 86_400)
        )
        let snapRecent = ProviderSnapshot(
            id: "subscription-antigravity",
            kind: .antigravity,
            displayName: "Antigravity",
            status: .ready,
            windows: [QuotaWindow(id: "gemini-3-pro", title: "Gemini 3 Pro", remainingFraction: 0.65)],
            updatedAt: now.addingTimeInterval(-3600)
        )
        let snapExpired = ProviderSnapshot(
            id: "subscription-antigravity",
            kind: .antigravity,
            displayName: "Antigravity",
            status: .ready,
            windows: [QuotaWindow(id: "gemini-3-pro", title: "Gemini 3 Pro", remainingFraction: 0.50)],
            updatedAt: now.addingTimeInterval(-45 * 86_400)
        )

        try store.record(snapshots: [snapExpired], at: now.addingTimeInterval(-45 * 86_400))
        try store.record(snapshots: [snapOld], at: now.addingTimeInterval(-3 * 86_400))
        try store.record(snapshots: [snapRecent], at: now.addingTimeInterval(-3600))

        let series24h = store.querySeries(range: .hours24, percentageOnly: true, now: now)
        XCTAssertEqual(series24h.count, 1)
        XCTAssertEqual(series24h[0].points.count, 1)
        XCTAssertEqual(series24h[0].points[0].value, 65.0, accuracy: 0.01)

        let series7d = store.querySeries(range: .days7, percentageOnly: true, now: now)
        XCTAssertEqual(series7d.count, 1)
        XCTAssertEqual(series7d[0].points.count, 2)
        XCTAssertEqual(series7d[0].points[0].value, 90.0, accuracy: 0.01)
        XCTAssertEqual(series7d[0].points[1].value, 65.0, accuracy: 0.01)

        // Expired 45-day sample must have been pruned.
        XCTAssertEqual(store.loadAll().count, 2)
    }

    func testAntigravityMultiGroupNamingDeduplication() throws {
        let json = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "display_name": "Gemini",
                  "buckets": [
                    { "bucket_id": "gemini-5h", "display_name": "Five Hour Limit Remaining", "remaining_fraction": 0.86, "reset_time": "2026-12-30T19:00:00Z" },
                    { "bucket_id": "gemini-weekly", "display_name": "Weekly Limit Remaining", "remaining_fraction": 0.80, "reset_time": "2027-01-05T00:00:00Z" }
                  ]
                },
                {
                  "display_name": "Claude / GPT",
                  "buckets": [
                    { "bucket_id": "3p-5h", "display_name": "Five Hour Limit Remaining", "remaining_fraction": 1.0, "reset_time": "2026-12-30T19:00:00Z" },
                    { "bucket_id": "3p-weekly", "display_name": "Weekly Limit Remaining", "remaining_fraction": 1.0, "reset_time": "2027-01-05T00:00:00Z" }
                  ]
                }
              ]
            }
          }
        }
        """

        let windows = try AntigravityUsageParser.parseCLIUsageJSON(Data(json.utf8))
        XCTAssertEqual(windows.count, 4)

        let shortLabels = windows.compactMap(\.shortLabel)
        XCTAssertEqual(shortLabels, ["AGY Gemini 5h", "AGY Gemini 7d", "AGY Claude 5h", "AGY Claude 7d"])
        XCTAssertEqual(Set(shortLabels).count, 4)
        XCTAssertEqual(Set(windows.map(\.title)).count, 4)
    }

    func testPacingRequiresKnownCycleAndSeparatesOverlappingLabels() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let store = UsageHistoryStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        func window(_ id: String, _ remaining: Double, reset: Double? = 9000) -> QuotaWindow {
            QuotaWindow(id: id, title: "Session", shortLabel: "Session", remainingFraction: remaining,
                        resetAt: reset.map { now.addingTimeInterval($0) }, windowDurationSeconds: 18000)
        }
        let snapshot = ProviderSnapshot(id: "sub", kind: .codex, displayName: "Codex", status: .ready, windows: [
            window("a", 0.5), window("a", 0.5), window("b", 0.499), window("c", 1, reset: 17999),
            window("expired", 0, reset: -1), window("unknown", 0, reset: nil)
        ])
        let series = store.queryPacingSeries(snapshots: [snapshot], now: now)
        XCTAssertEqual(series.map(\.id), ["sub::a", "sub::b", "sub::c"])
        XCTAssertEqual(Set(series.map(\.label)).count, 3)
        XCTAssertEqual(series.map(\.isOverPace), [false, true, false])
        XCTAssertEqual(series.last?.points.first?.elapsedPercent, 0)
        XCTAssertEqual(series.last?.points.last?.elapsedPercent ?? 0, 100 / 18000.0, accuracy: 0.0001)
    }

    func testFirstReadingIncludesCycleOriginAndSignedPace() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let store = UsageHistoryStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        for (remaining, difference) in [(0.62, 12), (0.42, -8)] {
            let window = QuotaWindow(id: "period", title: "5h", remainingFraction: remaining,
                                     resetAt: now.addingTimeInterval(9000), windowDurationSeconds: 18000)
            let snapshot = ProviderSnapshot(id: "sub", kind: .codex, displayName: "Codex", status: .ready, windows: [window])
            let series = try XCTUnwrap(store.queryPacingSeries(snapshots: [snapshot], now: now).first)
            XCTAssertEqual(series.points.map(\.elapsedPercent), [0, 50])
            XCTAssertEqual(series.points.first?.usedPercent, 0)
            XCTAssertEqual(try XCTUnwrap(series.points.last).usedPercent, 50 - Double(difference), accuracy: 0.001)
            XCTAssertEqual(series.deltaPercent(.remaining), difference)
            XCTAssertEqual(series.deltaPercent(.used), -difference)
            XCTAssertEqual(series.isOverPace, difference < 0)
        }
    }

    func testPacingCurveSeriesCalculation() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("magpie-pacing-test-\(UUID().uuidString)")
        let fileURL = tmpDir.appendingPathComponent("snapshots.jsonl")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = UsageHistoryStore(fileURL: fileURL)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        // 5-hour window that started 2.5h ago and resets 2.5h from now -> 50% elapsed.
        let resetAt = now.addingTimeInterval(2.5 * 3600)

        let midSnap = ProviderSnapshot(
            id: "subscription-antigravity",
            kind: .antigravity,
            displayName: "Antigravity",
            status: .ready,
            windows: [
                QuotaWindow(
                    id: "gemini-5h",
                    title: "Gemini · 5h",
                    shortLabel: "AGY Gemini 5h",
                    remainingFraction: 0.70, // 30% used at 25% elapsed
                    resetAt: resetAt,
                    windowDurationSeconds: 5 * 3600
                )
            ],
            updatedAt: now.addingTimeInterval(-1.25 * 3600)
        )
        try store.record(snapshots: [midSnap], at: now.addingTimeInterval(-1.25 * 3600))

        let liveSnap = ProviderSnapshot(
            id: "subscription-antigravity",
            kind: .antigravity,
            displayName: "Antigravity",
            status: .ready,
            windows: [
                QuotaWindow(
                    id: "gemini-5h",
                    title: "Gemini · 5h",
                    shortLabel: "AGY Gemini 5h",
                    remainingFraction: 0.30, // 70% used at 50% elapsed -> 1.4x over pace!
                    resetAt: resetAt,
                    windowDurationSeconds: 5 * 3600
                )
            ],
            updatedAt: now
        )

        let series = store.queryPacingSeries(snapshots: [liveSnap], now: now)
        XCTAssertEqual(series.count, 1)
        XCTAssertEqual(series[0].label, "AGY Gemini 5h")
        XCTAssertEqual(series[0].currentElapsedPercent, 50.0, accuracy: 0.1)
        XCTAssertEqual(series[0].currentUsedPercent, 70.0, accuracy: 0.1)
        XCTAssertTrue(series[0].isOverPace)
        XCTAssertEqual(series[0].paceRatio ?? 0, 1.4, accuracy: 0.05)
        // Points: (0,0) -> (25, 30) -> (50, 70)
        XCTAssertEqual(series[0].points.count, 3)
        XCTAssertEqual(series[0].points[0].elapsedPercent, 0.0, accuracy: 0.01)
        XCTAssertEqual(series[0].points[1].elapsedPercent, 25.0, accuracy: 0.5)
        XCTAssertEqual(series[0].points[2].usedPercent, 70.0, accuracy: 0.5)
    }
}
