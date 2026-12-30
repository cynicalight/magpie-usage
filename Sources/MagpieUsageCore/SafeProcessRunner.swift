import Foundation

public struct ProcessResult: Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data
    public let timedOut: Bool
}

public enum SafeProcessRunner {
    public static let defaultMaxOutputBytes = 1_048_576 // 1 MiB

    /// Resolves a CLI executable from an explicit path, an environment variable, or standard macOS/Homebrew directories.
    public static func resolveExecutable(
        name: String,
        explicitPath: String? = nil,
        envPathKey: String? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        let fm = FileManager.default

        if let explicit = explicitPath?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            let expanded = (explicit as NSString).expandingTildeInPath
            return fm.isExecutableFile(atPath: expanded) ? expanded : nil
        }

        if let envKey = envPathKey,
           let envVal = environment[envKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envVal.isEmpty
        {
            let expanded = (envVal as NSString).expandingTildeInPath
            return fm.isExecutableFile(atPath: expanded) ? expanded : nil
        }

        let home = environment["HOME"] ?? fm.homeDirectoryForCurrentUser.path
        var searchDirs: [String] = [
            "\(home)/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.cargo/bin",
            "\(home)/.npm-global/bin",
            "/usr/bin",
            "/bin"
        ]
        if let pathEnv = environment["PATH"] {
            for entry in pathEnv.split(separator: ":").map(String.init) where !entry.isEmpty {
                if !searchDirs.contains(entry) {
                    searchDirs.append(entry)
                }
            }
        }

        for dir in searchDirs {
            let candidate = (dir as NSString).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    /// Runs a command safely in a private temp directory with closed stdin, browser guards, timeout, and output cap.
    public static func run(
        executablePath: String,
        arguments: [String],
        extraEnvironment: [String: String] = [:],
        timeoutSeconds: TimeInterval = 30,
        maxOutputBytes: Int = defaultMaxOutputBytes
    ) async throws -> ProcessResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let fm = FileManager.default
                let tempDir = fm.temporaryDirectory.appendingPathComponent("magpie-usage-\(UUID().uuidString)")
                try? fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
                defer { try? fm.removeItem(at: tempDir) }

                let process = Process()
                process.executableURL = URL(fileURLWithPath: executablePath)
                process.arguments = arguments
                process.currentDirectoryURL = tempDir

                // Closed stdin so interactive prompts never hang.
                if let devNull = FileHandle(forReadingAtPath: "/dev/null") {
                    process.standardInput = devNull
                }

                var env = ProcessInfo.processInfo.environment
                // Browser-launch guards: background refreshes must never open a browser window.
                env["BROWSER"] = "/usr/bin/false"
                env["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
                env["NO_COLOR"] = "1"
                let home = env["HOME"] ?? fm.homeDirectoryForCurrentUser.path
                let existingPath = env["PATH"] ?? "/usr/bin:/bin"
                let extraPaths = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin"
                if !existingPath.contains("/opt/homebrew/bin") {
                    env["PATH"] = "\(extraPaths):\(existingPath)"
                }
                for (k, v) in extraEnvironment {
                    env[k] = v
                }
                process.environment = env

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                let buffers = LockedProcessBuffers(maxOutputBytes: maxOutputBytes)

                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    guard !chunk.isEmpty else { return }
                    buffers.appendStdout(chunk)
                }

                stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    guard !chunk.isEmpty else { return }
                    buffers.appendStderr(chunk)
                }

                do {
                    try process.run()
                } catch {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: error)
                    return
                }

                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                timer.schedule(deadline: .now() + timeoutSeconds)
                timer.setEventHandler {
                    buffers.markTimedOut()
                    if process.isRunning {
                        process.terminate()
                    }
                }
                timer.resume()

                process.waitUntilExit()
                timer.cancel()

                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil

                // Drain any remaining buffered bytes.
                let tailOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                let tailErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                buffers.appendStdout(tailOut)
                buffers.appendStderr(tailErr)

                let snapshot = buffers.snapshot()
                continuation.resume(returning: ProcessResult(
                    exitCode: process.terminationStatus,
                    stdout: snapshot.stdout,
                    stderr: snapshot.stderr,
                    timedOut: snapshot.timedOut
                ))
            }
        }
    }
}

private final class LockedProcessBuffers: @unchecked Sendable {
    private let lock = NSLock()
    private let maxOutputBytes: Int
    private var stdout = Data()
    private var stderr = Data()
    private var timedOut = false

    init(maxOutputBytes: Int) {
        self.maxOutputBytes = maxOutputBytes
    }

    func appendStdout(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.lock()
        if stdout.count < maxOutputBytes {
            stdout.append(chunk.prefix(maxOutputBytes - stdout.count))
        }
        lock.unlock()
    }

    func appendStderr(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.lock()
        if stderr.count < maxOutputBytes {
            stderr.append(chunk.prefix(maxOutputBytes - stderr.count))
        }
        lock.unlock()
    }

    func markTimedOut() {
        lock.lock()
        timedOut = true
        lock.unlock()
    }

    func snapshot() -> (stdout: Data, stderr: Data, timedOut: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (stdout, stderr, timedOut)
    }
}
