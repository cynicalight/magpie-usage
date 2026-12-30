import Foundation

public enum UsageFormatters {
    /// Formats a reset countdown like Magpie ("4h 12m", "2d 5h", "18m", "< 1m", "—").
    public static func formatResetCountdown(to resetDate: Date?, now: Date = Date()) -> String {
        guard let resetDate else { return "—" }
        // Pre-epoch or epoch-zero means no scheduled reset.
        guard resetDate.timeIntervalSince1970 > 86_400 else { return "—" }
        let delta = resetDate.timeIntervalSince(now)
        if delta <= 0 { return "Resetting" }
        if delta < 60 { return "< 1m" }

        let totalMinutes = Int(delta / 60)
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60

        if days > 0 {
            return hours > 0 ? "\(days)d \(hours)h" : "\(days)d"
        }
        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        return "\(minutes)m"
    }

    /// Formats the absolute reset clock time (e.g. "21:00" if today, or "Dec 31 09:00").
    public static func formatResetClock(
        _ resetDate: Date?,
        now: Date = Date(),
        calendar: Calendar = .current,
        timeZone: TimeZone = .current
    ) -> String? {
        guard let resetDate, resetDate.timeIntervalSince1970 > 86_400 else { return nil }
        guard resetDate.timeIntervalSince(now) > 0 else { return nil }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone

        if calendar.isDate(resetDate, inSameDayAs: now) {
            formatter.dateFormat = "HH:mm"
        } else {
            formatter.dateFormat = "MMM d HH:mm"
        }
        return formatter.string(from: resetDate)
    }

    /// Formats a fraction [0, 1] as integer percentage string, e.g., "78%".
    public static func formatPercentage(_ fraction: Double?) -> String {
        guard let fraction, fraction.isFinite else { return "—" }
        let clamped = min(max(fraction, 0.0), 1.0)
        return "\(Int((clamped * 100.0).rounded()))%"
    }

    /// Formats a currency amount cleanly (e.g., "$12.45", "¥84.20", "$0.0042").
    public static func formatCurrency(amount: Double, currency: String) -> String {
        let code = currency.uppercased()
        let symbol: String
        switch code {
        case "USD", "$": symbol = "$"
        case "CNY", "RMB", "¥": symbol = "¥"
        case "EUR", "€": symbol = "€"
        case "GBP", "£": symbol = "£"
        case "JPY": symbol = "¥"
        case "CREDITS": symbol = "Credits "
        default: symbol = "\(code) "
        }

        let absVal = abs(amount)
        let sign = amount < 0 ? "-" : ""
        let formatted: String
        if absVal == 0 {
            formatted = "0.00"
        } else if absVal < 0.01 {
            formatted = String(format: "%.4f", absVal)
        } else if absVal >= 1000 {
            let nf = NumberFormatter()
            nf.locale = Locale(identifier: "en_US_POSIX")
            nf.numberStyle = .decimal
            nf.minimumFractionDigits = 2
            nf.maximumFractionDigits = 2
            formatted = nf.string(from: NSNumber(value: absVal)) ?? String(format: "%.2f", absVal)
        } else {
            formatted = String(format: "%.2f", absVal)
        }
        return "\(sign)\(symbol)\(formatted)"
    }

    /// Formats relative age since last update (e.g., "Just now", "3m ago").
    public static func formatRelativeAge(from date: Date, now: Date = Date()) -> String {
        let delta = max(0, now.timeIntervalSince(date))
        if delta < 15 { return "Just now" }
        if delta < 60 { return "\(Int(delta))s ago" }
        let minutes = Int(delta / 60)
        if minutes < 60 { return "\(minutes)m ago" }
        let hours = minutes / 60
        return "\(hours)h ago"
    }

    /// Parses ISO-8601 date strings with or without fractional seconds.
    /// Returns nil for epoch-zero or pre-epoch dates (no scheduled reset).
    public static func parseResetISO8601(_ raw: String?) -> Date? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }

        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]

        guard let parsed = withFraction.date(from: trimmed) ?? plain.date(from: trimmed) else {
            return nil
        }
        // Zero / pre-epoch timestamp means no scheduled reset.
        guard parsed.timeIntervalSince1970 > 86_400 else {
            return nil
        }
        return parsed
    }
}
