import AppKit
import OnlyUsageCore

@main
struct ImportCommand {
    static let help = """
    Usage: only-usage-import [--dry-run] [backup.magpie-backup]
    Default: /tmp/magpie.magpie-backup. Enter the passphrase at the hidden terminal prompt.
    Import v1 provider API keys into ~/.config/only-usage/config.json without replacing existing accounts.
    --dry-run   Preview names and base URLs without writing files or restarting Only Usage.
    """

    static func main() async {
        do { try await run() }
        catch {
            let message = (error as? ImportFailure)?.rawValue ?? ImportFailure.backup.rawValue
            FileHandle.standardError.write(Data((message + "\n").utf8))
            exit(1)
        }
    }

    private static func unlock(_ envelope: BackupEnvelope) throws -> [APIAccountConfig] {
        var buffer = Data(count: 4096)
        defer { buffer.resetBytes(in: 0..<buffer.count) }
        let length = buffer.withUnsafeMutableBytes { bytes -> Int in
            guard let input = readpassphrase("Magpie passphrase: ", bytes.bindMemory(to: CChar.self).baseAddress,
                                             bytes.count, RPP_REQUIRE_TTY) else { return 0 }
            return strlen(input)
        }
        guard length > 0, length < buffer.count - 1 else { throw ImportFailure.terminal }
        return try envelope.accounts(passphrase: buffer.prefix(length))
    }

    @MainActor private static func run() async throws {
        let args = CommandLine.arguments.dropFirst()
        if args.contains("--help") || args.contains("-h") { print(help); return }
        let paths = args.filter { $0 != "--dry-run" }
        guard paths.count <= 1, paths.first?.hasPrefix("-") != true else { print(help); exit(2) }
        let file = URL(fileURLWithPath: paths.first ?? "/tmp/magpie.magpie-backup")
        let envelope = try JSONDecoder().decode(BackupEnvelope.self, from: Data(contentsOf: file))
        let accounts = try unlock(envelope)
        let plan: ImportPlan
        do {
            var url = ConfigStore().fileURL
            if args.contains("--dry-run") {
                let directory = url.deletingLastPathComponent()
                if !FileManager.default.fileExists(atPath: directory.path),
                   let legacy = ConfigStore.legacyDirectory(in: directory.deletingLastPathComponent()) {
                    url = legacy.appending(path: "config.json")
                }
            } else {
                try ConfigStore.migrateLegacy()
            }
            plan = try ImportPlan(accounts: accounts, url: url)
            if !args.contains("--dry-run") { try plan.save() }
        } catch { throw ImportFailure.config }
        print("\(args.contains("--dry-run") ? "Would add" : "Added") \(plan.additions.count) account(s); skipped \(accounts.count - plan.additions.count) duplicate(s).")
        for line in plan.summary { print(line) }
        guard !args.contains("--dry-run"), !plan.additions.isEmpty else { return }
        let app = URL(fileURLWithPath: "/Applications/OnlyUsage.app")
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "dev.onlyusage.app")
        for instance in running where !instance.terminate() { throw ImportFailure.restart }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while running.contains(where: { !$0.isTerminated }) {
            guard ContinuousClock.now < deadline else { throw ImportFailure.restart }
            try await Task.sleep(for: .milliseconds(100))
        }
        do { _ = try await NSWorkspace.shared.openApplication(at: app, configuration: .init()) }
        catch { throw ImportFailure.restart }
    }
}
