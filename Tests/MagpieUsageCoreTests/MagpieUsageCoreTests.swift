import Foundation
import XCTest
@testable import MagpieUsageCore

final class MagpieUsageCoreTests: XCTestCase {
    // MARK: - Antigravity (`agy usage --json`) Tests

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
        XCTAssertEqual(parsed.windows[0].title, "Claude / GPT")
        XCTAssertEqual(parsed.windows[1].title, "Gemini")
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

    func testConfigStoreRoundTrip() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("magpie-usage-test-\(UUID().uuidString)")
            .appendingPathComponent("config.json")
        defer { try? FileManager.default.removeItem(at: tmp.deletingLastPathComponent()) }

        let store = ConfigStore(fileURL: tmp)
        var cfg = AppConfig.default
        cfg.refreshIntervalMinutes = 15
        cfg.apiAccounts = [
            APIAccountConfig(kind: .deepSeek, name: "My DeepSeek", apiKey: "sk-1234567890abcdef")
        ]
        try store.save(cfg)

        let loaded = store.load()
        XCTAssertEqual(loaded, cfg)
        XCTAssertEqual(loaded.apiAccounts[0].maskedKey, "sk-1••••cdef")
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
}
