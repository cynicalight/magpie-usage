import MagpieUsageCore
import SwiftUI

/// 1:1 recreation of `yetone/magpie`'s `.quota-curve` / `.led-chart` smooth usage chart:
/// - Fritsch–Carlson monotone cubic spline (`curveMonotoneX`) so curves never overshoot [0, 100]
/// - Soft gradient area fill + crisp 1.8pt stroke + dashed grid & "now" guide
/// - Interactive hover crosshair & floating frosted `.qc-tip` tooltip
/// - Click-to-expand height (compact 64pt <-> expanded 144pt)
struct UsageCurveChartView: View {
    let seriesList: [HistorySeries]
    let fallbackSnapshots: [ProviderSnapshot]
    let percentageMode: PercentageDisplayMode
    @Binding var selectedRange: HistoryTimeRange

    @State private var isExpanded = false
    @State private var hoverX: CGFloat? = nil
    @State private var isHoveringPlot = false

    private let chartColors: [Color] = [
        MagpieTheme.c1,
        MagpieTheme.c2,
        MagpieTheme.c3,
        MagpieTheme.c4,
        MagpieTheme.c5,
        MagpieTheme.c6,
        MagpieTheme.c7
    ]

    /// Builds displayable percentage series from persisted history, or gracefully falls back
    /// to live snapshot baseline points on first launch.
    private var activeSeries: [DisplaySeries] {
        let now = Date()
        let pctHistory = seriesList.filter(\.isPercentage)
        if !pctHistory.isEmpty {
            return pctHistory.prefix(5).enumerated().map { idx, s in
                let pts = s.points.map { p -> (Date, Double) in
                    let val = percentageMode == .remaining ? p.value : max(0, min(100, 100.0 - p.value))
                    return (p.timestamp, val)
                }
                return DisplaySeries(
                    id: s.id,
                    label: s.label,
                    color: chartColors[idx % chartColors.count],
                    points: pts
                )
            }
        }

        // First-launch / sparse fallback: plot current live quota windows cleanly.
        var fallback: [DisplaySeries] = []
        for snap in fallbackSnapshots where snap.status == .ready {
            for win in snap.windows where !win.disabled {
                if let rem = win.remainingFraction {
                    let pct = (percentageMode == .remaining ? rem : (1.0 - rem)) * 100.0
                    let idx = fallback.count
                    fallback.append(DisplaySeries(
                        id: "\(snap.id)::\(win.id)",
                        label: "\(snap.displayName) · \(win.title)",
                        color: chartColors[idx % chartColors.count],
                        points: [(snap.updatedAt <= now ? snap.updatedAt : now, pct)]
                    ))
                    if fallback.count >= 5 { break }
                }
            }
            if fallback.count >= 5 { break }
        }
        return fallback
    }

