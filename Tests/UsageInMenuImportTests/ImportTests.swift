import CryptoKit
import Foundation
import UsageInMenuCore
@testable import UsageInMenuImport
import XCTest

final class ImportTests: XCTestCase {
    private let pass = Data("mock 密码  ".utf8)

    private func encrypted(_ json: String) throws -> BackupEnvelope {
        let salt = Data(0..<16)
        let key = try BackupEnvelope.derive(passphrase: pass, salt: salt, iterations: 600_000)
        let aad = Data("magpie-backup/1/pbkdf2-sha256/600000/000102030405060708090a0b0c0d0e0f".utf8)
        let box = try AES.GCM.seal(Data(json.utf8), using: key, authenticating: aad)
        let json = try JSONSerialization.data(withJSONObject: [
            "format": "magpie-backup", "version": 1, "kdf": "pbkdf2-sha256", "iterations": 600000,
            "salt": salt.base64EncodedString(), "nonce": Data(box.nonce).base64EncodedString(),
            "data": (box.ciphertext + box.tag).base64EncodedString()
        ])
        return try JSONDecoder().decode(BackupEnvelope.self, from: json)
    }

    func testAuthenticatedImportPreservesLocalSettingsAndExcludesSignIns() throws {
        let envelope = try encrypted("""
        {"version":1,"keys":true,"providers":[
          {"id":"openrouter","name":"Router","chat":"https://openrouter.ai/api/v1","key":"replace-me-never"},
          {"name":"DeepSeek","preset":"deepseek","key":"fixture-main"},
          {"name":"My relay","baseAPI":"responses","chat":"https://other.test/v1","responses":"https://relay.test/a/v1/","key":"fixture-a",
           "keys":[{"name":"Work","key":"fixture-b","off":true}],"balanceURL":"https://relay.test/api/user/self","balanceToken":"fixture-balance","headers":{"New-Api-User":"42"}},
          {"name":"My relay","chat":"https://RELAY.test/a/v1","key":"duplicate"},
          {"id":"antigravity","key":"sensitive","chat":"https://relay.test"},
          {"preset":"agy","key":"sensitive","chat":"https://relay.test"},
          {"id":"agy-local","key":"sensitive","chat":"https://relay.test"},
          {"kind":"oauth","key":"sensitive","chat":"https://relay.test"},
          {"name":"Google OAuth","key":"sensitive","chat":"https://relay.test"},
          {"name":"Not sign-in","key":"ya29.sensitive","chat":"https://relay.test"},
          {"name":"Empty","accessToken":"sensitive","chat":"https://relay.test"}],
          "signIns":{"google":{"key":"sensitive"}},"gatewayKeys":[{"key":"sensitive"}]}
        """)
        XCTAssertThrowsError(try envelope.accounts(passphrase: Data("wrong".utf8)))
        let accounts = try envelope.accounts(passphrase: pass)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("config.json")
        let old = APIAccountConfig(kind: .openRouter, name: "router", apiKey: "kept")
        let original = AppConfig(refreshIntervalMinutes: 5, enabledSubscriptions: [.codex], apiAccounts: [old])
        try ConfigStore(fileURL: url).save(original)
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        root["futureSetting"] = true
        try JSONSerialization.data(withJSONObject: root).write(to: url)
        let plan = try ImportPlan(accounts: accounts, url: url)
        XCTAssertEqual(plan.additions.map(\.kind), [.deepSeek, .customRelay, .customRelay, .customRelay])
        XCTAssertEqual(plan.additions.map(\.apiKey), ["fixture-main", "fixture-a", "fixture-b", "fixture-balance"])
        XCTAssertEqual(plan.additions[1].effectiveBaseURL, "https://relay.test/a/v1")
        XCTAssertFalse(plan.additions[2].isEnabled)
        XCTAssertEqual(plan.additions[3].userID, "42")
        XCTAssertFalse(plan.summary.joined().contains("fixture-"))
        try plan.save()
        let data = try Data(contentsOf: url)
        let saved = try JSONDecoder().decode(AppConfig.self, from: data)
        XCTAssertEqual(saved.apiAccounts, [old] + plan.additions)
        let groups = ProviderGroup.grouped(saved.apiAccounts)
        let relay = try XCTUnwrap(groups.first { $0.effectiveDisplayName == "My relay" })
        XCTAssertEqual(relay.keys.map(\.value), ["fixture-a", "fixture-b"])
        XCTAssertEqual(relay.keys.map(\.enabled), [true, false])
        XCTAssertEqual(groups.last?.keys.map(\.value), ["fixture-balance"])
        XCTAssertEqual(saved.enabledSubscriptions, [.codex])
        XCTAssertEqual(saved.refreshIntervalMinutes, 5)
        XCTAssertEqual((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["futureSetting"] as? Bool, true)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("sensitive"))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertTrue(try ImportPlan(accounts: accounts, url: url).additions.isEmpty)
    }

