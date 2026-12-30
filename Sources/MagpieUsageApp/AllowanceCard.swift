import MagpieUsageCore
import SwiftUI

/// Magpie's panelQuotaCard / compactCard, with the same account and refresh target in both modes.
struct AllowanceCard: View {
    let model: UsageViewModel
    let snapshot: ProviderSnapshot
    let balanceOnly: Bool
    @State private var hovering = false
    @State private var inspecting = false
    private var busy: Bool { model.refreshingIDs.contains(snapshot.id) || model.isRefreshing }
    private var mode: PercentageDisplayMode { model.config.percentageMode }
    private var minimal: Bool { model.config.panelCompact == true }
    private var windows: [QuotaWindow] { snapshot.windows }

    private func marker(_ window: QuotaWindow, at now: Date) -> Double? {
        window.elapsedFraction(at: now).map { mode == .remaining ? 1 - $0 : $0 }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { time in
            VStack(alignment: .leading, spacing: minimal && !balanceOnly ? 5 : 4) {
                if balanceOnly {
                    HStack(spacing: 6) {
                        ProviderBrandIconView(kind: snapshot.kind, size: 14)
                        Text(snapshot.displayName)
                        refresh
                    }
                    if snapshot.balance == nil { Text(status) }
                } else if minimal && !windows.isEmpty {
                    HStack(spacing: 2) { who; refresh }.padding(.bottom, 2)
                    compactRows(time.date)
                } else {
                    detailed(time.date)
                }
                if let balance = snapshot.balance { amount(balance) }
            }
            .font(.system(size: 11)).monospacedDigit().foregroundStyle(MagpieTheme.muted)
            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(MagpieTheme.lineSoft, lineWidth: 1).allowsHitTesting(false))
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
        Text(snapshot.displayName).font(.system(size: 12.5)).foregroundStyle(MagpieTheme.fg).help(snapshot.sourceLabel ?? snapshot.displayName)
    }

    private var refresh: some View {
        PanelAction(symbol: "arrow.clockwise", title: "Refresh \(snapshot.displayName)", busy: busy, size: 18) {
            model.refreshSingle(id: snapshot.id)
        }.opacity(hovering || busy ? 1 : 0).frame(height: 14)
    }

    private var status: String {
        switch snapshot.status {
        case .idle: return busy ? "Refreshing…" : "Not read yet"
        case .loading: return "Refreshing…"
        case .error(let message): return message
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
        let series = model.pacingSeries.filter { $0.providerId == snapshot.id }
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
        if let first = series.first {
            Button { inspecting.toggle() } label: { CycleSpark(series: first).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("\(first.label): remaining this cycle against an even burn. Click to compare usage.")
                .accessibilityLabel("Inspect pacing for \(snapshot.displayName)")
                .popover(isPresented: $inspecting) { UsageCurveChartView(pacingSeries: series).frame(width: 400) }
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
        }
        if let share = balance.remainingFraction { meter(share) }
        ForEach(balance.breakdown) { part in
            HStack(spacing: 6) { Text(part.label); Spacer(minLength: 0); Text(part.value).fontWeight(.semibold) }
        }
    }
}

private extension QuotaWindow {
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

/// quotaSpark / sparkGap plot *remaining*, unlike the expanded used-percentage chart.
private struct CycleSpark: View {
    let series: PacingSeries

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            var diagonal = Path()
            diagonal.move(to: .zero)
            diagonal.addLine(to: CGPoint(x: w, y: h))
            // The history store inserts a synthetic origin for the expanded chart, not a reading.
            let readings = series.points.drop { $0.elapsedPercent == 0 && $0.usedPercent == 0 }
            if let first = readings.first, let last = readings.last {
                var line = Path()
                line.move(to: CGPoint(x: w * first.elapsedPercent / 100, y: h * first.usedPercent / 100))
                for point in readings.dropFirst() {
                    line.addLine(to: CGPoint(x: w * point.elapsedPercent / 100, y: h * point.usedPercent / 100))
                }
                if readings.count == 1 {
                    line.addLine(to: CGPoint(x: w * first.elapsedPercent / 100 + 0.01, y: h * first.usedPercent / 100))
                }
                var gap = line
                for p in [last, first] { gap.addLine(to: CGPoint(x: w * p.elapsedPercent / 100, y: h * p.elapsedPercent / 100)) }
                gap.closeSubpath()
                for above in [true, false] {
                    var clip = diagonal
                    clip.addLine(to: above ? CGPoint(x: w, y: 0) : CGPoint(x: 0, y: h))
                    clip.closeSubpath()
                    var layer = context
                    layer.clip(to: clip)
                    layer.fill(gap, with: .color(above ? MagpieTheme.green.opacity(0.16) : MagpieTheme.amber.opacity(0.22)))
                }
                context.stroke(line, with: .color(MagpieTheme.c1), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
            }
            context.stroke(diagonal, with: .color(MagpieTheme.c1.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }.frame(height: 30)
    }
}
