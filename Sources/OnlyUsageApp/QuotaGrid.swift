import SwiftUI
import OnlyUsageCore

struct PaceTick: View {
    let window: QuotaWindow
    let mode: PercentageDisplayMode
    let now: Date
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let degrees = window.paceTickDegrees(mode, at: now) {
            Capsule().fill(scheme == .dark ? Color.white : .black)
                .frame(width: 1.5, height: 6)
                .background(scheme == .dark ? Color.black : .white, in: Capsule().inset(by: -0.5))
                .offset(y: -radius).rotationEffect(.degrees(degrees))
                .allowsHitTesting(false)
        }
    }
}

private struct Masonry: Layout {
    private let spacing: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        return CGSize(width: width, height: arrange(subviews, width: width))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        arrange(subviews, width: bounds.width, origin: bounds.origin)
    }

    @discardableResult
    private func arrange(_ subviews: Subviews, width: CGFloat, origin: CGPoint? = nil) -> CGFloat {
        let columnWidth = max(0, (width - 2 * spacing) / 3)
        let proposal = ProposedViewSize(width: columnWidth, height: nil)
        var heights = [CGFloat](repeating: 0, count: 3)
        for view in subviews {
            let column = heights.indices.min { heights[$0] < heights[$1] }!
            let y = heights[column]
            if let origin {
                let x = CGFloat(column) * (columnWidth + spacing)
                view.place(at: CGPoint(x: origin.x + x, y: origin.y + y), anchor: .topLeading, proposal: proposal)
            }
            heights[column] = y + view.sizeThatFits(proposal).height + spacing
        }
        return max(0, heights.max()! - spacing)
    }
}

struct QuotaGrid: View {
    let model: UsageViewModel
    let items: [ProviderSnapshot]
    let balances: [ProviderSnapshot]
    let select: (String) -> Void
    @Namespace private var grid
    private final class Frames { var values: [String: CGRect] = [:] }
    @State private var frames = Frames()
    @GestureState private var drag: DragGesture.Value?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func quota(at point: CGPoint) -> String? {
        items.first { frames.values[$0.id]?.contains(point) == true }?.id
    }

    var body: some View {
        let space = grid
        let source = drag.flatMap { quota(at: $0.startLocation) }
        let target = drag.flatMap { quota(at: $0.location) }
        Masonry {
            ForEach(items) { item in
                let active = item.id == source
                tile(item, lifted: active)
                    .contentShape(Rectangle()).onTapGesture { select(item.id) }
                    .offset(active ? drag?.translation ?? .zero : .zero)
                    .background {
                        if active || target == item.id {
                            RoundedRectangle(cornerRadius: 17).strokeBorder(.primary.opacity(target == item.id ? 0.6 : 0.22), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        }
                    }
                    .zIndex(active ? 2 : 0)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { frames.values[item.id] = $0 }
                    .accessibilityAction(named: "Open details") { select(item.id) }
            }
            ForEach(balances) { item in
                AllowanceCard(model: model, snapshot: item).equatable()
                    .contentShape(Rectangle()).onTapGesture { select(item.id) }
                    .accessibilityAction(named: "Open details") { select(item.id) }
            }
        }.coordinateSpace(name: grid)
        .simultaneousGesture(DragGesture(minimumDistance: 5, coordinateSpace: .named(grid))
            .updating($drag) { value, state, _ in
                if quota(at: value.startLocation) != nil { state = value }
            }
            .onEnded { value in
                guard let from = quota(at: value.startLocation), let to = quota(at: value.location), from != to else { return }
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.23)) { model.move(from, to: to, in: \.panelOrder) }
            })
    }

    private func tile(_ item: ProviderSnapshot, lifted: Bool) -> some View {
        let mode = model.config.percentageMode
        let windows = item.overviewWindows(selectedIDs: model.config.menuBarWindows?[item.id])
        let series = model.pacingSeries[item.id] ?? []
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 0) {
                ProviderBrandIconView(kind: item.kind, size: 36, brand: BrandIconLoader.custom(model.config.icon(for: item)))
                    .frame(height: 38).help(item.displayName).accessibilityLabel(item.displayName)
                Spacer(minLength: 8)
                HStack(alignment: .top, spacing: 12) {
                    ForEach(windows) { window in
                        ring(window, mode: mode, paired: windows.count == 2)
                    }
                }
            }
            if let plan = item.badgeText, plan.contains("Expires") || plan.contains("Renews") {
                Text(plan).font(.caption).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(MagpieTheme.panelLabel)
            }
            if model.config.panelCompact != true {
                ForEach(windows) { window in
                    let key = "\(item.id)::\(window.id)"
                    if let pace = series.first(where: { $0.id == key }) {
                        CycleSpark(series: pace, mode: mode)
                    }
                }
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        .background(.primary.opacity(lifted ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 17)).panelTile()
        .overlay(alignment: .top) {
            if lifted {
                Label("Drag to reorder", systemImage: "hand.draw").font(.caption2)
                    .padding(.horizontal, 8).padding(.vertical, 3).glassEffect(.regular)
                    .offset(y: -10).allowsHitTesting(false)
            }
        }
        .contextMenu {
            Button("Refresh") { model.refreshSingle(id: item.id) }
            Button("Show details") { select(item.id) }
            Button(mode == .remaining ? "Show used" : "Show remaining", action: model.togglePercentageMode)
        }
    }

    private func ring(_ window: QuotaWindow, mode: PercentageDisplayMode, paired: Bool) -> some View {
        let color = window.quotaColor
        let value = window.share(mode)
        let label: String = switch window.windowDurationSeconds {
        case 18000: "5h"
        case 604800: paired ? "7d" : "Weekly"
        default: window.shortName
        }
        return VStack(spacing: 5) {
            TimelineView(.periodic(from: .now, by: 30)) { time in
                ZStack {
                    Circle().strokeBorder(MagpieTheme.fg.opacity(0.14), lineWidth: 3)
                    Circle().inset(by: 1.5).trim(from: 0, to: value ?? 0)
                        .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90)).shadow(color: color.opacity(0.4), radius: 1.5)
                    PaceTick(window: window, mode: mode, now: time.date, radius: 17.5)
                    Text(UsageFormatters.formatPercentage(value))
                        .font(.system(size: 11, weight: .bold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.72).frame(width: 31)
                }
                .help(window.shortName + ": " + UsageFormatters.formatPercentage(value) + " · " + window.resetText(time.date))
            }.frame(width: 38, height: 38)
            Text(label).lineLimit(1).minimumScaleFactor(0.75)
                .font(.system(size: 10.5, weight: .medium)).foregroundStyle(MagpieTheme.panelLabel)
        }
    }

}

extension QuotaWindow {
    var quotaColor: Color {
        let left = remainingFraction ?? 0
        if left <= 0.15 { return MagpieTheme.ringRed }
        if left <= 0.5 { return MagpieTheme.ringAmber }
        return MagpieTheme.ringGreen
    }
}
