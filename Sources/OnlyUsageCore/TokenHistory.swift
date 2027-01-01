import Foundation

/// Local calendar days only. Never persist messages, paths or usage events.
package struct TokenHistory: Sendable, Equatable {
    package var days: [ProviderKind: [Date: Int64]] = [:]
    package init() {}

    package struct Detail {
        package let history: TokenHistory
        package let today: Date
        package let daily: [(date: Date, tokens: Int64)]
        package let total: Int64
    }

    package func detail(for kind: ProviderKind, ending now: Date = .now, calendar: Calendar = .current) -> Detail? {
        guard let samples = days[kind] else { return nil }
        let today = calendar.startOfDay(for: now)
        let total = samples.reduce(Int64(0)) { $0 + ($1.key <= today ? $1.value : 0) }
        guard total > 0 else { return nil }
        var history = TokenHistory()
        history.days[kind] = samples
        let daily = (-29...0).compactMap { offset -> (Date, Int64)? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: today) else { return nil }
            return (date, samples[date] ?? 0)
        }
        return Detail(history: history, today: today, daily: daily, total: total)
    }

    package func totals(days count: Int, ending now: Date, calendar: Calendar = .current) -> [ProviderKind: Int64] {
        let end = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: 1 - count, to: end) else { return [:] }
        return days.compactMapValues { samples in
            let total = samples.reduce(Int64(0)) { $0 + ((start...end).contains($1.key) ? $1.value : 0) }
            return total > 0 ? total : nil
        }
    }
}

/// QuotaView's per-session token counters, limited to local logs. Cache unchanged files in memory.
package actor TokenReader {
    private struct Sample {
        let day: Date
        let tokens: Int64
    }
    private struct FileUsage {
        let size: Int
        let modified: Date
        var days: [Date: Int64] = [:]
        var unique: [String: Sample] = [:]
    }
    private var cache: [URL: FileUsage] = [:]
    private var calendar = Calendar.current
    private let home: URL
    package init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }

    package func scan() -> TokenHistory {
        if calendar != Calendar.current { cache.removeAll(); calendar = .current }
        let roots: [(ProviderKind, String)] = [(.codex, ".codex/sessions"), (.codex, ".codex/archived_sessions"),
            (.claudeCode, ".claude/projects"), (.antigravity, ".gemini/antigravity-cli/brain"), (.antigravity, ".gemini/antigravity/brain")]
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        var active = Set<URL>()
        var sessions = Set<String>()
        var entries: [ProviderKind: [String: Sample]] = [:]
        var result = TokenHistory()
        for (kind, path) in roots {
            let root = home.appending(path: path)
            guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else { continue }
            for case let file as URL in files where file.pathExtension == "jsonl" {
                if Task.isCancelled { return TokenHistory() }
                let name = file.lastPathComponent
                var session = ""
                if kind == .antigravity {
                    guard name == "transcript_full.jsonl" || file.path.contains("/.system_generated/logs/chunks/transcript_full/"),
                          let index = file.pathComponents.lastIndex(of: ".system_generated"), index > 0 else { continue }
                    session = file.pathComponents[index - 1]
                } else if kind == .codex {
                    guard name.hasPrefix("rollout-"), sessions.insert(name).inserted else { continue }
                }
                guard let attrs = try? file.resourceValues(forKeys: Set(keys)), attrs.isRegularFile == true,
                      attrs.isSymbolicLink != true, let size = attrs.fileSize, let date = attrs.contentModificationDate else { continue }
                active.insert(file)
                if cache[file]?.modified != date || cache[file]?.size != size {
                    cache[file] = parse(file, kind: kind, session: session, size: size, date: date)
                }
                guard let usage = cache[file] else { continue }
                for (day, count) in usage.days { result.days[kind, default: [:]][day, default: 0] += count }
                if !usage.unique.isEmpty {
                    entries[kind, default: [:]].merge(usage.unique) { $0.tokens >= $1.tokens ? $0 : $1 }
                }
            }
        }
        cache = cache.filter { active.contains($0.key) }
        for (kind, samples) in entries {
            for sample in samples.values { result.days[kind, default: [:]][sample.day, default: 0] += sample.tokens }
        }
        return result
    }

    private func parse(_ file: URL, kind: ProviderKind, session: String, size: Int, date: Date) -> FileUsage? {
        typealias Object = [String: Any]
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        var usage = FileUsage(size: size, modified: date)
        let marker = Data((kind == .codex ? "\"token_count\"" : kind == .claudeCode ? "\"usage\"" : "\"PLANNER_RESPONSE\"").utf8)
        var previous: Int64 = 0
        let newline = Data([10])
        var start = 0
        while start < data.count {
            let end = data.range(of: newline, in: start..<data.count)?.lowerBound ?? data.count
            defer { start = end + 1 }
            guard end - start < 8_388_608, data.range(of: marker, in: start..<end) != nil,
                  let row = try? JSONSerialization.jsonObject(with: data[start..<end]) as? Object,
                  let timestamp = (row["timestamp"] ?? row["created_at"]) as? String,
                  let time = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(timestamp)) ?? (try? Date.ISO8601FormatStyle().parse(timestamp)) else { continue }
            func count(_ field: Any?) -> Int64 {
                guard let n = field as? Int64, (0...1_000_000_000_000).contains(n) else { return 0 }
                return n
            }
            let day = calendar.startOfDay(for: time)
            switch kind {
            case .codex:
                guard let payload = row["payload"] as? Object, payload["type"] as? String == "token_count",
                      let info = payload["info"] as? Object else { continue }
                let total = count((info["total_token_usage"] as? Object)?["total_tokens"])
                let last = count((info["last_token_usage"] as? Object)?["total_tokens"])
                if total == previous && total > 0 { continue }
                let delta = total > previous ? total - previous : last
                if total > 0 { previous = total }
                if delta > 0 { usage.days[day, default: 0] += delta }
            case .claudeCode:
                guard let message = row["message"] as? Object, let counters = message["usage"] as? Object,
                      let id = message["id"] as? String else { continue }
                let n = count(counters["input_tokens"]) + count(counters["output_tokens"])
                    + count(counters["cache_creation_input_tokens"]) + count(counters["cache_read_input_tokens"])
                if n > 0 { usage.unique[id] = Sample(day: day, tokens: n) }
            case .antigravity:
                guard row["type"] as? String == "PLANNER_RESPONSE", let step = row["step_index"] as? Int else { continue }
                let n = count(row["input_tokens"]) + count(row["output_tokens"]) + count(row["cache_read_tokens"])
                if n > 0 { usage.unique["\(session):\(step)"] = Sample(day: day, tokens: n) }
            default: break
            }
        }
        return usage
    }
}
