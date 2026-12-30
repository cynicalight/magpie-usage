import MagpieUsageCore
import SwiftUI

struct QuickPanelView: View {
    let model: UsageViewModel
    let onHeight: (CGFloat) -> Void
    let onOpenSettings: () -> Void
    let onQuit: () -> Void
    @State private var arranging = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if let bird = BrandIconLoader.trayBirdImage() { Image(nsImage: bird) }
                Text("Magpie Usage").fontWeight(.semibold)
                Spacer()
                PanelAction(symbol: "arrow.clockwise", title: "Refresh allowances", busy: model.isRefreshing, action: model.refreshAll)
                PanelAction(symbol: "gearshape", title: "Settings", action: onOpenSettings)
            }
            .padding(.leading, 14).padding(.trailing, 10).frame(height: 46)
            EdgeScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if arranging { arrangement } else { cards }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12).padding(.top, -8)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight($0 + 80) }
            }
            MagpieTheme.lineSoft.frame(height: 1)
            HStack(spacing: 8) {
                if model.isRefreshing { Text("Refreshing…") }
                else if let date = model.lastRefreshAt {
                    TimelineView(.periodic(from: .now, by: 30)) { time in
                        Text("Updated " + UsageFormatters.formatRelativeAge(from: date, now: time.date).lowercased())
                    }
                }
                Spacer()
                Button("Open the main window", action: onOpenSettings)
                Button("Quit", action: onQuit).keyboardShortcut("q")
            }
            .buttonStyle(MagpieButton(.ghost))
            .font(.system(size: 12)).foregroundStyle(MagpieTheme.muted)
            .padding(.leading, 14).padding(.trailing, 12).frame(height: 33)
        }
        .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(MagpieTheme.fg)
        .background(MagpieTheme.panelTint).clipShape(MagpieTheme.panelShape)
        .overlay(MagpieTheme.panelShape.strokeBorder(MagpieTheme.panelRim, lineWidth: 0.5).allowsHitTesting(false))
    }

    private var ordered: [ProviderSnapshot] { model.ordered(by: model.config.panelOrder) }

    // renderPanelQuota: only adjacent balance cards share a two-column grid.
    private struct Group: Identifiable {
        var items: [ProviderSnapshot]
        var id: String { items[0].id }
        var balances: Bool { items[0].kind.category == .apiBalance && items[0].windows.isEmpty }
    }

    private func groups(_ snapshots: [ProviderSnapshot]) -> [Group] {
        var result: [Group] = []
        for item in snapshots {
            if item.kind.category == .apiBalance, item.windows.isEmpty, result.last?.balances == true {
                result[result.count - 1].items.append(item)
            } else { result.append(Group(items: [item])) }
        }
        return result
    }

    @ViewBuilder private var cards: some View {
        let visible = ordered.filter { model.config.hiddenPanelIDs?.contains($0.id) != true }
        let empty = visible.filter(\.exhausted).count
        let fold = empty > 0 && empty < visible.count
        let show = model.config.panelShowEmpty == true
        if model.snapshots.isEmpty {
            Button("Add a provider", action: onOpenSettings).buttonStyle(MagpieButton(.primary))
        } else {
            ForEach(groups(fold && !show ? visible.filter { !$0.exhausted } : visible)) { group in
                VStack(alignment: .leading, spacing: 8) {
                    if group.balances {
                        Text("BALANCES").groupTitle()
                        LazyVGrid(columns: [.init(spacing: 8, alignment: .top), .init(alignment: .top)], spacing: 8) {
                            ForEach(group.items) { snapshot in
                                AllowanceCard(model: model, snapshot: snapshot, balanceOnly: true)
                            }
                        }
                    } else {
                        let snapshot = group.items[0]
                        HStack(spacing: 8) {
                            ProviderBrandIconView(kind: snapshot.kind, size: 14)
                            Text(snapshot.displayName.uppercased()).groupTitle()
                            Spacer(minLength: 0)
                            if let plan = snapshot.badgeText { Text(plan).font(.system(size: 12)).foregroundStyle(MagpieTheme.faint) }
                            if !snapshot.windows.isEmpty {
                                Button(model.config.percentageMode == .remaining ? "LEFT" : "USED", action: model.togglePercentageMode)
                                    .buttonStyle(PanelPill(small: true)).help("Switch between used and remaining")
                            }
                        }
                        AllowanceCard(model: model, snapshot: snapshot, balanceOnly: false)
                    }
                }
            }
            HStack(spacing: 8) {
                Button("Arrange") { arranging = true }
                Button(model.config.panelCompact == true ? "Minimal" : "Detailed") {
                    model.config.panelCompact = model.config.panelCompact != true
                    model.saveConfig()
                }.help(model.config.panelCompact == true ? "Show the details of each window" : "Show each window on one line")
                if fold {
                    Button(show ? "Fold the ones at 0" : "\(empty) at 0") {
                        model.config.panelShowEmpty = !show
                        model.saveConfig()
                    }
                }
                if visible.count != model.snapshots.count { Text("\(model.snapshots.count - visible.count) hidden").font(.caption) }
            }.buttonStyle(PanelPill())
        }
    }

    private var arrangement: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("ARRANGE").groupTitle()
                Spacer()
                Button("DONE") { arranging = false }.buttonStyle(PanelPill(small: true))
            }
            Text("Hiding applies only to this panel. Drag a logo to reorder, or use Option and the arrow keys.")
                .font(.system(size: 11.5)).foregroundStyle(MagpieTheme.muted).fixedSize(horizontal: false, vertical: true).padding(.vertical, 4)
            ForEach(ordered) { item in
                let hidden = model.config.hiddenPanelIDs?.contains(item.id) == true
                HStack(spacing: 10) {
                    OrderHandle(model: model, item: item, order: \.panelOrder)
                    Text(item.displayName).opacity(hidden ? 0.5 : 1)
                    Spacer()
                    if hidden { Text("Hidden").font(.caption).foregroundStyle(.secondary) }
                    Button(hidden ? "Show" : "Hide") {
                        var ids = model.config.hiddenPanelIDs ?? []
                        if hidden { ids.remove(item.id) } else { ids.insert(item.id) }
                        model.config.hiddenPanelIDs = ids
                        model.saveConfig()
                    }.buttonStyle(PanelPill())
                }
                .padding(.horizontal, 12).padding(.vertical, 7).background(MagpieTheme.card, in: RoundedRectangle(cornerRadius: 10))
                .dropDestination(for: String.self) { ids, _ in
                    guard let id = ids.first else { return false }
                    model.move(id, to: item.id, in: \.panelOrder)
                    return true
                }
            }
        }
    }
}

