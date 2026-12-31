import SwiftUI
import UsageInMenuCore

struct PaceTick: View {
    let window: QuotaWindow
    let mode: PercentageDisplayMode
    let now: Date
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let degrees = window.paceTickDegrees(mode, at: now) {
            Capsule().fill(scheme == .dark ? Color.white : .black)
                .frame(width: 1.5, height: radius < 15 ? 4.5 : 6)
                .background(scheme == .dark ? Color.black : .white, in: Capsule().inset(by: -0.5))
                .offset(y: -radius).rotationEffect(.degrees(degrees))
                .allowsHitTesting(false)
        }
    }
}

struct QuotaGrid: View {
    let model: UsageViewModel
    let items: [ProviderSnapshot]
    let select: (String) -> Void
    @Namespace private var grid
    private final class Frames { var values: [String: CGRect] = [:] }
    @State private var frames = Frames()
    @GestureState private var drag: DragGesture.Value?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func nearest(_ point: CGPoint) -> String? {
        let rects = frames.values
        func distance(_ item: ProviderSnapshot) -> Double {
            guard let rect = rects[item.id] else { return .infinity }
            return hypot(rect.midX - point.x, rect.midY - point.y)
        }
        return items.min { distance($0) < distance($1) }?.id
    }

    var body: some View {
        let space = grid
        let source = drag.flatMap { nearest($0.startLocation) }
        let target = drag.flatMap { nearest($0.location) }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 3), spacing: 10) {
            ForEach(items) { item in
                let active = item.id == source
                ZStack {
                    if active || target == item.id {
                        RoundedRectangle(cornerRadius: 17).strokeBorder(.primary.opacity(target == item.id ? 0.6 : 0.22), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                    tile(item, lifted: active)
                        .contentShape(Rectangle()).onTapGesture { select(item.id) }
                        .offset(active ? drag?.translation ?? .zero : .zero)
                }
                .zIndex(active ? 2 : 0)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { frames.values[item.id] = $0 }
                .accessibilityAction(named: "Open details") { select(item.id) }
            }
        }.coordinateSpace(name: grid)
        .simultaneousGesture(DragGesture(minimumDistance: 5, coordinateSpace: .named(grid))
            .updating($drag) { value, state, _ in state = value }
            .onEnded { value in
                guard let from = nearest(value.startLocation), let to = nearest(value.location), from != to else { return }
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.23)) { model.move(from, to: to, in: \.panelOrder) }
            })
    }

    private func tile(_ item: ProviderSnapshot, lifted: Bool) -> some View {
        let mode = model.config.percentageMode
        let windows = item.windows.filter { !$0.disabled }.sorted { ($0.windowDurationSeconds ?? .infinity) < ($1.windowDurationSeconds ?? .infinity) }
        let series = model.pacingSeries[item.id] ?? []
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 6) {
                ProviderBrandIconView(kind: item.kind, size: 36, brand: BrandIconLoader.custom(model.config.icon(for: item)))
                    .frame(height: 38).help(item.displayName).accessibilityLabel(item.displayName)
                if item.kind == .antigravity {
                    let families = windows.reduce(into: [QuotaWindow]()) { result, window in
                        if !result.contains(where: { group($0) == group(window) }) { result.append(window) }
                    }
                    ForEach(families.prefix(2)) { window in
                        rings([window], mode: mode, label: group(window))
                    }
                } else {
                    rings(Array(windows.prefix(2)), mode: mode, label: nil)
                }
            }
            if let plan = item.badgeText, plan.contains("Expires") || plan.contains("Renews") {
                Text(plan).font(.caption).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(MagpieTheme.panelLabel)
            }
            if model.config.panelCompact != true {
                ForEach(series) { pace in
                    CycleSpark(series: pace, mode: mode)
                }
            }
        }
        .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

    private func group(_ window: QuotaWindow) -> String {
        let name = window.shortName.lowercased()
        if name.contains("gemini") { return "Gemini" }
        if name.contains("claude") || name.contains("gpt") { return "Claude/GPT" }
        return window.title
    }

    private func rings(_ windows: [QuotaWindow], mode: PercentageDisplayMode, label: String?) -> some View {
        VStack(spacing: 5) {
            TimelineView(.periodic(from: .now, by: 30)) { time in
                ZStack {
                    ForEach(Array(windows.enumerated()), id: \.element.id) { index, window in
                        let color = ringColor(window)
                        let inset: CGFloat = windows.count > 1 && index == 0 ? 6.5 : 1.5
                        Circle().stroke(MagpieTheme.fg.opacity(0.14), lineWidth: 3)
                            .overlay {
                                Circle().trim(from: 0, to: window.share(mode) ?? 0)
                                    .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                    .rotationEffect(.degrees(-90)).shadow(color: color.opacity(0.4), radius: 1.5)
                            }.padding(inset)
                        PaceTick(window: window, mode: mode, now: time.date, radius: 19 - inset)
                    }
                    Text(UsageFormatters.formatPercentage(windows.first?.share(mode)))
                        .font(.system(size: windows.count > 1 ? 9 : 11, weight: .bold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.72).frame(width: windows.count > 1 ? 21 : 31)
                }
            }.frame(width: 38, height: 38)
            HStack(spacing: 9) {
                ForEach(Array(windows.enumerated()), id: \.element.id) { index, window in
                    HStack(spacing: 4) {
                        if windows.count > 1 {
                            if index == 1 { Circle().strokeBorder(ringColor(window), lineWidth: 1.4).frame(width: 7, height: 7) }
                            else { Circle().fill(ringColor(window)).frame(width: 6, height: 6) }
                        }
                        Text(label ?? (window.windowDurationSeconds == 604800 ? "Weekly" : window.shortName))
                    }.help(window.shortName + ": " + UsageFormatters.formatPercentage(window.share(mode)) + " · " + window.resetText(.now))
                }
            }.lineLimit(1).minimumScaleFactor(0.75).font(.system(size: 10.5, weight: .medium)).foregroundStyle(MagpieTheme.panelLabel)
        }.frame(maxWidth: .infinity)
    }

    private func ringColor(_ window: QuotaWindow) -> Color {
        let left = window.remainingFraction ?? 0
        if left <= 0.15 { return MagpieTheme.ringRed }
        if left <= 0.5 { return MagpieTheme.ringAmber }
        return MagpieTheme.ringGreen
    }
}
