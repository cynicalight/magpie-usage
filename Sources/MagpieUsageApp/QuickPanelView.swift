import AppKit
import MagpieUsageCore
import SwiftUI

/// True frosted-glass 440pt tray Quick Panel matching `yetone/magpie`'s `body.panel` + `.pq-card`.
/// Sits directly on top of the panel's `NSVisualEffectView(.popover, .behindWindow)` with zero opaque backing.
struct QuickPanelView: View {
    @Bindable var model: UsageViewModel
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    @State private var hoverRefresh = false
    @State private var hoverSettings = false
    @State private var hoverMode = false

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            segmentedBar
                .padding(.horizontal, 12)
                .padding(.bottom, 9)

            Rectangle()
                .fill(MagpieTheme.line)
                .frame(height: 0.5)

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 9) {
                    if model.selectedFilter != .balances {
                        UsageCurveChartView(pacingSeries: model.pacingSeries)
                    }

                    if model.readyCount > 0 {
                        summaryStrip
                    }

                    if model.filteredSnapshots.isEmpty {
                        emptyState
                    } else {
                        ForEach(model.filteredSnapshots) { snapshot in
                            ProviderCardView(
                                snapshot: snapshot,
                                percentageMode: model.config.percentageMode,
                                isCollapsed: model.collapsedIDs.contains(snapshot.id),
                                isRefreshing: model.refreshingIDs.contains(snapshot.id),
                                copiedHint: model.copiedHint,
                                onToggleCollapse: {
                                    withAnimation(.snappy(duration: 0.16)) {
                                        model.toggleCollapse(snapshot.id)
                                    }
                                },
                                onRefresh: { model.refreshSingle(id: snapshot.id) },
                                onCopyCommand: { cmd in copyToClipboard(cmd) }
                            )
                        }
                    }
                }
                .padding(12)
            }
            .frame(minHeight: 220, maxHeight: 468)

            Rectangle()
                .fill(MagpieTheme.line)
                .frame(height: 0.5)

            footerBar
        }
        .frame(width: 440)
        .background(MagpieTheme.panelTint)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(MagpieTheme.panelRim, lineWidth: 0.5)
        )
        .preferredColorScheme(preferredColorScheme)
    }

    private var preferredColorScheme: ColorScheme? {
        switch model.config.appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    // MARK: - Top Header Bar

    private var headerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                MiniHeaderRingView(
                    fraction: model.statusBarState.ringFraction,
                    severity: model.statusBarState.severity
                )
                Text("Magpie Usage")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MagpieTheme.fg)
            }

            if let updated = model.lastRefreshAt {
                Text(UsageFormatters.formatRelativeAge(from: updated))
                    .font(.system(size: 10.5))
                    .foregroundStyle(MagpieTheme.faint)
                    .monospacedDigit()
            }

            Spacer()

            // Quick Left / Used pill toggle (Magpie `.pq-mode`)
            Button {
                withAnimation(.snappy(duration: 0.15)) {
                    model.togglePercentageMode()
                }
            } label: {
                Text(model.config.percentageMode == .remaining ? "LEFT" : "USED")
                    .font(.system(size: 9.5, weight: .semibold))
                    .tracking(0.4)
                    .foregroundStyle(hoverMode ? MagpieTheme.fg : MagpieTheme.muted)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(hoverMode ? MagpieTheme.pillHover : MagpieTheme.pill)
                    )
            }
            .buttonStyle(.plain)
            .onHover { hoverMode = $0 }
            .help("Toggle Remaining % / Used %")

            Button(action: { model.refreshAll() }) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(model.isRefreshing ? MagpieTheme.accent : (hoverRefresh ? MagpieTheme.fg : MagpieTheme.fg2))
                    .rotationEffect(.degrees(model.isRefreshing ? 360 : 0))
                    .animation(
                        model.isRefreshing
                            ? .linear(duration: 0.85).repeatForever(autoreverses: false)
                            : .default,
                        value: model.isRefreshing
                    )
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(hoverRefresh ? MagpieTheme.pill : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            .onHover { hoverRefresh = $0 }
            .help("Refresh all providers")

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(hoverSettings ? MagpieTheme.fg : MagpieTheme.fg2)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(hoverSettings ? MagpieTheme.pill : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            .onHover { hoverSettings = $0 }
            .help("Settings")
        }
        .padding(.horizontal, 12)
        .padding(.top, 11)
        .padding(.bottom, 8)
    }

    // MARK: - Segmented Control (.seg)

    private var segmentedBar: some View {
        HStack(spacing: 2) {
            ForEach(PanelFilter.allCases) { tab in
                let isSelected = model.selectedFilter == tab
                Button {
                    withAnimation(.snappy(duration: 0.16)) {
                        model.selectedFilter = tab
                    }
                } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? MagpieTheme.fg : MagpieTheme.muted)
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(isSelected ? MagpieTheme.segThumb : Color.clear)
                                .shadow(color: isSelected ? Color.black.opacity(0.08) : .clear, radius: 1.5, y: 0.5)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(MagpieTheme.segTrack)
        )
    }

    // MARK: - Summary Strip (.quota-all.pq-all)

    private var summaryStrip: some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                Circle()
                    .fill(MagpieTheme.green)
                    .frame(width: 6, height: 6)
                Text("\(model.readyCount)/\(model.snapshots.count) ready")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(MagpieTheme.fg2)
                    .monospacedDigit()
            }

            if let lowest = model.lowestOverallRemaining {
                let shown = model.config.percentageMode == .remaining ? lowest : (1.0 - lowest)
                let severity = QuotaSeverity.from(remainingFraction: lowest)
                HStack(spacing: 4) {
                    Text(model.config.percentageMode == .remaining ? "Lowest" : "Peak")
                        .foregroundStyle(MagpieTheme.faint)
                    Text(UsageFormatters.formatPercentage(shown))
                        .fontWeight(.semibold)
                        .foregroundStyle(severity == .healthy ? MagpieTheme.fg2 : MagpieTheme.barColor(for: severity))
                        .monospacedDigit()
                }
                .font(.system(size: 10.5))
            }

            Spacer(minLength: 4)

            if !model.totalBalancesByCurrency.isEmpty {
                HStack(spacing: 8) {
                    ForEach(model.totalBalancesByCurrency, id: \.currency) { item in
                        Text(UsageFormatters.formatCurrency(amount: item.amount, currency: item.currency))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(MagpieTheme.fg)
                            .monospacedDigit()
                    }
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9)
                .fill(MagpieTheme.cardSub)
                .overlay(
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(MagpieTheme.cardBorder, lineWidth: 0.5)
                )
        )
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 8) {
            Text(model.selectedFilter == .balances ? "No API balance providers configured" : "No providers enabled")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(MagpieTheme.fg2)
            Button("Configure in Settings…", action: onOpenSettings)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(MagpieTheme.accent)
                .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 8) {
            let cadenceText = model.config.refreshIntervalMinutes == 0
                ? "Manual refresh"
                : "Auto \(model.config.refreshIntervalMinutes)m"
            Text("\(model.snapshots.count) providers · \(cadenceText)")
                .font(.system(size: 10.5))
                .foregroundStyle(MagpieTheme.faint)

            Spacer()

            Button("Settings…", action: onOpenSettings)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(MagpieTheme.fg2)
                .buttonStyle(.plain)

            Text("·")
                .font(.system(size: 11))
                .foregroundStyle(MagpieTheme.faint)

            Button("Quit", action: onQuit)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(MagpieTheme.fg2)
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        model.copiedHint = text
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            if model.copiedHint == text {
                model.copiedHint = nil
            }
        }
    }
}

