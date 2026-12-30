import Foundation
import MagpieUsageCore

struct ImportPlan {
    private struct Identity: Hashable {
        let name, base: String
        init(_ account: APIAccountConfig) {
            name = account.effectiveDisplayName.lowercased()
            var parts = URLComponents(string: account.effectiveBaseURL)
            if let host = parts?.host { parts?.host = host.lowercased() }
            if parts?.scheme == "https", parts?.port == 443 { parts?.port = nil }
            base = parts?.string ?? account.effectiveBaseURL
        }
    }

    private let url: URL
    private let original: Data?
    private let updated: Data
    let additions: [APIAccountConfig]
    let summary: [String]

    init(accounts: [APIAccountConfig], url: URL) throws {
        self.url = url
        let previous = try Self.read(url)
        original = previous
        let data = try previous ?? JSONEncoder().encode(AppConfig.default)
        let config = try JSONDecoder().decode(AppConfig.self, from: data)
        guard var root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              var entries = root["apiAccounts"] as? [[String: Any]] else { throw ImportFailure.config }
        var seen = Set(config.apiAccounts.map(Identity.init))
        additions = accounts.filter { seen.insert(Identity($0)).inserted }
        let secrets = (accounts + config.apiAccounts).map(\.apiKey).filter { !$0.isEmpty }
        summary = additions.map { account in
            let line = "\(account.effectiveDisplayName)  \(account.effectiveBaseURL)"
            let decoded = line.removingPercentEncoding ?? line
            guard !secrets.contains(where: { line.contains($0) || decoded.contains($0) }),
                  line.rangeOfCharacter(from: .controlCharacters) == nil else { return "[redacted]" }
            return line
        }
        for item in additions {
            let encoded = try JSONEncoder().encode(item)
            guard let object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else { throw ImportFailure.config }
            entries.append(object)
        }
        root["apiAccounts"] = entries
        updated = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    private static func read(_ url: URL) throws -> Data? {
        do { return try Data(contentsOf: url) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    func save() throws {
        guard !additions.isEmpty else { return }
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var pattern = dir.appendingPathComponent(".import.XXXXXX").path.utf8CString
        let fd = pattern.withUnsafeMutableBufferPointer { mkstemp($0.baseAddress!) }
        guard fd >= 0 else { throw ImportFailure.config }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { pattern.withUnsafeBufferPointer { _ = unlink($0.baseAddress!) } }
        guard fchmod(fd, 0o600) == 0 else { throw ImportFailure.config }
        try file.write(contentsOf: updated)
        try file.synchronize()
        try file.close()
        guard try Self.read(url) == original,
              pattern.withUnsafeBufferPointer({ rename($0.baseAddress!, url.path) }) == 0 else { throw ImportFailure.config }
    }
}
