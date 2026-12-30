import Foundation

public enum HistoryTimeRange: String, Codable, Sendable, CaseIterable, Identifiable {
    case hours24 = "24h"
    case days7 = "7d"
    case days30 = "30d"

    public var id: String { rawValue }

    public var duration: TimeInterval {
        switch self {
        case .hours24: return 24 * 3600
        case .days7: return 7 * 86_400
        case .days30: return 30 * 86_400
        }
    }
}

public struct HistorySample: Codable, Sendable, Equatable {
    public let timestamp: Date
    public let providerId: String
    public let kind: ProviderKind
    public let displayName: String
    public let metricKey: String
    public let metricLabel: String
    /// For quota windows: remaining percentage (0...100). For API balances: currency amount.
    public let value: Double
    public let isPercentage: Bool
    public let currency: String?
    public let resetAt: Date?
    public let windowDurationSeconds: TimeInterval?

    public init(
        timestamp: Date = Date(),
        providerId: String,
        kind: ProviderKind,
        displayName: String,
        metricKey: String,
        metricLabel: String,
        value: Double,
        isPercentage: Bool,
        currency: String? = nil,
        resetAt: Date? = nil,
        windowDurationSeconds: TimeInterval? = nil
    ) {
        self.timestamp = timestamp
        self.providerId = providerId
        self.kind = kind
        self.displayName = displayName
        self.metricKey = metricKey
        self.metricLabel = metricLabel
        self.value = value
        self.isPercentage = isPercentage
        self.currency = currency
        self.resetAt = resetAt
        self.windowDurationSeconds = windowDurationSeconds
    }
}

public struct HistorySeriesPoint: Sendable, Equatable, Identifiable {
    public var id: Double { timestamp.timeIntervalSince1970 }
    public let timestamp: Date
    public let value: Double

    public init(timestamp: Date, value: Double) {
        self.timestamp = timestamp
        self.value = value
    }
}

public struct HistorySeries: Sendable, Equatable, Identifiable {
    public let id: String
    public let providerId: String
    public let kind: ProviderKind
    public let label: String
    public let isPercentage: Bool
    public let currency: String?
    public let points: [HistorySeriesPoint]

    public var latestValue: Double? { points.last?.value }
}

/// A single point on the diagonal burn-rate pacing curve:
/// `elapsedPercent` in [0, 100] (X-axis) and `usedPercent` in [0, 100] (Y-axis).
public struct PacingPoint: Sendable, Equatable, Identifiable {
    public var id: String { "\(Int(elapsedPercent * 100))-\(Int(usedPercent * 100))" }
    public let timestamp: Date
    public let elapsedPercent: Double
    public let usedPercent: Double

    public init(timestamp: Date, elapsedPercent: Double, usedPercent: Double) {
        self.timestamp = timestamp
        self.elapsedPercent = min(max(elapsedPercent, 0), 100)
        self.usedPercent = min(max(usedPercent, 0), 100)
    }
}

public struct PacingSeries: Sendable, Equatable, Identifiable {
    public let id: String
    public let providerId: String
    public let kind: ProviderKind
    public let label: String
    public let currentElapsedPercent: Double
    public let currentUsedPercent: Double
    public let points: [PacingPoint]

    /// > 1.0 means burning faster than even pace (above the diagonal reference line).
    public var paceRatio: Double? {
        guard currentElapsedPercent > 1.0 else { return nil }
        return currentUsedPercent / currentElapsedPercent
    }

    public var isOverPace: Bool {
        currentUsedPercent > currentElapsedPercent + 2.0
    }
}

/// Append-only local JSONL history store (`~/.config/magpie-usage/history/snapshots.jsonl`).
/// Purely local, owner-only permissions (0600), automatic 30-day retention pruning.
public struct UsageHistoryStore: Sendable {
    public let fileURL: URL
    public let maxRetentionDays: Int
    public let maxSamples: Int

