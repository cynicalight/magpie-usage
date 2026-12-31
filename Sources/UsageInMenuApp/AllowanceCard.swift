import UsageInMenuCore
import SwiftUI

extension ProviderSnapshot {
    var providerName: String {
        guard kind.category == .apiBalance, let split = displayName.range(of: " · ") else { return displayName }
        return String(displayName[..<split.lowerBound])
    }

    var accountLabel: String? {
        guard kind.category == .apiBalance, let split = displayName.range(of: " · ") else { return nil }
        return String(displayName[split.upperBound...])
    }
}

/// Magpie's panelQuotaCard / compactCard, with the same account and refresh target in both modes.
struct AllowanceCard: View, Equatable {
    let model: UsageViewModel
    let snapshot: ProviderSnapshot
    let balanceOnly: Bool
    let icon: ProviderIcon?
    let busy: Bool
    let mode: PercentageDisplayMode
    let minimal: Bool

    init(model: UsageViewModel, snapshot: ProviderSnapshot, balanceOnly: Bool) {
        self.model = model
        self.snapshot = snapshot
        self.balanceOnly = balanceOnly
        icon = model.config.icon(for: snapshot)
        busy = model.refreshingIDs.contains(snapshot.id)
        mode = model.config.percentageMode
        minimal = model.config.panelCompact == true
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.model === rhs.model && lhs.snapshot == rhs.snapshot && lhs.balanceOnly == rhs.balanceOnly && lhs.icon == rhs.icon &&
            lhs.busy == rhs.busy && lhs.mode == rhs.mode && lhs.minimal == rhs.minimal
    }
    @State private var hovering = false
    private var windows: [QuotaWindow] { snapshot.windows }

    private func marker(_ window: QuotaWindow, at now: Date) -> Double? {
        window.elapsedFraction(at: now).map { mode == .remaining ? 1 - $0 : $0 }
    }

    var body: some View {
        if windows.isEmpty {
            content(at: .now)
        } else {
            TimelineView(.periodic(from: .now, by: 30)) { time in content(at: time.date) }
        }
    }

    private func content(at date: Date) -> some View {
        Group {
            VStack(alignment: .leading, spacing: minimal && !balanceOnly ? 5 : 4) {
                if snapshot.isBalanceCard {
                    HStack(spacing: 4) {
                        ProviderBrandIconView(kind: snapshot.kind, size: 17, brand: BrandIconLoader.custom(icon))
                            .help(snapshot.providerName).accessibilityLabel(snapshot.providerName)
                        Spacer(minLength: 0)
                        if let account = snapshot.accountLabel {
                            Text(account).lineLimit(1).truncationMode(.tail).help(account)
                        }
                    }.frame(height: 17)
                } else if snapshot.kind.category == .apiBalance && snapshot.status.isErrorOrUnavailable {
                    if snapshot.accountLabel != nil { who }
                    HStack(spacing: 3) {
                        Text("Temporarily unavailable — hover for details").lineLimit(1).help(status)
                        refresh
                    }
                } else if minimal && !windows.isEmpty {
                    HStack(spacing: 2) { who; refresh }.padding(.bottom, 2)
                    compactRows(date)
                } else {
                    detailed(date)
                }
                if let balance = snapshot.balance { amount(balance) }
            }
            .font(.system(size: 11)).monospacedDigit().foregroundStyle(MagpieTheme.panelLabel)
            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .panelTile()
            .onHover { hovering = $0 }
            .contextMenu {
                Button("Refresh \(snapshot.displayName)") { model.refreshSingle(id: snapshot.id) }.buttonStyle(.plain).disabled(busy)
                Button("Copy summary") {
                    let values = windows.map { $0.title + ": " + UsageFormatters.formatPercentage($0.share(mode)) }
                    let amount = snapshot.balance.map { UsageFormatters.formatCurrency(amount: $0.primaryAmount, currency: $0.currency) }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(([snapshot.displayName] + values + [amount].compactMap { $0 }).joined(separator: "\n"), forType: .string)
                }.buttonStyle(.plain)
            }
        }
    }

    private var who: some View {
        Text(snapshot.accountLabel ?? snapshot.displayName).font(.system(size: 12.5)).foregroundStyle(MagpieTheme.fg).help(snapshot.sourceLabel ?? snapshot.displayName)
    }

    private var refresh: some View {
        PanelAction(symbol: "arrow.clockwise", title: "Refresh \(snapshot.displayName)", busy: busy, size: 18) {
            model.refreshSingle(id: snapshot.id)
        }.opacity(hovering || busy || snapshot.status.isErrorOrUnavailable ? 1 : 0).frame(height: 14)
    }

    private var status: String {
        switch snapshot.status {
        case .idle: return busy ? "Refreshing…" : "Not read yet"
        case .loading: return "Refreshing…"
        case .error(let message), .unsupported(let message): return message
        case .unavailable(let reason, let hint): return [reason, hint].compactMap { $0 }.joined(separator: " ")
        case .ready: return "No allowance reported"
        }
    }

