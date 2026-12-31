import CommonCrypto
import CryptoKit
import Foundation
import UsageInMenuCore

enum ImportFailure: String, Error {
    case backup = "Invalid or unsupported Magpie v1 backup."
    case authentication = "Incorrect passphrase or damaged backup."
    case terminal = "Enter a nonempty passphrase in an interactive terminal."
    case config = "Cannot safely read or update config.json. Check its contents and permissions."
    case restart = "Configuration saved. Please restart /Applications/UsageInMenu.app manually."
}

// yetone/magpie internal/backup/backup.go: Seal, header and Open. Only the
// unrelated usage history fields inside the authenticated JSON are gzipped.
struct BackupEnvelope: Decodable {
    let format, kdf: String
    let version, iterations: Int
    let salt, nonce, data: Data

    static func derive(passphrase: Data, salt: Data, iterations: Int) throws -> SymmetricKey {
        var bytes = Data(count: 32)
        defer { bytes.resetBytes(in: 0..<32) }
        let result = bytes.withUnsafeMutableBytes { key in
            passphrase.withUnsafeBytes { password in
                salt.withUnsafeBytes { rawSalt in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password.bindMemory(to: Int8.self).baseAddress,
                        password.count, rawSalt.bindMemory(to: UInt8.self).baseAddress, rawSalt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations),
                        key.bindMemory(to: UInt8.self).baseAddress, key.count)
                }
            }
        }
        guard result == kCCSuccess else { throw ImportFailure.authentication }
        return SymmetricKey(data: bytes)
    }

    func accounts(passphrase: Data) throws -> [APIAccountConfig] {
        guard format == "magpie-backup", version == 1, kdf == "pbkdf2-sha256",
              (100_000...10_000_000).contains(iterations), salt.count >= 16, nonce.count == 12,
              data.count >= 16 else { throw ImportFailure.backup }
        let key = try Self.derive(passphrase: passphrase, salt: salt, iterations: iterations)
        let hex = salt.map { String(format: "%02x", $0) }.joined()
        let aad = Data("\(format)/\(version)/\(kdf)/\(iterations)/\(hex)".utf8)
        let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonce), ciphertext: data.dropLast(16), tag: data.suffix(16))
        guard var plain = try? AES.GCM.open(box, using: key, authenticating: aad) else { throw ImportFailure.authentication }
        defer { plain.resetBytes(in: 0..<plain.count) }
        let contents = try JSONDecoder().decode(Contents.self, from: plain)
        guard contents.providersKeys ?? contents.keys ?? false else { return [] }
        return (contents.providers ?? []).flatMap { $0.accounts() }
    }

    // Deliberately exclude signIns, gatewayKeys, plugin and agent data.
    private struct Contents: Decodable {
        let providersKeys, keys: Bool?
        let providers: [BackupProvider]?
    }
}