private struct MiniHeaderRingView: View {
    let fraction: Double?
    let severity: QuotaSeverity

    var body: some View {
        ZStack {
            Circle()
                .stroke(MagpieTheme.fg.opacity(0.18), lineWidth: 2)
            if let f = fraction {
                Circle()
                    .trim(from: 0, to: CGFloat(min(max(f, 0), 1)))
                    .stroke(
                        severity == .healthy ? MagpieTheme.accent : MagpieTheme.barColor(for: severity),
                        style: StrokeStyle(lineWidth: 2, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: 14, height: 14)
    }
}

// MARK: - Translucent Glass Provider Card (.subscription-card / .pq-card)

private struct ProviderCardView: View {
    let snapshot: ProviderSnapshot
    let percentageMode: PercentageDisplayMode
    let isCollapsed: Bool
    let isRefreshing: Bool
    let copiedHint: String?
    let onToggleCollapse: () -> Void
    let onRefresh: () -> Void
    let onCopyCommand: (String) -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            cardHeader

            if !isCollapsed {
                cardBody
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isHovered ? MagpieTheme.cardHover : MagpieTheme.card)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(MagpieTheme.cardBorder, lineWidth: 0.5)
                )
        )
        .onHover { isHovered = $0 }
    }

    private var cardHeader: some View {
        HStack(spacing: 7) {
            ProviderBrandIconView(kind: snapshot.kind, size: 17)

            Text(snapshot.displayName)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(MagpieTheme.fg)
                .lineLimit(1)

            if let badge = snapshot.badgeText, !badge.isEmpty {
                Text(badge)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(MagpieTheme.muted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(MagpieTheme.pill))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if isCollapsed, let summary = collapsedSummaryText {
                Text(summary)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(MagpieTheme.fg2)
                    .monospacedDigit()
            }

            Button(action: onRefresh) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(isRefreshing ? MagpieTheme.accent : MagpieTheme.muted)
                    .rotationEffect(.degrees(isRefreshing ? 360 : 0))
                    .animation(
                        isRefreshing
                            ? .linear(duration: 0.85).repeatForever(autoreverses: false)
                            : .default,
                        value: isRefreshing
                    )
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .opacity(isHovered || isRefreshing ? 1 : 0.25)
            .help("Refresh \(snapshot.displayName)")

            Button(action: onToggleCollapse) {
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(MagpieTheme.faint)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
        }
    }

    private var collapsedSummaryText: String? {
        if let bal = snapshot.balance {
            return UsageFormatters.formatCurrency(amount: bal.primaryAmount, currency: bal.currency)
        }
        if let frac = snapshot.lowestRemainingFraction {
            let shown = percentageMode == .remaining ? frac : (1.0 - frac)
            return UsageFormatters.formatPercentage(shown)
        }
        return nil
    }

    @ViewBuilder
    private var cardBody: some View {
        switch snapshot.status {
        case .idle:
            Text("Click refresh to fetch latest usage.")
                .font(.system(size: 11))
                .foregroundStyle(MagpieTheme.muted)

        case .loading:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("Checking…")
                    .font(.system(size: 11))
                    .foregroundStyle(MagpieTheme.muted)
            }

        case .unavailable(let reason, let actionHint):
            VStack(alignment: .leading, spacing: 6) {
                Text(reason)
                    .font(.system(size: 11))
                    .foregroundStyle(MagpieTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                if let cmd = actionHint, !cmd.isEmpty {
                    Button {
                        onCopyCommand(cmd)
                    } label: {
                        HStack(spacing: 5) {
                            Text(cmd)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(MagpieTheme.fg2)
                            Image(systemName: copiedHint == cmd ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 9.5))
                                .foregroundStyle(copiedHint == cmd ? MagpieTheme.green : MagpieTheme.accent)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(MagpieTheme.cardSub)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .strokeBorder(MagpieTheme.cardBorder, lineWidth: 0.5)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Click to copy command")
                }
            }

        case .error(let message):
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(MagpieTheme.red)
                    .frame(width: 14, height: 14)
                    .background(Circle().fill(MagpieTheme.redSoft))
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(MagpieTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

        case .ready:
            VStack(alignment: .leading, spacing: 8) {
                if let balance = snapshot.balance {
                    BalanceBlockView(balance: balance)
                }

                if !snapshot.windows.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(snapshot.windows) { window in
                            QuotaWindowRowView(window: window, percentageMode: percentageMode)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Quota Window Row (.quota-track + .q-elapsed tick + reset countdown)

private struct QuotaWindowRowView: View {
    let window: QuotaWindow
    let percentageMode: PercentageDisplayMode

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(window.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(MagpieTheme.fg)
                    .lineLimit(1)

                if let sub = window.subtitle, !sub.isEmpty {
                    Text(sub)
                        .font(.system(size: 10.5))
                        .foregroundStyle(MagpieTheme.faint)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text(percentageLabel)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(window.severity == .healthy ? MagpieTheme.fg : MagpieTheme.barColor(for: window.severity))
                    .monospacedDigit()
            }

            // Crisp 4pt Magpie progress track + .q-elapsed tick
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(MagpieTheme.pill)
                    if let fill = barFillFraction {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(MagpieTheme.barColor(for: window.severity))
                            .frame(width: max(fill > 0 ? 3 : 0, geo.size.width * fill))
                    }
                    // Magpie `.q-elapsed` vertical time-elapsed tick
                    if let elapsed = window.elapsedFraction() {
                        let tickFraction = percentageMode == .remaining ? (1.0 - elapsed) : elapsed
                        Rectangle()
                            .fill(MagpieTheme.muted.opacity(0.8))
                            .frame(width: 1, height: 8)
                            .offset(x: max(0, min(geo.size.width - 1, geo.size.width * tickFraction)))
                    }
                }
            }
            .frame(height: 6)

            HStack(spacing: 6) {
                if let resetLine = resetCaption {
                    Text(resetLine)
                        .font(.system(size: 10.5))
                        .foregroundStyle(MagpieTheme.faint)
                        .monospacedDigit()
                }
                if let pace = window.paceRatio(), pace > 1.05 {
                    Text(String(format: "· %.1f× pace", pace))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(MagpieTheme.amber)
                        .monospacedDigit()
                }
                Spacer(minLength: 4)
                if let detail = window.detailText, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(MagpieTheme.muted)
                        .monospacedDigit()
                }
            }
        }
    }

    private var barFillFraction: Double? {
        guard !window.disabled, let rem = window.remainingFraction else { return nil }
        return percentageMode == .remaining ? rem : (1.0 - rem)
    }

    private var percentageLabel: String {
        if window.disabled { return "Disabled" }
        guard let rem = window.remainingFraction else { return "—" }
        switch percentageMode {
        case .remaining:
            return "\(UsageFormatters.formatPercentage(rem)) left"
        case .used:
            return "\(UsageFormatters.formatPercentage(1.0 - rem)) used"
        }
    }

    private var resetCaption: String? {
        if let resetAt = window.resetAt {
            let countdown = UsageFormatters.formatResetCountdown(to: resetAt)
            if let clock = UsageFormatters.formatResetClock(resetAt) {
                return "Resets in \(countdown) · \(clock)"
            }
            return "Resets in \(countdown)"
        }
        if let desc = window.resetDescription, !desc.isEmpty {
            return desc
        }
        return nil
    }
}

// MARK: - API Balance Block (.quota-balance)

private struct BalanceBlockView: View {
    let balance: BalanceSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(balance.primaryLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(MagpieTheme.muted)

                Spacer()

                Text(UsageFormatters.formatCurrency(amount: balance.primaryAmount, currency: balance.currency))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(MagpieTheme.fg)
                    .monospacedDigit()
            }

            if let rem = balance.remainingFraction {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(MagpieTheme.pill)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(MagpieTheme.barColor(for: QuotaSeverity.from(remainingFraction: rem)))
                            .frame(width: max(rem > 0 ? 3 : 0, geo.size.width * rem))
                    }
                }
                .frame(height: 4)
            }

            if !balance.breakdown.isEmpty {
                HStack(spacing: 6) {
                    ForEach(balance.breakdown) { item in
                        HStack(spacing: 3.5) {
                            Text(item.label)
                                .foregroundStyle(MagpieTheme.faint)
                            Text(item.value)
                                .foregroundStyle(MagpieTheme.fg2)
                                .monospacedDigit()
                        }
                        .font(.system(size: 10.5))
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2.5)
                        .background(
                            RoundedRectangle(cornerRadius: 5.5)
                                .fill(MagpieTheme.cardSub)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5.5)
                                        .strokeBorder(MagpieTheme.cardBorder, lineWidth: 0.5)
                                )
                        )
                    }
                }
            }
        }
    }
}
