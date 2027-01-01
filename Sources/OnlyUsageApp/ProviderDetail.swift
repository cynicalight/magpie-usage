import OnlyUsageCore
import SwiftUI

struct ProviderDetail: View {
    let model: UsageViewModel
    let item: ProviderSnapshot
    let usage: TokenHistory.Detail?
    let edit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 16) {
                    if !item.windows.isEmpty {
                        let primary = item.windows.first { !$0.disabled && $0.remainingFraction != nil }
                        TimelineView(.periodic(from: .now, by: 30)) { time in
                            VStack(alignment: .leading, spacing: 14) {
                                ForEach(item.windows) { window in
                                    quota(window, hero: window.id == primary?.id, now: time.date)
                                }
                            }
                        }
                    }
                    if let balance = item.balance { amount(balance) }
                    if item.status.isErrorOrUnavailable {
                        ProviderFailure(model: model, item: item)
                    } else if item.status == .idle || item.status == .loading {
                        Text(item.status == .idle ? "Not read yet" : "Refreshing…").foregroundStyle(MagpieTheme.panelLabel)
                    }
                    if let usage { ProviderTotals(usage: usage) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                account.frame(width: 192)
            }
            if let balance = item.balance, let days = balance.dailySpend {
                DailySpendChart(days: days, currency: balance.currency)
            }
            if let series = model.pacingSeries[item.id], !series.isEmpty {
                UsageCurveChartView(pacingSeries: series)
            }
        }.monospacedDigit().padding(.horizontal, 8)
    }

    private var account: some View {
        Button(action: edit) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Account")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }.foregroundStyle(MagpieTheme.panelLabel)
                if item.kind.category == .subscription {
                    let info = model.subscription(item.kind)
                    Text(info.label(masked: model.hideAccounts))
                        .font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    if let plan = info.plan { Text(plan) }
                    if let organization = info.organization, info.email != nil, !model.hideAccounts {
                        Text(organization).font(.callout)
                    }
                    if let version = info.version { Text(version).font(.callout).foregroundStyle(MagpieTheme.panelLabel) }
                } else {
                    Text(item.accountLabel ?? item.badgeText ?? item.displayName)
                        .font(.system(size: 18, weight: .semibold))
                    if item.accountLabel != nil, let plan = item.badgeText { Text(plan) }
                }
                if let source = item.sourceLabel { Text(source).font(.callout).foregroundStyle(MagpieTheme.panelLabel) }
                if item.status == .ready {
                    HStack {
                        Text("Updated")
                        Spacer()
                        Text(item.updatedAt, format: .dateTime.hour().minute())
                    }.font(.callout).foregroundStyle(MagpieTheme.panelLabel)
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true).panelTile().contentShape(Rectangle())
        }
        .help("Edit \(item.displayName)").accessibilityHint("Open provider editor")
        .contextMenu {
            Button("Refresh") { model.refreshSingle(id: item.id) }.disabled(model.refreshingIDs.contains(item.id))
            Button("Copy summary") { item.copySummary(mode: model.config.percentageMode) }
        }
    }

    private func quota(_ window: QuotaWindow, hero: Bool, now: Date) -> some View {
        let mode = model.config.percentageMode
        let remaining = mode == .remaining
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(window.shortName).fontWeight(.semibold)
                Spacer(minLength: 4)
                if window.disabled {
                    Text("Disabled")
                } else if let reset = window.resetAt, reset.timeIntervalSince1970 > 86_400 {
                    let countdown = UsageFormatters.formatResetCountdown(to: reset, now: now)
                    Text(reset > now ? "Resets in \(countdown)" : countdown)
                        .font(.callout).foregroundStyle(MagpieTheme.panelLabel).help(window.resetText(now))
                } else if let description = window.resetDescription { Text(description).font(.callout) }
            }
            if !window.disabled, let fraction = window.share(mode) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(UsageFormatters.formatPercentage(fraction))
                        .font(.system(size: hero ? 32 : 18, weight: .bold)).foregroundStyle(MagpieTheme.fg)
                    Text(remaining ? "left" : "used")
                    Spacer()
                    Text(UsageFormatters.formatPercentage(1 - fraction) + (remaining ? " used" : " left"))
                }.font(.callout).foregroundStyle(MagpieTheme.panelLabel)
                meter(fraction, color: window.quotaColor, tick: window.paceTickFraction(mode, at: now))
            }
            if let detail = window.detailText { Text(detail).font(.callout) }
        }
    }

    private func amount(_ balance: BalanceSummary) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(balance.primaryLabel).foregroundStyle(MagpieTheme.panelLabel)
            Text(UsageFormatters.formatCurrency(amount: balance.primaryAmount, currency: balance.currency))
                .font(.system(size: 26, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            if let fraction = balance.remainingFraction { meter(fraction, color: MagpieTheme.accent) }
            ForEach(balance.breakdown) { part in
                HStack { Text(part.label); Spacer(); Text(part.value).fontWeight(.semibold) }.font(.callout)
            }
        }
    }

    private func meter(_ fraction: Double, color: Color, tick: Double? = nil) -> some View {
        GeometryReader { proxy in
            Capsule().fill(MagpieTheme.fg.opacity(0.18))
            Capsule().fill(color).frame(width: proxy.size.width * fraction)
            if let tick {
                Capsule().fill(MagpieTheme.fg).frame(width: 2, height: 13)
                    .background(MagpieTheme.settingsCard, in: Capsule().inset(by: -0.75))
                    .offset(x: proxy.size.width * tick - 1, y: -3)
            }
        }.frame(height: 7).padding(.vertical, 3)
    }
}

