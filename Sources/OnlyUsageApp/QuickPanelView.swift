import SwiftUI
import OnlyUsageCore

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
    @State private var fadeWidths = EdgeInsets()

    var body: some View {
        let ordered = model.ordered(by: model.config.panelOrder)
        let available = ordered.filter(\.showInPanel)
        let included = ordered.filter { model.config.hiddenPanelIDs?.contains($0.id) != true }
        let showDepleted = model.config.panelShowEmpty != false
        let providers = PanelProvider.grouped(included, accounts: model.config.apiAccounts).filter {
            $0.items.contains { item in
                item.showInPanel && (item.status != .ready || showDepleted || item.overviewCard(showDepleted: false) != nil)
            }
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
                            let active = current?.id == provider.id
                            Button { selected = item.id } label: {
                                mark(item, size: 17).frame(width: 28, height: 28).contentShape(Circle())
                            }
                            .glassEffect(.regular.tint(.accentColor.opacity(active ? 0.22 : 0)).interactive(), in: Circle())
                            .overlay {
                                if active { Circle().strokeBorder(Color.accentColor.opacity(0.8), lineWidth: 1.5).allowsHitTesting(false) }
                            }
                            .help(provider.name).accessibilityLabel(provider.name)
                            .accessibilityAddTraits(active ? .isSelected : [])
                        }
                    }.padding(.horizontal, 8)
                }.scrollIndicators(.hidden).defaultScrollAnchor(.leading).frame(height: toolbarHeight)
                .onScrollGeometryChange(for: EdgeInsets.self) { geometry in
                    let overflow = max(0, geometry.contentSize.width - geometry.containerSize.width)
                    let left = min(overflow, max(0, geometry.contentOffset.x + geometry.contentInsets.leading))
                    return EdgeInsets(top: 0, leading: min(26, floor(left)), bottom: 0, trailing: min(30, floor(overflow - left)))
                } action: { _, widths in fadeWidths = widths }
                .mask {
                    HStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                            .frame(width: fadeWidths.leading)
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: fadeWidths.trailing)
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
            }.padding(.horizontal, inset)
            EdgeScrollView {
                VStack(alignment: .leading, spacing: current == nil ? 10 : 20) {
                    if let current { detail(current) }
                    else { overview(included, showDepleted: showDepleted) }
                }.padding([.horizontal, .bottom], inset).padding(.top, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .mask {
                    // Fade only the shadow in the empty gutter above the first row.
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 8)
                        Color.black
                    }
                }
                .onGeometryChange(for: CGFloat.self) { proxy in
                    ceil(proxy.size.height)
                } action: { height in
                    onHeightChange(height + toolbarHeight + toolbarSpacing + toolbarInset)
                }
            }.scrollBounceBehavior(.basedOnSize, axes: .vertical).id(current?.id)
        }
        .padding(.top, toolbarInset)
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
            Button("Quit Only Usage") { NSApp.terminate(nil) }.keyboardShortcut("q")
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

    @ViewBuilder private func overview(_ items: [ProviderSnapshot], showDepleted: Bool) -> some View {
        let quotas = items.filter { $0.overviewCard(showDepleted: showDepleted) == .quota }
        let balances = items.filter { $0.overviewCard(showDepleted: showDepleted) == .balance }
        if !quotas.isEmpty || !balances.isEmpty {
            QuotaGrid(model: model, items: quotas, balances: balances) { selected = $0 }
        }
        TokenOverview(history: model.tokens).padding(.horizontal, 8).padding(.top, 12)
    }

    @ViewBuilder private func detail(_ provider: PanelProvider) -> some View {
        let item = provider.items[0]
        let usage = model.tokens.detail(for: item.kind)
        HStack(spacing: 9) {
            mark(item, size: 22)
            Text(provider.name).font(.system(size: 17, weight: .semibold))
        }.padding(.horizontal, 8)
        ForEach(provider.items) { account in
            ProviderDetail(model: model, item: account, usage: usage) {
                model.requestedAccount = account.id
                onOpenSettings()
            }
        }
        if let usage {
            DailyTokens(usage: usage).padding(.horizontal, 8)
            TokenActivity(history: usage.history, today: usage.today).padding(.horizontal, 8)
        }
    }
}