    func testRelayCertificateAndBalanceQuery() throws {
        let providers = try JSONDecoder().decode([BackupProvider].self, from: Data("""
          [{"chat":"https://relay.test/v1beta","key":"fixture","insecureTLS":true,
            "balanceURL":"https://relay.test/api/usage/token","balancePath":"$data.total_available / 500000"},
           {"chat":"https://relay.test/v1","key":"fixture","insecureSkipVerify":true,
            "balanceURL":"https://relay.test/wallet","balancePath":"$data.credits / 100"},
           {"chat":"https://relay.test/v1","key":"fixture","balanceURL":"https://other.test/wallet","balancePath":"$data.credits"}]
          """.utf8))
        let accounts = providers.flatMap { $0.accounts() }
        XCTAssertEqual(accounts.map(\.insecureSkipVerify), [true, true, nil])
        XCTAssertEqual(accounts[0].relayFormat, .token)
        XCTAssertEqual(accounts[1].balanceQuery?.field, "data.credits")
        XCTAssertEqual(accounts[1].balanceQuery?.divisor, "100")
        XCTAssertNil(accounts[2].balanceQuery)
    }

    func testNewAPIUserQuotaAndDedicatedCredentials() throws {
        let id = SHA256.hash(data: Data("fixture".utf8)).prefix(5).map { String(format: "%02x", $0) }.joined()
        let providers = try JSONDecoder().decode([BackupProvider].self, from: Data("""
          [{"name":"Relay","gemini":"https://relay.test/v1beta","key":"fixture",
            "balanceURL":"https://relay.test/api/usage/token","balancePath":"$data.user_quota.total_available / 500000"},
           {"name":"Work","chat":"https://relay.test/v1","key":"fixture","balanceURL":"https://relay.test/api/usage/token",
            "keyBalanceAuth":{"\(id)":{"token":"access","user":"42"}}}]
          """.utf8))
        let wallet = try XCTUnwrap(providers[0].accounts().first?.balanceQuery)
        XCTAssertEqual(wallet.field, "data.user_quota.total_available")
        XCTAssertEqual(wallet.divisor, "500000")
        let balance = try XCTUnwrap(providers[1].accounts().first(where: \.isBalanceCredential))
        XCTAssertEqual(balance.userID, "42")
        XCTAssertEqual(balance.apiKey, "access")
        XCTAssertEqual(balance.relayEndpoint(.user), "https://relay.test/api/user/self")
        XCTAssertEqual(try BalanceQuery().request(for: balance).value(forHTTPHeaderField: "Authorization"), "access")
    }

    func testRedactionAndRefusalToOverwriteChangedOrInvalidConfig() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("config.json")
        let item = APIAccountConfig(kind: .customRelay, name: "leaked-secret", apiKey: "secret", baseURL: "https://relay.test/secret")
        let plan = try ImportPlan(accounts: [item], url: url)
        XCTAssertFalse(plan.summary.joined().contains("secret"))
        try plan.save()
        let invalid = Data("corrupt".utf8)
        try invalid.write(to: url)
        XCTAssertThrowsError(try plan.save())
        XCTAssertThrowsError(try ImportPlan(accounts: [item], url: url))
        XCTAssertEqual(try Data(contentsOf: url), invalid)
    }
}