    private func resetLine(_ now: Date) -> String {
        guard !windows.isEmpty else { return status }
        let begun = windows.filter { !$0.disabled && ($0.usedFraction ?? 0) > 0 }
        if begun.isEmpty { return windows.allSatisfy(\.disabled) ? "Disabled" : "Not used yet" }
        return begun.enumerated().compactMap { index, window in
            guard let clock = UsageFormatters.formatResetClock(window.resetAt, now: now) else { return window.resetDescription }
            return index == 0 ? "Resets \(clock)" : "\(window.shortName) \(clock)"
        }.joined(separator: " · ")
    }

    @ViewBuilder private func detailed(_ now: Date) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                who
                HStack(spacing: 2) {
                    Text(resetLine(now)).fixedSize(horizontal: false, vertical: true)
                    refresh
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !windows.isEmpty && windows.count < 6 { rings(now) }
        }
        if windows.count >= 6 { rings(now) }
        ForEach(windows) { window in
            if let detail = window.detailText, !detail.isEmpty {
                Text((windows.count > 1 ? window.shortName + " " : "") + detail).fontWeight(.semibold).foregroundStyle(MagpieTheme.fg2)
            }
        }
    }

    private func rings(_ now: Date) -> some View {
        let gap: CGFloat = windows.count > 4 ? 7 : 12
        return Grid(horizontalSpacing: gap, verticalSpacing: 8) {
            ForEach(Array(stride(from: 0, to: windows.count, by: 5)), id: \.self) { start in
                GridRow(alignment: .top) {
                    ForEach(windows[start..<min(start + 5, windows.count)]) { window in
                        let fraction = window.share(mode)
                        let full = window.severity == .critical
                        let value = window.disabled ? "—" : UsageFormatters.formatPercentage(fraction)
                        Button(action: model.togglePercentageMode) {
                            VStack(spacing: 3) {
                                ZStack {
                                    Circle().strokeBorder((full ? MagpieTheme.amber : MagpieTheme.fg).opacity(full ? 0.18 : 0.09), lineWidth: 3)
                                    Circle().inset(by: 1.5).trim(from: 0, to: window.disabled ? 0 : fraction ?? 0)
                                        .stroke(full ? MagpieTheme.amber : MagpieTheme.fg2, lineWidth: 3).rotationEffect(.degrees(-90))
                                    if let elapsed = marker(window, at: now) {
                                        Rectangle().fill(MagpieTheme.muted).frame(width: 1, height: 5).offset(y: -15.5).rotationEffect(.degrees(elapsed * 360))
                                    }
                                    Text(value).fontWeight(.semibold).foregroundStyle(MagpieTheme.fg2)
                                }.frame(width: 34, height: 34)
                                Text(window.shortName.replacingOccurrences(of: " · ", with: "\n"))
                                    .multilineTextAlignment(.center).frame(minWidth: 34, maxWidth: 44).fixedSize(horizontal: false, vertical: true)
                            }.font(.system(size: 9.5))
                        }
                        .buttonStyle(.plain).help("\(window.title) · \(value)\n\(window.resetText(now))")
                    }
                }
            }
        }.fixedSize()
    }

    private func compactRows(_ now: Date) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 5) {
            ForEach(windows) { window in
                let fraction = window.share(mode)
                GridRow {
                    Text(window.shortName).foregroundStyle(MagpieTheme.fg2).layoutPriority(1)
                    if let fraction, !window.disabled {
                        meter(fraction, elapsed: marker(window, at: now), critical: window.severity == .critical)
                        Text(UsageFormatters.formatPercentage(fraction)).fontWeight(.semibold).foregroundStyle(MagpieTheme.fg2).gridColumnAlignment(.trailing)
                        Text(window.resetText(now)).gridColumnAlignment(.trailing)
                    } else { Text(window.disabled ? "Disabled" : "—").gridCellColumns(3) }
                }
            }
        }
    }

    private func meter(_ fraction: Double, elapsed: Double? = nil, critical: Bool = false) -> some View {
        GeometryReader { proxy in
            Capsule().fill(MagpieTheme.fg.opacity(0.09))
            Capsule().fill(critical ? MagpieTheme.amber : MagpieTheme.accent).frame(width: proxy.size.width * fraction)
            if let elapsed { MagpieTheme.muted.frame(width: 1, height: 8).offset(x: proxy.size.width * elapsed - 0.5, y: -2) }
        }.frame(minWidth: 28, minHeight: 4, maxHeight: 4)
    }

    @ViewBuilder private func amount(_ balance: BalanceSummary) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(UsageFormatters.formatCurrency(amount: balance.primaryAmount, currency: balance.currency))
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(MagpieTheme.fg)
            if balance.isSpendOnly || balance.primaryLabel != "Balance" { Text(balance.primaryLabel) }
            if snapshot.isBalanceCard {
                Spacer(minLength: 0)
                refresh
            }
        }.lineLimit(1).minimumScaleFactor(0.75)
        if !balanceOnly {
            if let share = balance.remainingFraction { meter(share) }
            ForEach(balance.breakdown) { part in
                HStack(spacing: 6) { Text(part.label); Spacer(minLength: 0); Text(part.value).fontWeight(.semibold) }
            }
        }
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
                    Text(String(format: "%+d%%", delta)).foregroundStyle(color)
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