struct OrderHandle: View {
    let model: UsageViewModel
    let item: ProviderSnapshot
    let order: WritableKeyPath<AppConfig, [String]?>

    var body: some View {
        ProviderBrandIconView(kind: item.kind, size: 16).frame(width: 22, height: 22)
            .contentShape(Rectangle()).draggable(item.id).focusable()
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                guard press.modifiers.contains(.option) else { return .ignored }
                move(press.key == .upArrow ? -1 : 1)
                return .handled
            }
            .contextMenu {
                Button("Move up") { move(-1) }.buttonStyle(.plain)
                Button("Move down") { move(1) }.buttonStyle(.plain)
            }
            .accessibilityLabel("Arrange \(item.displayName)")
            .accessibilityAdjustableAction { move($0 == .increment ? -1 : 1) }
            .help("Drag to reorder · Option + arrow keys to move")
    }

    private func move(_ delta: Int) {
        let items = model.ordered(by: model.config[keyPath: order])
        guard let i = items.firstIndex(where: { $0.id == item.id }), items.indices.contains(i + delta) else { return }
        model.move(item.id, to: items[i + delta].id, in: order)
    }
}

private extension ProviderSnapshot {
    var exhausted: Bool {
        guard status == .ready else { return false }
        if !windows.isEmpty { return windows.allSatisfy { !$0.disabled && $0.remainingFraction == 0 } }
        return balance?.isSpendOnly == false && balance?.primaryAmount == 0
    }
}

private extension Text {
    func groupTitle() -> some View {
        font(.system(size: 10.5, weight: .semibold)).tracking(0.73).foregroundStyle(MagpieTheme.faint)
    }
}

private struct PanelPill: ButtonStyle {
    var small = false
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: small ? 9.5 : 11, weight: small ? .semibold : .regular))
            .foregroundStyle(hover ? MagpieTheme.fg : MagpieTheme.muted)
            .padding(.horizontal, small ? 6 : 8).frame(height: small ? 15 : 20)
            .background(MagpieTheme.fg.opacity(configuration.isPressed || hover ? 0.12 : 0.07), in: Capsule())
            .onHover { hover = $0 }
    }
}
