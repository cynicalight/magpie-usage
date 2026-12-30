import MagpieUsageCore
import SwiftUI

/// Diagonal Burn-Rate Pacing Curve (对角线节奏曲线) inspired by `yetone/magpie`'s `.quota-curve` / `.qc-even`:
/// - X-axis: Elapsed time in current quota cycle (`0% → 100%`)
/// - Y-axis: Used quota percentage (`0% → 100%`)
/// - Dashed diagonal from `(0%, 0%)` to `(100%, 100%)` = even burn pace (`1.0×`)
/// - Above diagonal = burning faster than even pace (warning); below diagonal = healthy headroom
/// - Solid opaque hover tooltip rendered at highest zIndex and strictly clamped inside the plot frame (zero overlap)
struct UsageCurveChartView: View {
    let pacingSeries: [PacingSeries]

    @State private var isExpanded = false
    @State private var hoverFractionX: CGFloat? = nil

    private let seriesPalette: [Color] = [
        MagpieTheme.c1,
        MagpieTheme.c2,
        MagpieTheme.c3,
        MagpieTheme.c4,
        MagpieTheme.c5,
        MagpieTheme.c6,
        MagpieTheme.c7
    ]

    private var visibleSeries: [PacingSeries] {
        Array(pacingSeries.prefix(6))
    }

