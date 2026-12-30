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

    public init(
        timestamp: Date = Date(),
        providerId: String,
        kind: ProviderKind,
        displayName: String,
        metricKey: String,
        metricLabel: String,
        value: Double,
        isPercentage: Bool,
        currency: String? = nil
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

    /// Extracts history samples from a list of live `ProviderSnapshot`s and appends them locally.
    @discardableResult
    public func record(snapshots: [ProviderSnapshot], at now: Date = Date()) throws -> [HistorySample] {
        var newSamples: [HistorySample] = []

        for snap in snapshots where snap.status == .ready {
            for win in snap.windows where !win.disabled {
                if let rem = win.remainingFraction {
                    newSamples.append(HistorySample(
                        timestamp: now,
                        providerId: snap.id,
                        kind: snap.kind,
                        displayName: snap.displayName,
                        metricKey: win.id,
                        metricLabel: "\(snap.displayName) · \(win.title)",
                        value: (rem * 100.0 * 10.0).rounded() / 10.0,
                        isPercentage: true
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

    /// Queries time series for the requested range, optionally filtered to a single provider or percentage-only mode.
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
            let points = sorted.map { HistorySeriesPoint(timestamp: $0.timestamp, value: $0.value) }
            return HistorySeries(
                id: key,
                providerId: first.providerId,
                kind: first.kind,
                label: first.metricLabel,
                isPercentage: first.isPercentage,
                currency: first.currency,
                points: points
            )
        }
        .sorted { $0.label < $1.label }
    }
}
