import Foundation
import XCTest
@testable import OnlyUsageCore

final class SubscriptionAccountTests: XCTestCase {
    private let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    override func tearDown() {
        try? FileManager.default.removeItem(at: home)
        super.tearDown()
    }

    @discardableResult private func put(_ path: String, _ contents: String) throws -> URL {
        let file = home.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: file)
        return file
    }

    func testCodexDisplayClaimsAndMalformedPayload() throws {
        let claims = #"{"email":"gold@example.test","https://api.openai.com/auth":{"chatgpt_plan_type":"pro"}}"#
        let payload = Data(claims.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        try put(".codex/auth.json", #"{"tokens":{"id_token":".\#(payload)."}}"#)
        let account = SubscriptionAccount.local(.codex, home: home)
        XCTAssertEqual(account.label(masked: false), "gold@example.test")
        XCTAssertEqual(account.label(masked: true), "go***@example.test")
        XCTAssertEqual(account.summary(masked: true), "ChatGPT Pro")
        try put(".codex/auth.json", #"{"tokens":{"id_token":".invalid!."}}"#)
        XCTAssertNil(SubscriptionAccount.local(.codex, home: home).identity)
    }

    func testClaudeAndGeminiOnlyUseActiveAccounts() throws {
        try put(".claude.json", #"{"oauthAccount":{"emailAddress":"a@example.test","organizationName":"Team"}}"#)
        let claude = SubscriptionAccount.local(.claudeCode, home: home)
        XCTAssertEqual(claude.organization, "Team")
        XCTAssertEqual(claude.label(masked: true), "***@example.test")
        try put(".gemini/google_accounts.json", #"{"active":"active@example.test","old":["old@example.test"]}"#)
        XCTAssertEqual(SubscriptionAccount.local(.geminiCLI, home: home).email, "active@example.test")
        try put(".gemini/google_accounts.json", #"{"old":["old@example.test"]}"#)
        XCTAssertNil(SubscriptionAccount.local(.geminiCLI, home: home).email)
    }

    func testAntigravityMetadataAndReportPrecedence() throws {
        try put(".gemini/antigravity/antigravity_state.pbtxt", "user_email: \"old@example.test\"\ntier: \"AI Ultra\"")
        try put(".gemini/antigravity-cli/cache/onboarding.json", #"{"account":{"email":"old@example.test"}}"#)
        let local = SubscriptionAccount.local(.antigravity, home: home)
        XCTAssertEqual(local.email, "old@example.test")
        XCTAssertEqual(local.plan, "AI Ultra")
        let report = SubscriptionAccount.reported(Data(#"{"command":{"data":{"account_email":"new@example.test"}}}"#.utf8))
        let selected = report.supplementing(with: local)
        XCTAssertEqual(selected.email, "new@example.test")
        XCTAssertNil(selected.plan)
    }

    @MainActor func testPassiveAccountAndSnapshotPrivacy() async throws {
        let url = try put("passive.json", #"{"capturedAt":"2026-12-30T10:00:00Z","quota":{"gemini_five_hour":{"fraction":0.5}},"user":{"email":"me@example.test","tier":"AI Ultra"},"agyVersion":"1.6.7"}"#)
        let snapshot = await AntigravityProviderClient(sourceMode: .statusLineOnly, customStatusLinePath: url.path).fetch()
        XCTAssertEqual(snapshot.subscription.email, "me@example.test")
        XCTAssertEqual(snapshot.subscription.plan, "AI Ultra")
        XCTAssertEqual(snapshot.subscription.version, "agy 1.6.7")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self).contains("example.test"))
    }

    func testCodexBarNestedIdentityWithoutQuota() throws {
        let json = #"[{"usage":{"identity":{"accountEmail":"test@example.test","loginMethod":"Pro"}}}]"#
        for kind in [ProviderKind.codex, .claudeCode] {
            let snapshot = try CodexBarCLIParser.parseUsageJSON(Data(json.utf8), kind: kind)
            XCTAssertEqual(snapshot.subscription.email, "test@example.test")
            XCTAssertEqual(snapshot.subscription.plan, "Pro")
        }
    }

    func testSignedOutAndAmbiguousProfileFallbacks() throws {
        for kind in ProviderKind.subscriptionKinds {
            let account = SubscriptionAccount.local(kind, home: home)
            XCTAssertEqual(account.label(masked: true), "Not signed in")
            XCTAssertEqual(account.summary(masked: false), "Local")
        }
        try put(".gemini/users/user1/file", "")
        let local = SubscriptionAccount.local(.antigravity, home: home)
        XCTAssertNil(local.identity)
        var report = SubscriptionAccount()
        report.signedIn = true
        XCTAssertEqual(report.supplementing(with: local).identity, "user1")
        try put(".gemini/users/user2/file", "")
        XCTAssertNil(report.supplementing(with: .local(.antigravity, home: home)).identity)
    }
}