    private var hasOverPace: Bool {
        visibleSeries.contains(where: \.isOverPace)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            headerRow

            if visibleSeries.isEmpty {
                emptyPlaceholder
            } else {
                pacingPlotArea
                xAxisRow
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
                        .strokeBorder(MagpieTheme.cardBorder, lineWidth: 0.5)
                )
        )
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(spacing: 6) {
            Text("Burn Pacing")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(MagpieTheme.fg)

            if !visibleSeries.isEmpty {
                Text(hasOverPace ? "· Above pace" : "· On pace")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(hasOverPace ? MagpieTheme.amber : MagpieTheme.green)
            }

            Spacer()

            Button {
                withAnimation(.snappy(duration: 0.16)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 9))
                    Text(isExpanded ? "Compact" : "Expand")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(MagpieTheme.muted)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(MagpieTheme.pill))
            }
            .buttonStyle(.plain)
        }
    }

    private var emptyPlaceholder: some View {
        Text("Refresh a subscription provider to plot burn pacing against the even-pace diagonal.")
            .font(.system(size: 10.5))
            .foregroundStyle(MagpieTheme.faint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 14)
    }

    // MARK: - Plot Area (Left Y-Axis + Canvas + Clamped Opaque Tooltip)

    private var pacingPlotArea: some View {
        let plotHeight: CGFloat = isExpanded ? 168 : 108
        let yAxisWidth: CGFloat = 28

        return HStack(alignment: .top, spacing: 6) {
            // Crisp Y-axis ticks (100%, 50%, 0%)
            VStack {
                Text("100%")
                Spacer()
                Text("50%")
                Spacer()
                Text("0%")
            }
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(MagpieTheme.faint)
            .monospacedDigit()
            .frame(width: yAxisWidth, height: plotHeight, alignment: .trailing)

            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let h = max(1, geo.size.height)
                let pad: CGFloat = 5
                let innerW = max(1, w - pad * 2)
                let innerH = max(1, h - pad * 2)

                let xForPct: (Double) -> CGFloat = { pct in
                    pad + innerW * CGFloat(min(max(pct, 0), 100) / 100.0)
                }
                let yForPct: (Double) -> CGFloat = { pct in
                    pad + innerH * (1.0 - CGFloat(min(max(pct, 0), 100) / 100.0))
                }

                ZStack(alignment: .topLeading) {
                    Canvas { ctx, size in
                        // 1. Subtle horizontal & vertical grid (0%, 50%, 100%)
                        for pct in [0.0, 50.0, 100.0] {
                            let y = yForPct(pct)
                            var hLine = Path()
                            hLine.move(to: CGPoint(x: pad, y: y))
                            hLine.addLine(to: CGPoint(x: size.width - pad, y: y))
                            ctx.stroke(
                                hLine,
                                with: .color(MagpieTheme.line),
                                style: StrokeStyle(lineWidth: 0.75, dash: pct == 0 ? [] : [2, 3])
                            )
                        }
                        let xMid = xForPct(50.0)
                        var vMid = Path()
                        vMid.move(to: CGPoint(x: xMid, y: pad))
                        vMid.addLine(to: CGPoint(x: xMid, y: size.height - pad))
                        ctx.stroke(vMid, with: .color(MagpieTheme.lineSoft), style: StrokeStyle(lineWidth: 0.75, dash: [2, 3]))

                        // 2. Subtle amber wash above the diagonal (over-pace zone)
                        var fastZone = Path()
                        fastZone.move(to: CGPoint(x: xForPct(0), y: yForPct(0)))
                        fastZone.addLine(to: CGPoint(x: xForPct(0), y: yForPct(100)))
                        fastZone.addLine(to: CGPoint(x: xForPct(100), y: yForPct(100)))
                        fastZone.closeSubpath()
                        ctx.fill(fastZone, with: .color(MagpieTheme.amber.opacity(0.035)))

                        // 3. Diagonal even-pace reference line (.qc-even): (0%, 0%) -> (100%, 100%)
                        var diag = Path()
                        diag.move(to: CGPoint(x: xForPct(0), y: yForPct(0)))
                        diag.addLine(to: CGPoint(x: xForPct(100), y: yForPct(100)))
                        ctx.stroke(
                            diag,
                            with: .color(MagpieTheme.muted.opacity(0.55)),
                            style: StrokeStyle(lineWidth: 1.1, dash: [3.5, 3.5])
                        )

                        // 4. Draw each window's pacing curve from cycle start (0,0) -> live (elapsed%, used%)
                        for (idx, series) in visibleSeries.enumerated() {
                            let color = series.isOverPace ? MagpieTheme.amber : seriesPalette[idx % seriesPalette.count]
                            let cgPts = series.points.map {
                                CGPoint(x: xForPct($0.elapsedPercent), y: yForPct($0.usedPercent))
                            }
                            guard !cgPts.isEmpty else { continue }

                            if cgPts.count >= 2 {
                                let strokePath = monotoneCubicPath(points: cgPts)

                                // Soft vertical gradient area under the trajectory
                                var areaPath = strokePath
                                areaPath.addLine(to: CGPoint(x: cgPts.last!.x, y: yForPct(0)))
                                areaPath.addLine(to: CGPoint(x: cgPts.first!.x, y: yForPct(0)))
                                areaPath.closeSubpath()
                                ctx.fill(
                                    areaPath,
                                    with: .linearGradient(
                                        Gradient(colors: [color.opacity(0.15), color.opacity(0.01)]),
                                        startPoint: CGPoint(x: 0, y: pad),
                                        endPoint: CGPoint(x: 0, y: size.height - pad)
                                    )
                                )

                                ctx.stroke(
                                    strokePath,
                                    with: .color(color),
                                    style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
                                )
                            }

                            // Crisp live point marker (with subtle halo when burning faster than even pace)
                            if let last = cgPts.last {
                                if series.isOverPace {
                                    let halo = CGRect(x: last.x - 5, y: last.y - 5, width: 10, height: 10)
                                    ctx.fill(Path(ellipseIn: halo), with: .color(color.opacity(0.24)))
                                }
                                let dot = CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)
                                ctx.fill(Path(ellipseIn: dot), with: .color(color))
                            }
                        }

                        // 5. Hover vertical crosshair (.qc-hot)
                        if let fx = hoverFractionX {
                            let hx = pad + innerW * fx
                            var cursor = Path()
                            cursor.move(to: CGPoint(x: hx, y: pad))
                            cursor.addLine(to: CGPoint(x: hx, y: size.height - pad))
                            ctx.stroke(cursor, with: .color(MagpieTheme.muted.opacity(0.65)), style: StrokeStyle(lineWidth: 1))
                        }
                    }

                    // Quiet corner zone hints (never overlap tooltip)
                    if hoverFractionX == nil {
                        Text("Faster")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(MagpieTheme.amber.opacity(0.75))
                            .padding(.leading, 8)
                            .padding(.top, 5)
                            .allowsHitTesting(false)

                        Text("Even pace")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(MagpieTheme.faint.opacity(0.8))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                            .padding(.trailing, 8)
                            .padding(.bottom, 6)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let loc):
                        let frac = min(max((loc.x - pad) / innerW, 0), 1)
                        hoverFractionX = frac
                    case .ended:
                        hoverFractionX = nil
                    }
                }
                .overlay(alignment: .topLeading) {
                    // Solid opaque tooltip strictly clamped inside plot bounds (zero overlap with axis/legend!)
                    if let fx = hoverFractionX {
                        let hoveredElapsed = Double(fx) * 100.0
                        let tipWidth: CGFloat = 178
                        let estimatedTipHeight = min(h - 4, CGFloat(24 + visibleSeries.count * 15))
                        let hx = pad + innerW * fx
                        let tx = (hx + 10 + tipWidth > w)
                            ? max(2, hx - tipWidth - 10)
                            : min(w - tipWidth - 2, hx + 10)
                        let ty = max(2, min(h - estimatedTipHeight - 2, 4))

                        opaqueHoverTooltip(elapsedPercent: hoveredElapsed)
                            .frame(width: tipWidth)
                            .offset(x: tx, y: ty)
                            .zIndex(100)
                            .allowsHitTesting(false)
                    }
                }
            }
            .frame(height: plotHeight)
        }
        .zIndex(10)
    }

    private func opaqueHoverTooltip(elapsedPercent: Double) -> some View {
        VStack(alignment: .leading, spacing: 2.5) {
            HStack {
                Text("Elapsed \(Int(elapsedPercent.rounded()))%")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(MagpieTheme.fg)
                    .monospacedDigit()
                Spacer()
                Text("Used")
                    .font(.system(size: 9.5))
                    .foregroundStyle(MagpieTheme.faint)
            }

            ForEach(Array(visibleSeries.enumerated()), id: \.element.id) { idx, series in
                let color = series.isOverPace ? MagpieTheme.amber : seriesPalette[idx % seriesPalette.count]
                let usedAtX = interpolatedUsed(for: series, atElapsed: elapsedPercent)
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(color)
                        .frame(width: 6, height: 6)
                    Text(series.label)
                        .font(.system(size: 10))
                        .foregroundStyle(MagpieTheme.fg2)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(Int(usedAtX.rounded()))%")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(series.isOverPace ? MagpieTheme.amber : MagpieTheme.fg)
                        .monospacedDigit()
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(MagpieTheme.tooltipSolid)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(MagpieTheme.tooltipBorder, lineWidth: 0.75)
                )
                .shadow(color: Color.black.opacity(0.18), radius: 8, y: 3)
        )
    }

    private func interpolatedUsed(for series: PacingSeries, atElapsed targetX: Double) -> Double {
        let pts = series.points
        guard let first = pts.first, let last = pts.last else { return 0 }
        if targetX <= first.elapsedPercent { return first.usedPercent }
        if targetX >= last.elapsedPercent { return last.usedPercent }
        for i in 0..<(pts.count - 1) {
            let a = pts[i], b = pts[i + 1]
            if targetX >= a.elapsedPercent && targetX <= b.elapsedPercent {
                let span = max(0.001, b.elapsedPercent - a.elapsedPercent)
                let t = (targetX - a.elapsedPercent) / span
                return a.usedPercent + t * (b.usedPercent - a.usedPercent)
            }
        }
        return last.usedPercent
    }

    // MARK: - X-Axis & Legend

    private var xAxisRow: some View {
        HStack {
            Text("0%")
            Spacer()
            Text("50% elapsed")
            Spacer()
            Text("100%")
        }
        .font(.system(size: 9))
        .foregroundStyle(MagpieTheme.faint)
        .monospacedDigit()
        .padding(.leading, 34)
    }

    private var legendStrip: some View {
        FlowLegendLayout(spacing: 10, rowSpacing: 4) {
            ForEach(Array(visibleSeries.enumerated()), id: \.element.id) { idx, series in
                let color = series.isOverPace ? MagpieTheme.amber : seriesPalette[idx % seriesPalette.count]
                HStack(spacing: 4.5) {
                    Circle()
                        .fill(color)
                        .frame(width: 6.5, height: 6.5)
                    Text(series.label)
                        .font(.system(size: 10))
                        .foregroundStyle(MagpieTheme.fg2)
                        .lineLimit(1)
                    Text("\(Int(series.currentUsedPercent.rounded()))%")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(series.isOverPace ? MagpieTheme.amber : MagpieTheme.fg)
                        .monospacedDigit()
                    if let ratio = series.paceRatio {
                        Text(String(format: "%.1f×", ratio))
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(series.isOverPace ? MagpieTheme.amber : MagpieTheme.faint)
                            .monospacedDigit()
                    }
                }
            }
        }
    }

    // MARK: - Fritsch–Carlson Monotone Cubic Spline (Magpie `ledCurve`)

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
}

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
