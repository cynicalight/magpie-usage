import XCTest
@testable import OnlyUsageCore

final class EnvironmentKeyTests: XCTestCase {
    private let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: home) }

    func testLiteralExportsAndProfilePriority() throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let files = [
            ".bash_profile": "export KIMI_API_KEY=first",
            ".bashrc": "export OPENROUTER_API_KEY='second'",
            ".zprofile": "export OPENAI_API_KEY=earlier\nexport ARK_API_KEY=third",
            ".zshrc": """
              # export GOOGLE_API_KEY=comment
            export OPENAI_API_KEY="from-profile" # trailing comment
            export ZHIPU_API_KEY='part.1+2/=='
            export ARK_API_KEY=later
            export MINI_OTHER_API_KEY=unknown
            export QWEN_API_KEY=$(touch \(home.path)/marker)
            export GEMINI_API_KEY=`whoami`
            export SILICONFLOW_API_KEY=${OTHER}
            export ANTHROPIC_API_KEY='broken"
            export MINIMAX_API_KEY=unsafe; other
            export DEEPSEEK_API_KEY=''
            """
        ]
        for (name, text) in files { try Data(text.utf8).write(to: home.appending(path: name)) }
        let accounts = EnvironmentKeys.scan(home: home, environment: ["OPENAI_API_KEY": "process"])
        XCTAssertEqual(Set(accounts.map(\.apiKey)), ["first", "second", "process", "later", "part.1+2/=="])
        XCTAssertEqual(EnvironmentKeys.scan(home: home, environment: [:]).first { $0.kind == .openAIAdmin }?.apiKey, "from-profile")
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appending(path: "marker").path))
    }

    func testAccountMappingIsDisabledAndIsolated() {
        let names = ["OPENAI", "ANTHROPIC", "DEEPSEEK", "OPENROUTER", "MOONSHOT", "KIMI", "SILICONFLOW", "MINIMAX", "GOOGLE", "GEMINI", "ZHIPU", "QWEN", "AIHUBMIX", "ARK"]
        let accounts = EnvironmentKeys.scan(home: home, environment: Dictionary(uniqueKeysWithValues: names.map { ($0 + "_API_KEY", $0) }))
        let byKey = Dictionary(uniqueKeysWithValues: accounts.map { ($0.apiKey, $0) })
        XCTAssertEqual(Set(byKey.keys), Set(names))
        XCTAssertEqual(byKey["KIMI"]?.kind, .moonshot)
        XCTAssertEqual(byKey["GOOGLE"]?.baseURL, byKey["GEMINI"]?.baseURL)
        XCTAssertEqual(byKey["ZHIPU"]?.icon, .zhipu)
        XCTAssertTrue(ProviderGroup.grouped(accounts).allSatisfy { !$0.isEnabled && $0.settings.validBaseURL })
    }

    func testDeduplicationAndRemovalSurviveRestart() throws {
        let manual = APIAccountConfig(kind: .customRelay, name: "Manual", apiKey: "existing", baseURL: "https://example.org")
        let candidates = EnvironmentKeys.scan(home: home, environment: ["GEMINI_API_KEY": "shared", "GOOGLE_API_KEY": "shared", "OPENAI_API_KEY": "existing"])
        var config = AppConfig(apiAccounts: [manual])
        XCTAssertEqual(config.importEnvironment(candidates), 1)
        XCTAssertEqual(config.apiAccounts.first, manual)
        XCTAssertEqual(config.importEnvironment(candidates, restoreRemoved: true), 0)
        config.apiAccounts.removeLast()
        let store = ConfigStore(fileURL: home.appending(path: "config.json"))
        try store.save(config)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: store.fileURL.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertFalse(try String(contentsOf: store.fileURL, encoding: .utf8).contains("shared"))
        var next = try store.readConfig()
        XCTAssertEqual(next.importEnvironment(candidates), 0)
        XCTAssertEqual(next.importEnvironment(EnvironmentKeys.scan(home: home, environment: ["GOOGLE_API_KEY": "rotated"])), 1)
        XCTAssertEqual(next.importEnvironment(candidates, restoreRemoved: true), 1)
        XCTAssertEqual(next.apiAccounts.map(\.apiKey), ["existing", "rotated", "shared"])
    }
}
