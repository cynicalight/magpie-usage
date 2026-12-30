import Charts
import MagpieUsageCore
import SwiftUI

struct UsageCurveChartView: View {
    let pacingSeries: [PacingSeries]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false
    @State private var selection: Reading?

    private struct Reading: Equatable {
        let id: String
        let point: PacingPoint
    }

    private static let palette = [MagpieTheme.c1, MagpieTheme.c3, MagpieTheme.c4, MagpieTheme.c6,
                                  MagpieTheme.c2, MagpieTheme.c5, MagpieTheme.c7]

    private func color(_ index: Int) -> Color { Self.palette[index % Self.palette.count] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Quota pacing").font(.headline)
                Spacer()
                Path { path in
                    path.move(to: CGPoint(x: 0, y: 4))
                    path.addLine(to: CGPoint(x: 18, y: 4))
                }
                .stroke(.secondary, style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                .frame(width: 18, height: 8)
                Text("Even pace").foregroundStyle(.secondary)
                Button {
                    selection = nil
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { expanded.toggle() }
                } label: {
                    Image(systemName: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .help(expanded ? "Compact chart" : "Expand chart")
            }
            if pacingSeries.isEmpty {
                Text("Pacing needs a quota with a known reset time and cycle length.")
                    .foregroundStyle(.secondary)
            } else {
                plot
                legend
            }
        }
        .font(.callout)
        .monospacedDigit()
        .padding(14)
        .background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(MagpieTheme.cardBorder, lineWidth: 0.5))
        .onChange(of: pacingSeries) { selection = nil }
    }

    private var plot: some View {
        Chart {
            ForEach([0, 100], id: \.self) { value in
                LineMark(x: .value("Elapsed", Double(value)), y: .value("Used", Double(value)), series: .value("Series", "Even pace"))
                    .foregroundStyle(MagpieTheme.muted)
                    .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
            }
            ForEach(pacingSeries.indices, id: \.self) { index in
                let series = pacingSeries[index]
                ForEach(series.points.indices, id: \.self) { i in
                    let point = series.points[i]
                    LineMark(x: .value("Elapsed", point.elapsedPercent), y: .value("Used", point.usedPercent), series: .value("Series", series.id))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(color(index))
                }
                PointMark(x: .value("Elapsed", series.currentElapsedPercent), y: .value("Used", series.currentUsedPercent))
                    .foregroundStyle(color(index))
                    .symbolSize(36)
                    .accessibilityLabel(series.label)
            }
            if let selection {
                RuleMark(x: .value("Elapsed", selection.point.elapsedPercent))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 0.8))
                PointMark(x: .value("Elapsed", selection.point.elapsedPercent), y: .value("Used", selection.point.usedPercent))
                    .foregroundStyle(.primary)
                    .symbolSize(42)
            }
        }
        .chartXScale(domain: 0.0...100.0)
        .chartYScale(domain: 0.0...100.0)
        .chartXAxis { ticks(position: .bottom, title: "elapsed") }
        .chartYAxis { ticks(position: .leading, title: "used") }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let anchor = proxy.plotFrame {
                    let frame = geometry[anchor]
                    hoverLayer(size: frame.size)
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                }
            }
        }
        .frame(height: expanded ? 246 : 154)
        .padding(.trailing, 16)
    }

    private func ticks(position: AxisMarkPosition, title: String) -> some AxisContent {
        AxisMarks(position: position, values: [0.0, 50.0, 100.0]) { value in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
            if let percent = value.as(Double.self) {
                AxisValueLabel(centered: false, anchor: title == "elapsed" ? .top : .trailing, collisionResolution: .disabled) {
                    Text(percent == 50 ? "50% \(title)" : "\(Int(percent))%")
                        .font(.caption)
                }
            }
        }
    }

    // Snap to a recorded reading, never project the latest value into the future.
    private func hoverLayer(size: CGSize) -> some View {
        Color.clear.contentShape(Rectangle())
            .onContinuousHover { phase in
                guard case .active(let location) = phase else { selection = nil; return }
                var distance = CGFloat.infinity
                var nearest: Reading?
                for series in pacingSeries {
                    for point in series.points where point.elapsedPercent > 0 || point.usedPercent > 0 {
                        let dx = location.x - size.width * point.elapsedPercent / 100
                        let dy = location.y - size.height * (1 - point.usedPercent / 100)
                        let squared = dx * dx + dy * dy
                        if squared < distance {
                            distance = squared
                            nearest = Reading(id: series.id, point: point)
                        }
                    }
                }
                if nearest != selection { selection = nearest }
            }
            .overlay {
                if let selection, let index = pacingSeries.firstIndex(where: { $0.id == selection.id }) {
                    let point = selection.point
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            Circle().fill(color(index)).frame(width: 7, height: 7)
                            ViewThatFits(in: .horizontal) {
                                Text(pacingSeries[index].label).fixedSize()
                                Text("Series \(index + 1)")
                            }
                        }
                        .fontWeight(.semibold)
                        Text(String(format: "%.1f%% used", point.usedPercent))
                        Text(String(format: "%.1f%% elapsed", point.elapsedPercent)).foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    .padding(10)
                    .background(MagpieTheme.tooltipSolid, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(MagpieTheme.tooltipBorder, lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.14), radius: 5, y: 2)
                    .frame(maxWidth: size.width * 0.49)
                    .frame(maxWidth: .infinity, alignment: point.elapsedPercent < 50 ? .trailing : .leading)
                    .allowsHitTesting(false)
                }
            }
            .clipped()
    }

    private var legend: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible())], spacing: 7) {
            ForEach(pacingSeries.indices, id: \.self) { index in
                let series = pacingSeries[index]
                HStack(spacing: 5) {
                    Circle().fill(color(index)).frame(width: 7, height: 7)
                    Text(series.label).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text("\(Int(series.currentUsedPercent.rounded()))%").fontWeight(.semibold)
                    if series.isOverPace {
                        Image(systemName: "arrow.up.right").foregroundStyle(MagpieTheme.amber)
                            .accessibilityLabel("Above pace")
                    }
                    if expanded, let ratio = series.paceRatio {
                        Text(String(format: "%.1f×", ratio)).foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
                .help(series.isOverPace ? "Using quota faster than even pace" : "At or below even pace")
            }
        }
    }
}