    private var totalSampleCount: Int {
        activeSeries.reduce(0) { $0 + $1.points.count }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Header row (.qc-head)
            HStack(spacing: 6) {
                Text(percentageMode == .remaining ? "Quota Remaining" : "Quota Used")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MagpieTheme.fg2)

                if totalSampleCount <= activeSeries.count && !activeSeries.isEmpty {
                    Text("· Live baseline")
                        .font(.system(size: 10))
                        .foregroundStyle(MagpieTheme.faint)
                } else if totalSampleCount > 0 {
                    Text("· \(totalSampleCount) pts")
                        .font(.system(size: 10))
                        .foregroundStyle(MagpieTheme.faint)
                        .monospacedDigit()
                }

                Spacer()

                // Time range pills (24h / 7d / 30d)
                HStack(spacing: 2) {
                    ForEach(HistoryTimeRange.allCases) { range in
                        let on = selectedRange == range
                        Button {
                            withAnimation(.snappy(duration: 0.16)) {
                                selectedRange = range
                            }
                        } label: {
                            Text(range.rawValue)
                                .font(.system(size: 10, weight: on ? .semibold : .medium))
                                .foregroundStyle(on ? MagpieTheme.fg : MagpieTheme.muted)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: 4.5)
                                        .fill(on ? MagpieTheme.segThumb : Color.clear)
                                        .shadow(color: on ? Color.black.opacity(0.08) : .clear, radius: 1, y: 0.5)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(1.5)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(MagpieTheme.segTrack)
                )
            }

            if activeSeries.isEmpty {
                emptyChartPlaceholder
            } else {
                plotArea
                axisLabels
                legendStrip
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(MagpieTheme.card)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(MagpieTheme.line, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.035), radius: 2, y: 1)
        )
    }

    private var emptyChartPlaceholder: some View {
        VStack(spacing: 4) {
            Canvas { ctx, size in
                let yMid = size.height * 0.5
                var grid = Path()
                grid.move(to: CGPoint(x: 0, y: yMid))
                grid.addLine(to: CGPoint(x: size.width, y: yMid))
                ctx.stroke(grid, with: .color(MagpieTheme.line), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            .frame(height: 44)
            .overlay(
                Text("Refresh a subscription provider to start recording your usage curve")
                    .font(.system(size: 10.5))
                    .foregroundStyle(MagpieTheme.faint)
            )
        }
    }

    private var plotArea: some View {
        let plotHeight: CGFloat = isExpanded ? 140 : 64
        let now = Date()
        let startTime = now.addingTimeInterval(-selectedRange.duration)

        return GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let padTop: CGFloat = 5
            let padBottom: CGFloat = 5
            let innerH = max(1, h - padTop - padBottom)

            let xForDate: (Date) -> CGFloat = { date in
                let t = (date.timeIntervalSince(startTime)) / max(1, selectedRange.duration)
                return min(max(CGFloat(t), 0), 1) * w
            }
            let yForPct: (Double) -> CGFloat = { pct in
                let clamped = min(max(pct, 0), 100)
                return padTop + innerH * (1.0 - CGFloat(clamped / 100.0))
            }

            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    // 1. Subtle horizontal grid lines (100%, 50%, 0%)
                    for pct in [0.0, 50.0, 100.0] {
                        let y = yForPct(pct)
                        var p = Path()
                        p.move(to: CGPoint(x: 0, y: y))
                        p.addLine(to: CGPoint(x: size.width, y: y))
                        ctx.stroke(
                            p,
                            with: .color(MagpieTheme.line),
                            style: StrokeStyle(lineWidth: 0.8, dash: pct == 0 ? [] : [2, 3])
                        )
                    }

                    // 2. Dashed "now" indicator at right edge (.qc-now)
                    var nowLine = Path()
                    nowLine.move(to: CGPoint(x: size.width - 0.5, y: padTop))
                    nowLine.addLine(to: CGPoint(x: size.width - 0.5, y: size.height - padBottom))
                    ctx.stroke(nowLine, with: .color(MagpieTheme.faint.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [1.5, 2.5]))

                    // 3. Draw each series with Fritsch–Carlson monotone spline + gradient area fill
                    for s in activeSeries {
                        let cgPts = s.points.map { CGPoint(x: xForDate($0.0), y: yForPct($0.1)) }
                        guard !cgPts.isEmpty else { continue }

                        if cgPts.count == 1 {
                            // Single baseline point: draw a subtle horizontal dashed guide + crisp dot
                            let pt = cgPts[0]
                            var guide = Path()
                            guide.move(to: CGPoint(x: 0, y: pt.y))
                            guide.addLine(to: CGPoint(x: size.width, y: pt.y))
                            ctx.stroke(guide, with: .color(s.color.opacity(0.35)), style: StrokeStyle(lineWidth: 1.1, dash: [3, 3]))

                            let dotRect = CGRect(x: pt.x - 3.2, y: pt.y - 3.2, width: 6.4, height: 6.4)
                            ctx.fill(Path(ellipseIn: dotRect), with: .color(s.color))
                        } else {
                            let strokePath = monotoneCubicPath(points: cgPts)
                            var areaPath = strokePath
                            areaPath.addLine(to: CGPoint(x: cgPts.last!.x, y: size.height - padBottom))
                            areaPath.addLine(to: CGPoint(x: cgPts.first!.x, y: size.height - padBottom))
                            areaPath.closeSubpath()

                            let gradient = Gradient(colors: [
                                s.color.opacity(0.18),
                                s.color.opacity(0.01)
                            ])
                            ctx.fill(
                                areaPath,
                                with: .linearGradient(
                                    gradient,
                                    startPoint: CGPoint(x: 0, y: padTop),
                                    endPoint: CGPoint(x: 0, y: size.height - padBottom)
                                )
                            )
                            ctx.stroke(
                                strokePath,
                                with: .color(s.color),
                                style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
                            )

                            // Terminal live dot
                            if let last = cgPts.last {
                                let dotRect = CGRect(x: last.x - 2.6, y: last.y - 2.6, width: 5.2, height: 5.2)
                                ctx.fill(Path(ellipseIn: dotRect), with: .color(s.color))
                            }
                        }
                    }

                    // 4. Hover crosshair (.qc-hot)
                    if isHoveringPlot, let hx = hoverX {
                        var cursor = Path()
                        cursor.move(to: CGPoint(x: hx, y: padTop))
                        cursor.addLine(to: CGPoint(x: hx, y: size.height - padBottom))
                        ctx.stroke(cursor, with: .color(MagpieTheme.muted.opacity(0.7)), style: StrokeStyle(lineWidth: 1))
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let loc):
                        isHoveringPlot = true
                        hoverX = min(max(loc.x, 0), w)
                    case .ended:
                        isHoveringPlot = false
                        hoverX = nil
                    }
                }
                .onTapGesture {
                    withAnimation(.snappy(duration: 0.18)) {
                        isExpanded.toggle()
                    }
                }

                // 5. Floating frosted tooltip (.qc-tip)
                if isHoveringPlot, let hx = hoverX {
                    let hoveredDate = startTime.addingTimeInterval(Double(hx / max(1, w)) * selectedRange.duration)
                    let rows = nearestValues(at: hoveredDate)
                    if !rows.isEmpty {
                        hoverTooltip(date: hoveredDate, rows: rows)
                            .offset(
                                x: hx > w * 0.52 ? max(4, hx - 168) : min(w - 168, hx + 10),
                                y: 2
                            )
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .frame(height: plotHeight)
    }

    private func hoverTooltip(date: Date, rows: [(label: String, color: Color, value: Double)]) -> some View {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = selectedRange == .hours24 ? "HH:mm" : "MMM d HH:mm"

        return VStack(alignment: .leading, spacing: 3) {
            Text(df.string(from: date))
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(MagpieTheme.fg)
                .monospacedDigit()

            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(row.color)
                        .frame(width: 6.5, height: 6.5)
                    Text(row.label)
                        .font(.system(size: 10))
                        .foregroundStyle(MagpieTheme.fg2)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text("\(Int(row.value.rounded()))%")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(MagpieTheme.fg)
                        .monospacedDigit()
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(width: 158)
        .background(
            RoundedRectangle(cornerRadius: 8.5)
                .fill(MagpieTheme.popBg)
                .overlay(
                    RoundedRectangle(cornerRadius: 8.5)
                        .strokeBorder(MagpieTheme.line, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.18), radius: 10, y: 4)
        )
    }

    private var axisLabels: some View {
        let now = Date()
        let start = now.addingTimeInterval(-selectedRange.duration)
        let mid = now.addingTimeInterval(-selectedRange.duration / 2.0)
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = selectedRange == .hours24 ? "HH:mm" : "MMM d"

        return HStack {
            Text(df.string(from: start))
            Spacer()
            Text(df.string(from: mid))
            Spacer()
            Text("Now")
        }
        .font(.system(size: 9.5))
        .foregroundStyle(MagpieTheme.faint)
        .monospacedDigit()
    }

    private var legendStrip: some View {
        FlowLegendLayout(spacing: 10, rowSpacing: 4) {
            ForEach(activeSeries) { s in
                HStack(spacing: 4.5) {
                    Circle()
                        .fill(s.color)
                        .frame(width: 6.5, height: 6.5)
                    Text(s.label)
                        .font(.system(size: 10))
                        .foregroundStyle(MagpieTheme.muted)
                        .lineLimit(1)
                    if let last = s.points.last?.1 {
                        Text("\(Int(last.rounded()))%")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(MagpieTheme.fg2)
                            .monospacedDigit()
                    }
                }
            }
        }
    }

    private func nearestValues(at date: Date) -> [(label: String, color: Color, value: Double)] {
        activeSeries.compactMap { s in
            guard let nearest = s.points.min(by: { abs($0.0.timeIntervalSince(date)) < abs($1.0.timeIntervalSince(date)) }) else {
                return nil
            }
            return (s.label, s.color, nearest.1)
        }
    }

    /// Fritsch–Carlson monotone cubic spline (identical to Magpie's `ledCurve` / d3 `curveMonotoneX`).
    private func monotoneCubicPath(points ps: [CGPoint]) -> Path {
        var path = Path()
        let n = ps.count
        guard n > 0 else { return path }
        path.move(to: ps[0])
        if n == 1 { return path }
        if n == 2 {
            path.addLine(to: ps[1])
            return path
        }

        var slopes = [CGFloat](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) {
            let dx = max(0.001, ps[i + 1].x - ps[i].x)
            slopes[i] = (ps[i + 1].y - ps[i].y) / dx
        }

        var tangents = [CGFloat](repeating: 0, count: n)
        for i in 1..<(n - 1) {
            let h0 = max(0.001, ps[i].x - ps[i - 1].x)
            let h1 = max(0.001, ps[i + 1].x - ps[i].x)
            let p = (slopes[i - 1] * h1 + slopes[i] * h0) / (h0 + h1)
            if slopes[i - 1] * slopes[i] <= 0 {
                tangents[i] = 0
            } else {
                let sign: CGFloat = slopes[i - 1] >= 0 ? 1 : -1
                tangents[i] = sign * min(abs(slopes[i - 1]), abs(slopes[i]), abs(p) / 2.0)
            }
        }
        tangents[0] = (3 * slopes[0] - tangents[1]) / 2.0
        tangents[n - 1] = (3 * slopes[n - 2] - tangents[n - 2]) / 2.0

        for i in 0..<(n - 1) {
            let a = ps[i]
            let b = ps[i + 1]
            let dx = (b.x - a.x) / 3.0
            let c1 = CGPoint(x: a.x + dx, y: a.y + dx * tangents[i])
            let c2 = CGPoint(x: b.x - dx, y: b.y - dx * tangents[i + 1])
            path.addCurve(to: b, control1: c1, control2: c2)
        }
        return path
    }

    private struct DisplaySeries: Identifiable {
        let id: String
        let label: String
        let color: Color
        let points: [(Date, Double)]
    }
}

/// Compact wrapping flow layout for Magpie's `.qc-legend` items.
private struct FlowLegendLayout: Layout {
    var spacing: CGFloat = 10
    var rowSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 400
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0

        for sub in subviews {
            let sz = sub.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW {
                x = 0
                y += rowH + rowSpacing
                rowH = 0
            }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
        return CGSize(width: maxW, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowH: CGFloat = 0

        for sub in subviews {
            let sz = sub.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX {
                x = bounds.minX
                y += rowH + rowSpacing
                rowH = 0
            }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}
