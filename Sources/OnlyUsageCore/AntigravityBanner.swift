import Darwin
import Foundation

/// One attempt per CLI per launch, including failures. A confirmed sign-out clears the result.
actor AntigravityBanner {
    static let shared = AntigravityBanner()
    private var attempts: [String: Task<SubscriptionAccount?, Never>] = [:]

    func forget(_ path: String) { attempts[path] = nil }

    func account(at path: String) async -> SubscriptionAccount? {
        if let pending = attempts[path] { return await pending.value }
        let pending = Task.detached(priority: .utility) { () -> SubscriptionAccount? in
            guard let directory = Self.workspace(home: FileManager.default.homeDirectoryForCurrentUser) else { return nil }
            return Self.capture(path: path, directory: directory)
        }
        attempts[path] = pending
        return await pending.value
    }

    static func workspace(home: URL) -> URL? {
        struct Settings: Decodable { let trustedWorkspaces: [String] }
        let url = home.appending(path: ".gemini/antigravity-cli/settings.json")
        guard let data = try? Data(contentsOf: url), let settings = try? JSONDecoder().decode(Settings.self, from: data) else { return nil }
        // agy requires an exact trust match, even for an empty subdirectory. Never grant trust.
        for path in settings.trustedWorkspaces where path.hasPrefix(home.path + "/") {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            guard directory.resolvingSymlinksInPath().path == path,
                  let info = try? directory.resourceValues(forKeys: [.isDirectoryKey, .volumeIsLocalKey]),
                  info.isDirectory == true, info.volumeIsLocal == true else { continue }
            let files = [".gemini", ".agents", ".antigravity", ".env", ".mcp.json"]
            if !files.contains(where: { FileManager.default.fileExists(atPath: directory.appending(path: $0).path) }) {
                return directory
            }
        }
        return nil
    }

    static func parse(_ output: String) -> SubscriptionAccount? {
        let screen = output.replacing(/\u{1B}(?:\][^\u{7}\u{1B}]*(?:\u{7}|\u{1B}\\)|\[[0-?]*[ -\/]*[@-~]|[@-_])/, with: "")
        // The CLI first draws “not signed in” even for a valid session. Only the versioned
        // banner and its adjacent account line identify a completed sign-in.
        guard !screen.contains("Do you trust the contents"),
              let title = screen.matches(of: /Antigravity CLI v?\d+\.\d+\.\d+/).last else { return nil }
        let header = screen[title.range.upperBound...].split(whereSeparator: \.isNewline).prefix(3)
        guard let line = header.first(where: { $0.contains("@") }),
              let match = line.firstMatch(of: /(?:^|[\s│])([A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,})(?:$|[\s│·])/),
              !line[..<match.range.lowerBound].contains("/") else { return nil }
        var account = SubscriptionAccount()
        account.email = String(match.1)
        account.signedIn = true
        for row in header {
            if let tier = row.firstMatch(of: /\b(?:(?:Google )?AI (?:Ultra|Pro|Plus|Premium)|Google One AI Premium)\b/) {
                account.plan = String(tier.0)
                break
            }
        }
        return account
    }

    /// Called only after authenticated `usage --json`. The PTY master is never written to.
    static func capture(path: String, directory: URL, timeout: TimeInterval = 5) -> SubscriptionAccount? {
        var master: Int32 = -1, slave: Int32 = -1
        var size = winsize(ws_row: 46, ws_col: 150, ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&master, &slave, nil, nil, &size) == 0 else { return nil }
        let pid = spawn(path: path, directory: directory, slave: slave)
        close(slave)
        guard let pid else { close(master); return nil }
        defer {
            kill(-pid, SIGTERM)
            close(master)
            // Keep the leader unreaped until the group is signalled, preventing PID reuse.
            var status = siginfo_t()
            for _ in 0..<25 {
                if waitid(P_PID, id_t(pid), &status, WEXITED | WNOHANG | WNOWAIT) == 0, status.si_pid == pid { break }
                usleep(10_000)
            }
            kill(-pid, SIGKILL)
            while waitpid(pid, nil, 0) == -1 && errno == EINTR {}
        }
        var descriptor = pollfd(fd: master, events: Int16(POLLIN), revents: 0)
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var bytes = [UInt8](repeating: 0, count: 8192)
        var output = Data()
        while output.count < 65_536 {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0, poll(&descriptor, 1, Int32(remaining * 1000)) > 0 else { break }
            let count = read(master, &bytes, bytes.count)
            guard count > 0 else { break }
            output.append(contentsOf: bytes.prefix(count))
            let text = String(decoding: output, as: UTF8.self)
            if text.contains("Do you trust the contents") || text.contains("Open your browser") { break }
            // Do not accept a partial domain if a PTY read split the address.
            if let at = text.lastIndex(of: "@"), text[at...].contains(where: \.isNewline),
               let account = parse(text) { return account }
        }
        return nil
    }

    private static func spawn(path: String, directory: URL, slave: Int32) -> pid_t? {
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { return nil }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attributes) == 0 else { return nil }
        defer { posix_spawnattr_destroy(&attributes) }
        guard posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0,
              posix_spawnattr_setpgroup(&attributes, 0) == 0,
              posix_spawn_file_actions_addchdir(&actions, directory.path) == 0 else { return nil }
        for fd: Int32 in 0...2 {
            guard posix_spawn_file_actions_adddup2(&actions, slave, fd) == 0 else { return nil }
        }
        var environment = ProcessInfo.processInfo.environment.filter { ["HOME", "USER", "TMPDIR", "LANG"].contains($0.key) }
        environment["PATH"] = "/usr/bin:/bin"
        environment["TERM"] = "xterm-256color"
        environment["BROWSER"] = "/usr/bin/true"
        environment["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
        var env = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        var args = [strdup(path), nil]
        defer { env.forEach { free($0) }; free(args[0]) }
        var pid: pid_t = 0
        guard posix_spawn(&pid, path, &actions, &attributes, &args, &env) == 0 else { return nil }
        return pid
    }
}
