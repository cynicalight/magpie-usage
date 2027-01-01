import Foundation
import XCTest
@testable import OnlyUsageCore

final class AntigravityBannerTests: XCTestCase {
    func testStartupRedrawWithANSIAndTier() {
        let output = """
        Welcome to the Antigravity CLI. You are currently not signed in.
        \u{1b}[H\u{1b}[2J  ▄▀▀▄     \u{1b}[1mAntigravity CLI 1.6.7\u{1b}[m
        ▀▀▀▀▀▀       \u{1b}[94;1mgo+fixture@example.test\u{1b}[m · Google AI Pro
        ▀▀▀▀▀▀▀▀     ~/Developer
        """
        let account = AntigravityBanner.parse(output)
        XCTAssertEqual(account?.email, "go+fixture@example.test")
        XCTAssertEqual(account?.plan, "Google AI Pro")
        XCTAssertEqual(account?.label(masked: true), "go***@example.test")
        XCTAssertEqual(AntigravityBanner.parse(output.replacingOccurrences(of: "Google AI Pro", with: "AI Ultra"))?.plan, "AI Ultra")
        XCTAssertNil(AntigravityBanner.parse(output.replacingOccurrences(of: "Google AI Pro", with: "Gemini Pro"))?.plan)
    }

    func testSignInTrustAndUnrelatedEmailsAreNotAccounts() {
        XCTAssertNil(AntigravityBanner.parse("Welcome to the Antigravity CLI. You are currently not signed in. Signing in..."))
        XCTAssertNil(AntigravityBanner.parse("Antigravity CLI 1.6.7\nDo you trust the contents of this project?\nuser@example.test"))
        XCTAssertNil(AntigravityBanner.parse("Antigravity CLI 1.6.7\n~/Developer/user@example.test"))
        XCTAssertNil(AntigravityBanner.parse("\u{1b}]0;user@example.test\u{7}Sign in to continue"))
    }

    func testOnlyExistingTrustedDirectoryWithoutLocalConfiguration() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: home) }
        let settings = home.appending(path: ".gemini/antigravity-cli/settings.json")
        let workspace = home.appending(path: "trusted")
        try FileManager.default.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        XCTAssertNil(AntigravityBanner.workspace(home: home))
        try JSONEncoder().encode(["trustedWorkspaces": ["/", workspace.path]]).write(to: settings)
        XCTAssertEqual(AntigravityBanner.workspace(home: home)?.path, workspace.path)
        try Data().write(to: workspace.appending(path: ".env"))
        XCTAssertNil(AntigravityBanner.workspace(home: home))
    }

    func testVeryShortTimeoutDoesNotWaitForInput() {
        let start = ProcessInfo.processInfo.systemUptime
        XCTAssertNil(AntigravityBanner.capture(path: "/bin/cat", directory: FileManager.default.temporaryDirectory, timeout: 0.05))
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 1)
    }

    func testSilentPTYTimesOutAndReapsTermResistantChild() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let fixture = root.appending(path: "silent")
        let script = """
        #!/bin/sh
        test -t 0 && test -t 1 && test "$#" = 0 || exit 1
        test "$BROWSER" = /usr/bin/true && test "$AGY_CLI_DISABLE_AUTO_UPDATE" = true || exit 1
        trap '' TERM HUP
        echo $$ > child.pid
        exec /bin/sleep 30
        """
        try Data(script.utf8).write(to: fixture)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.path)
        let start = ProcessInfo.processInfo.systemUptime
        XCTAssertNil(AntigravityBanner.capture(path: fixture.path, directory: root, timeout: 1))
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 2)
        let pidText = try String(contentsOf: root.appending(path: "child.pid"), encoding: .utf8)
        let pid = try XCTUnwrap(Int32(pidText.trimmingCharacters(in: .whitespacesAndNewlines)))
        XCTAssertEqual(kill(pid, 0), -1)
        XCTAssertEqual(errno, ESRCH)
        XCTAssertEqual(kill(-pid, 0), -1)
    }
}
