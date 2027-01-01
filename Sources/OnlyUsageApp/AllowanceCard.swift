import OnlyUsageCore
import SwiftUI

extension ProviderSnapshot {
    var accountLabel: String? {
        guard kind.category == .apiBalance, let split = displayName.range(of: " · ") else { return nil }
        return String(displayName[split.upperBound...])
    }
}

struct AllowanceCard: View, Equatable {
    let model: UsageViewModel
    let snapshot: ProviderSnapshot
    let icon: ProviderIcon?
    let busy: Bool

    init(model: UsageViewModel, snapshot: ProviderSnapshot) {
        self.model = model
        self.snapshot = snapshot
        icon = model.config.icon(for: snapshot)
        busy = model.refreshingIDs.contains(snapshot.id)
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.model === rhs.model && lhs.snapshot == rhs.snapshot && lhs.icon == rhs.icon && lhs.busy == rhs.busy
    }

    @State private var hovering = false

    var body: some View {
        if let balance = snapshot.balance {
            let amount = UsageFormatters.formatCurrency(amount: balance.primaryAmount, currency: balance.currency)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    ProviderBrandIconView(kind: snapshot.kind, size: 17, brand: BrandIconLoader.custom(icon))
                        .help(snapshot.providerName).accessibilityLabel(snapshot.providerName)
                    Spacer(minLength: 0)
                    if balance.isSpendOnly {
                        Text(balance.primaryLabel).lineLimit(1).minimumScaleFactor(0.85).help(snapshot.displayName)
                    } else if let account = snapshot.accountLabel {
                        Text(account).lineLimit(1).minimumScaleFactor(0.85).help(account)
                    }
                }.frame(height: 17)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(amount).font(.system(size: 15, weight: .semibold)).foregroundStyle(MagpieTheme.fg)
                    if !balance.isSpendOnly && balance.primaryLabel != "Balance" { Text(balance.primaryLabel) }
                    Spacer(minLength: 0)
                    PanelAction(symbol: "arrow.clockwise", title: "Refresh \(snapshot.displayName)", busy: busy, size: 18) {
                        model.refreshSingle(id: snapshot.id)
                    }.opacity(hovering || busy ? 1 : 0).frame(height: 14)
                }.lineLimit(1).minimumScaleFactor(0.75)
            }
            .font(.system(size: 11)).monospacedDigit().foregroundStyle(MagpieTheme.panelLabel)
            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12).padding(.vertical, 10).panelTile()
            .onHover { hovering = $0 }
            .contextMenu {
                Button("Refresh \(snapshot.displayName)") { model.refreshSingle(id: snapshot.id) }.disabled(busy)
                Button("Copy summary") { snapshot.copySummary() }
            }
        }
    }
}

extension ProviderSnapshot {
    func copySummary(mode: PercentageDisplayMode = .remaining) {
        let values = windows.map { $0.title + ": " + UsageFormatters.formatPercentage($0.share(mode)) }
        let amount = balance.map { UsageFormatters.formatCurrency(amount: $0.primaryAmount, currency: $0.currency) }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(([displayName] + values + [amount].compactMap { $0 }).joined(separator: "\n"), forType: .string)
    }
}

extension QuotaWindow {
    var shortName: String {
        if let shortLabel, shortLabel.hasPrefix("AGY "), let span = shortLabel.split(separator: " ").last, span.first?.isNumber == true {
            return String(shortLabel.dropFirst(4).dropLast(span.count + 1)) + " · " + span
        }
        if id == "primary", windowDurationSeconds == 18000 { return "5h" }
        if id == "secondary", windowDurationSeconds == 604800 { return "7d" }
        return title
    }

    func resetText(_ now: Date) -> String {
        guard let clock = UsageFormatters.formatResetClock(resetAt, now: now) else { return resetDescription ?? UsageFormatters.formatResetCountdown(to: resetAt, now: now) }
        return clock + " · " + UsageFormatters.formatResetCountdown(to: resetAt, now: now)
    }
}

struct CycleSpark: View {
    let series: PacingSeries
    let mode: PercentageDisplayMode
    @State private var reading: PacingPoint?

    var body: some View {
        let color = series.isOverPace ? MagpieTheme.paceAmber : MagpieTheme.paceGreen
        let delta = series.deltaPercent(mode)
        HStack(spacing: 10) {
            Canvas { context, size in
                let w = size.width - 8, h = size.height - 8
                func point(_ elapsed: Double, _ used: Double) -> CGPoint {
                    CGPoint(x: 4 + w * elapsed / 100, y: 4 + h * (mode == .remaining ? used : 100 - used) / 100)
                }
                let start = point(0, 0), end = point(100, 100)
                var baseline = Path()
                baseline.move(to: start)
                baseline.addLine(to: end)
                context.stroke(baseline, with: .color(MagpieTheme.fg2.opacity(0.72)),
                               style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))

                var line = Path()
                line.move(to: start)
                for sample in series.points {
                    line.addLine(to: point(sample.elapsedPercent, sample.usedPercent))
                }
                let tip = point(series.currentElapsedPercent, series.currentUsedPercent)
                var area = line
                area.addLine(to: CGPoint(x: tip.x, y: h + 4))
                area.addLine(to: CGPoint(x: start.x, y: h + 4))
                area.closeSubpath()
                context.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.32), color.opacity(0.035)]),
                                                          startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                context.addFilter(.shadow(color: color.opacity(0.52), radius: 3))
                context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                let dot = Path(ellipseIn: CGRect(x: tip.x - 3, y: tip.y - 3, width: 6, height: 6))
                context.stroke(dot, with: .color(MagpieTheme.settingsCard), lineWidth: 2)
                context.fill(dot, with: .color(color))
            }.frame(height: 35)
            .overlay {
                GeometryReader { proxy in
                    Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                        guard case .active(let point) = phase else { reading = nil; return }
                        let percent = (point.x - 4) * 100 / max(proxy.size.width - 8, 1)
                        reading = series.points.min { abs($0.elapsedPercent - percent) < abs($1.elapsedPercent - percent) }
                    }
                }
            }
            VStack(alignment: .trailing, spacing: 2) {
                if let reading {
                    Text(reading.timestamp, format: .dateTime.hour().minute()).font(.system(size: 9))
                    Text(UsageFormatters.formatPercentage((mode == .remaining ? 100 - reading.usedPercent : reading.usedPercent) / 100))
                } else {
                    Text(series.label.split(separator: " ").last.map(String.init) ?? "").font(.system(size: 10)).foregroundStyle(MagpieTheme.panelLabel)
                    Text(String(format: "%+d%%", delta)).fontWeight(.bold).foregroundStyle(color)
                }
            }.font(.system(size: 12, weight: .semibold)).monospacedDigit().frame(width: 50, alignment: .trailing)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .help("\(series.label) · \(Int(series.currentUsedPercent.rounded()))% used · \(Int(series.currentElapsedPercent.rounded()))% elapsed")
        .accessibilityElement(children: .combine)
        .accessibilityLabel(series.label)
        .accessibilityValue(String(format: "%+d%%", delta))
    }
}