private struct DailySpendChart: View {
    let days: [BalanceSummary.DailySpend]
    let currency: String

    var body: some View {
        let peak = days.reduce(0.0) { max($0, abs($1.amount)) }
        let date = Date.FormatStyle(timeZone: .gmt).month().day()
        VStack(alignment: .leading, spacing: 8) {
            Text("Daily spend · UTC").fontWeight(.semibold)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(days, id: \.date) { day in
                    let amount = UsageFormatters.formatCurrency(amount: day.amount, currency: currency)
                    let label = day.date.formatted(date) + " · " + amount
                    let ratio = peak > 0 ? abs(day.amount) / peak : 0
                    RoundedRectangle(cornerRadius: 3)
                        .fill(day.amount < 0 ? MagpieTheme.paceGreen : MagpieTheme.fg.opacity(0.35 + ratio * 0.65))
                        .frame(height: max(2, ratio * 62)).frame(height: 62, alignment: .bottom)
                        .contentShape(Rectangle()).accessibilityLabel(label).help(label)
                }
            }
            HStack {
                if let first = days.first { Text(first.date, format: date) }
                Spacer()
                if days.count > 1, let last = days.last { Text(last.date, format: date) }
            }.font(.caption).foregroundStyle(MagpieTheme.panelLabel)
        }
    }
}

struct ProviderFailure: View {
    let model: UsageViewModel
    let item: ProviderSnapshot
    var masked = false
    var showAccount = false

    private var reason: String {
        switch item.status {
        case .error(let message): message
        case .unavailable(let reason, let hint): [reason, hint].compactMap { $0 }.joined(separator: " ")
        default: ""
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            let prefix = showAccount ? (item.accountLabel ?? item.displayName) + ": " : ""
            Text(masked ? "Refresh failed" : prefix + reason)
                .font(.callout).foregroundStyle(MagpieTheme.panelLabel)
                .lineLimit(item.kind.category == .apiBalance ? 1 : nil)
            PanelAction(symbol: "arrow.clockwise", title: masked ? "Retry" : "Retry \(item.displayName)",
                        busy: model.refreshingIDs.contains(item.id), size: 22) {
                model.refreshSingle(id: item.id)
            }
        }
    }
}
