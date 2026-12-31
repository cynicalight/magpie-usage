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
    let onOpenSettings: () -> Void
    let onHeightChange: (CGFloat) -> Void
    let onOpacityChange: (Double) -> Void
    private let inset: CGFloat = 16
    private let toolbarHeight: CGFloat = 34
    private var toolbarInset: CGFloat { inset - (toolbarHeight - 28) / 2 }
    private let toolbarSpacing: CGFloat = 6
    @State private var selected: String?
    @State private var clippedEdges: Edge.Set = []

    var body: some View {
        let ordered = model.ordered(by: model.config.panelOrder)
        let available = ordered.filter(\.showInPanel)
        let included = ordered.filter { model.config.hiddenPanelIDs?.contains($0.id) != true }
        let visible = included.filter { item in
            guard item.showInPanel else { return false }
            guard model.config.panelShowEmpty == false, item.status == .ready else { return true }
            if let amount = item.balance { return amount.isSpendOnly || amount.primaryAmount != 0 }
            return item.windows.contains { $0.remainingFraction != 0 }
        }
        let visibleIDs = Set(visible.map(\.id))
        let providers = PanelProvider.grouped(included, accounts: model.config.apiAccounts).filter {
            $0.items.contains { visibleIDs.contains($0.id) }
        }
        let current = providers.first { $0.items.contains { $0.id == selected } }
        VStack(spacing: toolbarSpacing) {
            HStack(spacing: 8) {
                Button { selected = nil } label: {
                    Label("Overview", systemImage: "line.3.horizontal.circle.fill").padding(.horizontal, 10).frame(height: 28).contentShape(Capsule())
                }.glassEffect(.regular.tint(.primary.opacity(current == nil ? 0.13 : 0)).interactive())
                ScrollView(.horizontal) {
                    HStack(spacing: 7) {
                        ForEach(providers) { provider in
                            let item = provider.items[0]
                            Button { selected = item.id } label: {
                                HStack(spacing: 5) {
                                    mark(item, size: 16)
                                    Text(provider.name).lineLimit(1)
                                }.padding(.leading, 5).padding(.trailing, 9).frame(height: 28).contentShape(Capsule())
                            }.glassEffect(.regular.tint(.primary.opacity(current?.id == provider.id ? 0.16 : 0)).interactive())
                        }
                    }.padding(.horizontal, 2)
                }.scrollIndicators(.hidden).defaultScrollAnchor(.trailing, for: .alignment).frame(height: toolbarHeight)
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
                if model.isRefreshing { ProgressView().controlSize(.small).frame(width: 28, height: 28) }
                else {
                    circle("arrow.clockwise", "Refresh") {
                        if let current {
                            for item in current.items { model.refreshSingle(id: item.id) }
                        } else { model.refreshAll() }
                        model.readTokenHistory()
                    }
                }
                circle("gearshape", "Settings", action: onOpenSettings)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: current == nil ? 10 : 16) {
                    if let current { detail(current) }
                    else { overview(visible) }
                }.padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    ceil(proxy.size.height)
                } action: { height in
                    onHeightChange(height + toolbarHeight + toolbarSpacing + toolbarInset + inset)
                }
            }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .vertical).id(current?.id)
        }
        .padding([.horizontal, .bottom], inset).padding(.top, toolbarInset)
        .font(.system(size: 13.5, weight: .medium)).buttonStyle(.plain)
        .foregroundStyle(MagpieTheme.fg)
        .background(MagpieTheme.panelTint.opacity(model.config.effectiveBackdropOpacity))
        .onChange(of: model.config.effectiveBackdropOpacity, initial: true) {
            onOpacityChange(model.config.effectiveBackdropOpacity)
        }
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
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 10, alignment: .top)], spacing: 9) {
                ForEach(balances) { item in
                    AllowanceCard(model: model, snapshot: item, balanceOnly: true).equatable()
                        .onTapGesture { selected = item.id }
                }
            }
        }
        ForEach(items.filter { $0.windows.isEmpty && !$0.isBalanceCard }) { item in
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    mark(item, size: 15).help(item.providerName).accessibilityLabel(item.providerName)
                    Text(item.accountLabel ?? item.displayName).lineLimit(1).truncationMode(.tail)
                }.contentShape(Rectangle()).onTapGesture { selected = item.id }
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

    @ViewBuilder private func detail(_ provider: PanelProvider) -> some View {
        let item = provider.items[0]
        HStack {
            mark(item, size: 20)
            Text(provider.name).font(.headline)
            Spacer()
            if provider.items.count == 1, let plan = item.badgeText { Text(plan).foregroundStyle(.secondary) }
            if provider.items.contains(where: { !$0.windows.isEmpty }) {
                Button(model.config.percentageMode == .remaining ? "Left" : "Used", action: model.togglePercentageMode).buttonStyle(.glass)
            }
        }.padding(.horizontal, 6)
        ForEach(provider.items) { account in
            accountDetail(account)
        }
        if let days = model.tokens.days[item.kind] {
            var filtered: TokenHistory { var value = TokenHistory(); value.days[item.kind] = days; return value }
            TokenOverview(history: filtered)
        }
    }

    @ViewBuilder private func accountDetail(_ item: ProviderSnapshot) -> some View {
        AllowanceCard(model: model, snapshot: item, balanceOnly: false).equatable()
        if let series = model.pacingSeries[item.id], !series.isEmpty { UsageCurveChartView(pacingSeries: series) }
        ForEach(item.windows) { window in
            HStack {
                Text(window.shortName)
                Spacer()
                Text(window.resetText(.now)).foregroundStyle(.secondary)
                Text(UsageFormatters.formatPercentage(window.share(model.config.percentageMode))).fontWeight(.semibold)
            }.monospacedDigit().padding(14).panelTile()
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
