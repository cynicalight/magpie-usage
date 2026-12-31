import SwiftUI
import UsageInMenuCore

extension View {
    func panelTile() -> some View {
        let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
        return self.background { shape.fill(MagpieTheme.panelSurface).glassEffect(.regular, in: shape) }
            .overlay(shape.strokeBorder(MagpieTheme.panelRim, lineWidth: 0.6).allowsHitTesting(false))
    }
}

struct QuickPanelView: View {
    let model: UsageViewModel
    let onClose: () -> Void
    let onOpenSettings: () -> Void
    @State private var selected: String?
    @State private var clippedEdges: Edge.Set = []

    var body: some View {
        let available = model.ordered(by: model.config.panelOrder).filter(\.showInPanel)
        let visible = available.filter { item in
            guard model.config.hiddenPanelIDs?.contains(item.id) != true else { return false }
            guard model.config.panelShowEmpty == false, item.status == .ready else { return true }
            if let amount = item.balance { return amount.isSpendOnly || amount.primaryAmount != 0 }
            return item.windows.contains { $0.remainingFraction != 0 }
        }
        let current = visible.first { $0.id == selected }
        VStack(spacing: 14) {
            HStack(spacing: 9) {
                Button { selected = nil } label: {
                    Label("Back", systemImage: "chevron.left").padding(.horizontal, 11).frame(height: 28).contentShape(Capsule())
                }.glassEffect(.regular.interactive()).disabled(current == nil)
                Spacer()
                circle(model.pinned ? "pin.fill" : "pin", model.pinned ? "Unpin" : "Pin") { model.pinned.toggle() }
                circle("chevron.up", "Collapse", action: onClose)
            }
            HStack(spacing: 8) {
                Button { selected = nil } label: {
                    Label("Overview", systemImage: "line.3.horizontal.circle.fill").padding(.horizontal, 10).frame(height: 28).contentShape(Capsule())
                }.glassEffect(.regular.tint(.primary.opacity(current == nil ? 0.13 : 0)).interactive())
                ScrollView(.horizontal) {
                    HStack(spacing: 7) {
                        ForEach(visible) { item in
                            Button { selected = item.id } label: {
                                HStack(spacing: 6) {
                                    mark(item, size: 17)
                                    Text(item.displayName).lineLimit(1)
                                }.padding(.leading, 6).padding(.trailing, 11).frame(height: 28).contentShape(Capsule())
                            }.glassEffect(.regular.tint(.primary.opacity(current?.id == item.id ? 0.16 : 0)).interactive())
                        }
                    }.padding(.horizontal, 2)
                }.scrollIndicators(.hidden).defaultScrollAnchor(.trailing, for: .alignment).frame(height: 34)
                .onScrollGeometryChange(for: Edge.Set.self) { geometry in
                    guard geometry.contentSize.width > geometry.containerSize.width + 0.5 else { return [] }
                    var edges: Edge.Set = []
                    if geometry.visibleRect.minX > 0.5 { edges.insert(.leading) }
                    if geometry.visibleRect.maxX < geometry.contentSize.width - 0.5 { edges.insert(.trailing) }
                    return edges
                } action: { _, edges in clippedEdges = edges }
                .mask {
                    HStack(spacing: 0) {
                        if clippedEdges.contains(.leading) {
                            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 26)
                        }
                        Color.black
                        if clippedEdges.contains(.trailing) {
                            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 30)
                        }
                    }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let current { detail(current) }
                    else { overview(visible) }
                }.padding(.vertical, 8).padding(.horizontal, 2).frame(maxWidth: .infinity, alignment: .leading)
            }.scrollIndicators(.hidden).id(current?.id)
            HStack(spacing: 9) {
                Text("\(visible.count) \(visible.count == 1 ? "source" : "sources")").fontWeight(.semibold).padding(.leading, 7)
                Spacer()
                if model.isRefreshing { ProgressView().controlSize(.small).frame(width: 28, height: 28) }
                else {
                    circle("arrow.clockwise", "Refresh") {
                        if let current { model.refreshSingle(id: current.id) } else { model.refreshAll() }
                        model.readTokenHistory()
                    }
                }
                circle("gearshape", "Settings", action: onOpenSettings)
            }
        }
        .padding(14).font(.system(size: 13.5, weight: .medium)).buttonStyle(.plain)
        .foregroundStyle(MagpieTheme.fg)
        .background(MagpieTheme.panelTint)
        .clipShape(MagpieTheme.panelShape)
        .contextMenu {
            Button(model.config.percentageMode == .remaining ? "Show used" : "Show remaining", action: model.togglePercentageMode)
            Button(model.config.panelCompact == true ? "Detailed" : "Compact") {
                model.config.panelCompact = model.config.panelCompact != true
                model.saveConfig()
            }
            Button(model.config.panelShowEmpty == false ? "Show depleted" : "Hide depleted") {
                model.config.panelShowEmpty = model.config.panelShowEmpty == false
                model.saveConfig()
            }
            Menu("Sources") {
                ForEach(available) { item in
                    let hidden = model.config.hiddenPanelIDs?.contains(item.id) == true
                    Button {
                        var ids = model.config.hiddenPanelIDs ?? []
                        if hidden { ids.remove(item.id) } else { ids.insert(item.id) }
                        model.config.hiddenPanelIDs = ids
                        model.saveConfig()
                    } label: { Label(item.displayName, systemImage: hidden ? "eye.slash" : "checkmark") }
                }
            }
            Divider()
            Button("Quit Usage in Menu") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }
    }

    private func circle(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).frame(width: 28, height: 28).contentShape(Circle())
        }.glassEffect(.regular.interactive(), in: Circle()).help(label).accessibilityLabel(label)
    }

    private func mark(_ item: ProviderSnapshot, size: CGFloat) -> some View {
        ProviderBrandIconView(kind: item.kind, size: size, brand: BrandIconLoader.custom(model.config.icon(for: item)))
    }

    @ViewBuilder private func overview(_ items: [ProviderSnapshot]) -> some View {
        let quotas = items.filter { !$0.windows.isEmpty }
        let balances = items.filter(\.isBalanceCard)
        if !quotas.isEmpty { QuotaGrid(model: model, items: quotas) { selected = $0 } }
        if !balances.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Balances").fontWeight(.semibold).padding(.leading, 4)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 10, alignment: .top)], spacing: 9) {
                    ForEach(balances) { item in
                        AllowanceCard(model: model, snapshot: item, balanceOnly: true).equatable()
                            .onTapGesture { selected = item.id }
                    }
                }
            }
        }
        ForEach(items.filter { $0.windows.isEmpty && !$0.isBalanceCard }) { item in
            HStack(spacing: 8) {
                mark(item, size: 15)
                Text(item.displayName).lineLimit(1).truncationMode(.middle).onTapGesture { selected = item.id }
                Spacer(minLength: 2)
                if model.refreshingIDs.contains(item.id) { ProgressView().controlSize(.small) }
                else {
                    Text("Temporarily unavailable — hover for details").font(.callout).foregroundStyle(MagpieTheme.panelLabel).fixedSize()
                    Button { model.refreshSingle(id: item.id) } label: { Image(systemName: "arrow.clockwise") }.help("Refresh")
                }
            }.padding(.horizontal, 8).help(item.failureReason)
        }
        TokenOverview(history: model.tokens)
    }

    @ViewBuilder private func detail(_ item: ProviderSnapshot) -> some View {
        HStack {
            mark(item, size: 20)
            Text(item.displayName).font(.headline)
            Spacer()
            if let plan = item.badgeText { Text(plan).foregroundStyle(.secondary) }
            if !item.windows.isEmpty {
                Button(model.config.percentageMode == .remaining ? "Left" : "Used", action: model.togglePercentageMode).buttonStyle(.glass)
            }
        }.padding(.horizontal, 6)
        AllowanceCard(model: model, snapshot: item, balanceOnly: item.isBalanceCard).equatable()
        if let series = model.pacingSeries[item.id], !series.isEmpty { UsageCurveChartView(pacingSeries: series) }
        ForEach(item.windows) { window in
            HStack {
                Text(window.shortName)
                Spacer()
                Text(window.resetText(.now)).foregroundStyle(.secondary)
                Text(UsageFormatters.formatPercentage(window.share(model.config.percentageMode))).fontWeight(.semibold)
            }.monospacedDigit().padding(14).panelTile()
        }
        if model.tokens.days[item.kind] != nil {
            var filtered: TokenHistory { var value = TokenHistory(); value.days[item.kind] = model.tokens.days[item.kind]; return value }
            TokenOverview(history: filtered)
        }
    }
}

private extension ProviderSnapshot {
    var failureReason: String {
        switch status {
        case .error(let message), .unsupported(let message): message
        case .unavailable(let reason, let hint): [reason, hint].compactMap { $0 }.joined(separator: " ")
        default: displayName
        }
    }
}