    public init(
        fileURL: URL? = nil,
        maxRetentionDays: Int = 30,
        maxSamples: Int = 5_000
    ) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let home = FileManager.default.homeDirectoryForCurrentUser
            self.fileURL = home
                .appendingPathComponent(".config", isDirectory: true)
                .appendingPathComponent("magpie-usage", isDirectory: true)
                .appendingPathComponent("history", isDirectory: true)
                .appendingPathComponent("snapshots.jsonl", isDirectory: false)
        }
        self.maxRetentionDays = maxRetentionDays
        self.maxSamples = maxSamples
    }

    /// Normalizes a concise, unique chart label from provider kind, metric key, and window metadata.
    /// Automatically upgrades legacy duplicate labels like "Antigravity · Five Hour Limit Remaining".
    public static func canonicalShortLabel(
        kind: ProviderKind,
        displayName: String,
        metricKey: String,
        windowShortLabel: String? = nil,
        fallbackTitle: String? = nil
    ) -> String {
        if let explicit = windowShortLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            return explicit
        }

        let keyLower = metricKey.lowercased()
        let titleLower = (fallbackTitle ?? "").lowercased()

        if kind == .antigravity {
            let family: String
            if keyLower.contains("gemini") {
                family = "Gemini"
            } else if keyLower.contains("3p") || keyLower.contains("claude") || keyLower.contains("third") {
                family = "Claude"
            } else {
                family = metricKey
            }
            let period: String?
            if keyLower.contains("5h") || keyLower.contains("five") || titleLower.contains("five hour") || titleLower.contains("5h") {
                period = "5h"
            } else if keyLower.contains("weekly") || keyLower.contains("7d") || titleLower.contains("weekly") {
                period = "7d"
            } else {
                period = nil
            }
            return period != nil ? "AGY \(family) \(period!)" : "AGY \(family)"
        }

        let prefix: String
        switch kind {
        case .codex: prefix = "Codex"
        case .claudeCode: prefix = "Claude"
        case .geminiCLI: prefix = "Gemini"
        default: prefix = displayName
        }

        if keyLower == "primary" || titleLower.contains("5h") || titleLower.contains("session") {
            return "\(prefix) 5h"
        }
        if keyLower == "secondary" || titleLower.contains("weekly") || titleLower.contains("7d") {
            return "\(prefix) 7d"
        }
        if let fallbackTitle, !fallbackTitle.isEmpty {
            return "\(prefix) \(fallbackTitle)"
        }
        return prefix
    }

    @discardableResult
    public func record(snapshots: [ProviderSnapshot], at now: Date = Date()) throws -> [HistorySample] {
        var newSamples: [HistorySample] = []

        for snap in snapshots where snap.status == .ready {
            for win in snap.windows where !win.disabled {
                if let rem = win.remainingFraction {
                    let label = Self.canonicalShortLabel(
                        kind: snap.kind,
                        displayName: snap.displayName,
                        metricKey: win.id,
                        windowShortLabel: win.shortLabel,
                        fallbackTitle: win.title
                    )
                    newSamples.append(HistorySample(
                        timestamp: now,
                        providerId: snap.id,
                        kind: snap.kind,
                        displayName: snap.displayName,
                        metricKey: win.id,
                        metricLabel: label,
                        value: (rem * 100.0 * 10.0).rounded() / 10.0,
                        isPercentage: true,
                        resetAt: win.resetAt,
                        windowDurationSeconds: win.windowDurationSeconds
                    ))
                }
            }
            if let bal = snap.balance {
                newSamples.append(HistorySample(
                    timestamp: now,
                    providerId: snap.id,
                    kind: snap.kind,
                    displayName: snap.displayName,
                    metricKey: "balance",
                    metricLabel: snap.displayName,
                    value: bal.primaryAmount,
                    isPercentage: false,
                    currency: bal.currency
                ))
            }
        }

        guard !newSamples.isEmpty else { return [] }
        try append(samples: newSamples, now: now)
        return newSamples
    }

    public func append(samples: [HistorySample], now: Date = Date()) throws {
        guard !samples.isEmpty else { return }
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var existing = loadAll()
        existing.append(contentsOf: samples)

        let cutoff = now.addingTimeInterval(-TimeInterval(maxRetentionDays) * 86_400)
        var pruned = existing.filter { $0.timestamp >= cutoff }
        if pruned.count > maxSamples {
            pruned = Array(pruned.suffix(maxSamples))
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601

        var lines: [String] = []
        lines.reserveCapacity(pruned.count)
        for sample in pruned {
            if let data = try? encoder.encode(sample),
               let line = String(data: data, encoding: .utf8)
            {
                lines.append(line)
            }
        }
        let content = lines.joined(separator: "\n") + "\n"
        try content.write(to: fileURL, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    public func loadAll() -> [HistorySample] {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let content = try? String(contentsOf: fileURL, encoding: .utf8)
        else {
            return []
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        var result: [HistorySample] = []
        for line in content.split(separator: "\n") where !line.isEmpty {
            if let data = line.data(using: .utf8),
               let sample = try? decoder.decode(HistorySample.self, from: data)
            {
                result.append(sample)
            }
        }
        return result.sorted { $0.timestamp < $1.timestamp }
    }

    public func querySeries(
        range: HistoryTimeRange,
        providerId: String? = nil,
        percentageOnly: Bool? = nil,
        now: Date = Date()
    ) -> [HistorySeries] {
        let cutoff = now.addingTimeInterval(-range.duration)
        let samples = loadAll().filter { sample in
            guard sample.timestamp >= cutoff else { return false }
            if let providerId, sample.providerId != providerId { return false }
            if let percentageOnly, sample.isPercentage != percentageOnly { return false }
            return true
        }

        var grouped: [String: [HistorySample]] = [:]
        for sample in samples {
            let key = "\(sample.providerId)::\(sample.metricKey)"
            grouped[key, default: []].append(sample)
        }

        return grouped.compactMap { key, list in
            guard let first = list.first else { return nil }
            let sorted = list.sorted { $0.timestamp < $1.timestamp }
            let label = Self.canonicalShortLabel(
                kind: first.kind,
                displayName: first.displayName,
                metricKey: first.metricKey,
                fallbackTitle: first.metricLabel
            )
            let points = sorted.map { HistorySeriesPoint(timestamp: $0.timestamp, value: $0.value) }
            return HistorySeries(
                id: key,
                providerId: first.providerId,
                kind: first.kind,
                label: label,
                isPercentage: first.isPercentage,
                currency: first.currency,
                points: points
            )
        }
        .sorted { $0.label < $1.label }
    }

    /// Builds diagonal burn-rate pacing curves (`elapsed%` vs `used%`) for all active quota windows.
    /// Anchors each window at its cycle origin `(0%, 0%)`, includes all persisted in-cycle history samples,
    /// and terminates at the current live `(currentElapsed%, currentUsed%)` reading.
    public func queryPacingSeries(
        snapshots: [ProviderSnapshot],
        now: Date = Date()
    ) -> [PacingSeries] {
        let allSamples = loadAll()
        var byKey: [String: [HistorySample]] = [:]
        for s in allSamples where s.isPercentage {
            byKey["\(s.providerId)::\(s.metricKey)", default: []].append(s)
        }

        var result: [PacingSeries] = []
        var usedLabels: Set<String> = []

        for snap in snapshots where snap.status == .ready {
            for win in snap.windows where !win.disabled {
                guard let usedFrac = win.usedFraction else { continue }
                let duration = win.windowDurationSeconds
                    ?? QuotaWindow.inferDurationSeconds(windowHint: nil, id: win.id, title: win.title)
                    ?? (5 * 3600)

                let resetAt = win.resetAt
                let windowStart: Date
                let currentElapsed: Double
                if let resetAt, resetAt.timeIntervalSince1970 > 86_400 {
                    windowStart = resetAt.addingTimeInterval(-duration)
                    currentElapsed = min(max(now.timeIntervalSince(windowStart) / duration, 0.0), 1.0) * 100.0
                } else {
                    // Fallback when reset time is not reported: place at a mid-window reference.
                    windowStart = now.addingTimeInterval(-duration * 0.5)
                    currentElapsed = 50.0
                }
                let currentUsed = usedFrac * 100.0

                let key = "\(snap.id)::\(win.id)"
                var label = Self.canonicalShortLabel(
                    kind: snap.kind,
                    displayName: snap.displayName,
                    metricKey: win.id,
                    windowShortLabel: win.shortLabel,
                    fallbackTitle: win.title
                )
                if usedLabels.contains(label.lowercased()) {
                    label = "\(label) (\(win.id))"
                }
                usedLabels.insert(label.lowercased())

                var points: [PacingPoint] = [
                    PacingPoint(timestamp: windowStart, elapsedPercent: 0, usedPercent: 0)
                ]

                let inCycle = (byKey[key] ?? []).filter { sample in
                    sample.timestamp >= windowStart && sample.timestamp <= now
                }
                for sample in inCycle {
                    let el = min(max(sample.timestamp.timeIntervalSince(windowStart) / duration, 0.0), 1.0) * 100.0
                    let us = min(max(100.0 - sample.value, 0.0), 100.0)
                    if let last = points.last, abs(last.elapsedPercent - el) < 0.3 {
                        points[points.count - 1] = PacingPoint(timestamp: sample.timestamp, elapsedPercent: el, usedPercent: us)
                    } else {
                        points.append(PacingPoint(timestamp: sample.timestamp, elapsedPercent: el, usedPercent: us))
                    }
                }

                // Append/update current live reading so the curve always reaches `now`.
                let livePoint = PacingPoint(timestamp: now, elapsedPercent: currentElapsed, usedPercent: currentUsed)
                if let last = points.last, abs(last.elapsedPercent - currentElapsed) < 0.3 {
                    points[points.count - 1] = livePoint
                } else {
                    points.append(livePoint)
                }

                result.append(PacingSeries(
                    id: key,
                    providerId: snap.id,
                    kind: snap.kind,
                    label: label,
                    currentElapsedPercent: currentElapsed,
                    currentUsedPercent: currentUsed,
                    points: points
                ))
            }
        }

        return result
    }
}
