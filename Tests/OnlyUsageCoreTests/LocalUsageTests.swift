import XCTest
@testable import OnlyUsageCore

final class LocalUsageTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func write(_ path: String, _ text: String) throws {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func testMigrationPrefersMostRecentProductAndNeverMergesDirectories() throws {
        try write("magpie-usage/config.json", "older")
        try write("magpie-usage/icons/stale.png", "older")
        try write("usage-in-menu/config.json", "latest")
        try write("usage-in-menu/icons/avatar.png", "avatar")
        try write("usage-in-menu/history/snapshots.jsonl", "history")
        try ConfigStore.migrateLegacy(in: root)
        let new = root.appending(path: "only-usage")
        XCTAssertFalse(FileManager.default.fileExists(atPath: new.appending(path: "icons/stale.png").path))
        for (path, value) in [("config.json", "latest"), ("icons/avatar.png", "avatar"), ("history/snapshots.jsonl", "history")] {
            let url = new.appending(path: path)
            XCTAssertEqual(try Data(contentsOf: url), Data(value.utf8))
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o600)
        }
        try write("only-usage/config.json", "edited")
        try ConfigStore.migrateLegacy(in: root)
        XCTAssertEqual(try Data(contentsOf: new.appending(path: "config.json")), Data("edited".utf8))
        XCTAssertEqual(try Data(contentsOf: root.appending(path: "usage-in-menu/config.json")), Data("latest".utf8))
    }

    func testLegacyCopyAndRepeatedLaunch() throws {
        let fm = FileManager.default
        try ConfigStore.migrateLegacy(in: root)
        let new = root.appending(path: "only-usage")
        XCTAssertFalse(fm.fileExists(atPath: new.path))
        let names = ["config.json", "icons/icon.png", "history/snapshots.jsonl"]
        for name in names { try write("magpie-usage/" + name, name) }
        try ConfigStore.migrateLegacy(in: root)
        for name in names {
            let url = new.appending(path: name)
            XCTAssertEqual(try Data(contentsOf: url), Data(name.utf8))
            XCTAssertEqual(try fm.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o600)
        }
        try write("only-usage/config.json", "updated")
        try ConfigStore.migrateLegacy(in: root)
        XCTAssertEqual(try Data(contentsOf: new.appending(path: "config.json")), Data("updated".utf8))
        XCTAssertEqual(try Data(contentsOf: root.appending(path: "magpie-usage/config.json")), Data("config.json".utf8))
    }

    func testProviderDetailUsesLocalDaysAndKeepsOlderUsageInTotal() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let now = try Date.ISO8601FormatStyle().parse("2026-03-10T18:00:00Z")
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }
        var history = TokenHistory()
        history.days[.codex] = [day(-30): 100, day(-29): 7, today: 3, day(1): 20]
        history.days[.claudeCode] = [today: 50]
        let detail = try XCTUnwrap(history.detail(for: .codex, ending: now, calendar: calendar))
        XCTAssertEqual(detail.daily.count, 30)
        XCTAssertEqual(detail.daily.first?.tokens, 7)
        XCTAssertEqual(detail.daily.last?.tokens, 3)
        XCTAssertEqual(detail.daily.reduce(0) { $0 + $1.tokens }, 10)
        XCTAssertEqual(detail.total, 110)
        XCTAssertEqual(Set(detail.history.days.keys), [.codex])
        XCTAssertNil(history.detail(for: .antigravity, ending: now, calendar: calendar))
    }

    @MainActor func testReadOnlyLocalCounters() async throws {
        let day = "2026-02-28T12:00:00.000Z"
        let now = try Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(day)
        let codex = """
        {"timestamp":"2026-02-27T12:00:00Z","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":120}}}}
        {"timestamp":"\(day)","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":130}}}}
        {"timestamp":"\(day)","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":130}}}}
        """
        try write(".codex/sessions/rollout-1.jsonl", codex)
        let claude = """
        {"timestamp":"\(day)","message":{"id":"m","usage":{"input_tokens":2,"output_tokens":5,"cache_creation_input_tokens":7,"cache_read_input_tokens":6}}}
        """
        try write(".claude/projects/p/chat.jsonl", claude + "\n" + claude)
        let agy = """
        {"type":"PLANNER_RESPONSE","step_index":2,"created_at":"\(day)","input_tokens":10,"output_tokens":20,"cache_read_tokens":3}
        """
        let logs = ".gemini/antigravity-cli/brain/id/.system_generated/logs/"
        try write(logs + "transcript_full.jsonl", agy)
        try write(logs + "chunks/transcript_full/1.jsonl", agy)
        let reader = TokenReader(home: root)
        let history = await reader.scan()
        XCTAssertEqual(history.totals(days: 1, ending: now), [.codex: 10, .claudeCode: 20, .antigravity: 33])
        XCTAssertEqual(history.totals(days: 7, ending: now)[.codex], 130)
        try write(".claude/projects/p/chat.jsonl", "invalid")
        let updated = await reader.scan()
        XCTAssertEqual(updated.totals(days: 365, ending: now), [.codex: 130, .antigravity: 33])
    }
}
