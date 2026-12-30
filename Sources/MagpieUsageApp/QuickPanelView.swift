import AppKit
import MagpieUsageCore
import SwiftUI

struct QuickPanelView: View {
    @Bindable var model: UsageViewModel
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    @State private var spinAngle: Double = 0

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            segmentedBar
                .padding(.horizontal, 12)
                .padding(.bottom, 8)

            Divider()
                .overlay(MagpieTheme.line)

            if model.filteredSnapshots.isEmpty {
                emptyState
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 8) {
                        ForEach(model.filteredSnapshots) { snapshot in
                            ProviderCardView(
                                snapshot: snapshot,
                                percentageMode: model.config.percentageMode,
                                isCollapsed: model.collapsedIDs.contains(snapshot.id),
                                isRefreshing: model.refreshingIDs.contains(snapshot.id),
                                copiedHint: model.copiedHint,
                                onToggleCollapse: { model.toggleCollapse(snapshot.id) },
                                onRefresh: { model.refreshSingle(id: snapshot.id) },
                                onCopyCommand: { cmd in copyToClipboard(cmd) }
                            )
                        }
                    }
                    .padding(12)
                }
                .frame(maxHeight: 430)
            }

            Divider()
                .overlay(MagpieTheme.line)

            footerBar
        }
        .frame(width: 372)
        .background(MagpieTheme.panelBg)
        .preferredColorScheme(preferredColorScheme)
    }

    private var preferredColorScheme: ColorScheme? {
        switch model.config.appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "bird.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MagpieTheme.fg)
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

            Button(action: { model.refreshAll() }) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(model.isRefreshing ? MagpieTheme.accent : MagpieTheme.fg2)
                    .rotationEffect(.degrees(model.isRefreshing ? 360 : 0))
                    .animation(
                        model.isRefreshing
                            ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                            : .default,
                        value: model.isRefreshing
                    )
                    .frame(width: 24, height: 24)
                    .background(MagpieTheme.pill.opacity(0.001))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help("Refresh all providers")

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(MagpieTheme.fg2)
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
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
                    withAnimation(.snappy(duration: 0.18)) {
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
                                .shadow(color: isSelected ? Color.black.opacity(0.10) : .clear, radius: 1.5, y: 0.5)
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

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "tray")
                .font(.system(size: 20))
                .foregroundStyle(MagpieTheme.faint)
            Text(model.selectedFilter == .balances ? "No API balance providers configured" : "No providers enabled")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(MagpieTheme.fg2)
            Button("Configure in Settings…", action: onOpenSettings)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(MagpieTheme.accent)
                .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 8) {
            let cadenceText = model.config.refreshIntervalMinutes == 0
                ? "Manual refresh"
                : "Every \(model.config.refreshIntervalMinutes)m"
            Text("\(model.snapshots.count) active · \(cadenceText)")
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

// MARK: - Provider Card (.subscription-card)

private struct ProviderCardView: View {
    let snapshot: ProviderSnapshot
    let percentageMode: PercentageDisplayMode
    let isCollapsed: Bool
    let isRefreshing: Bool
    let copiedHint: String?
    let onToggleCollapse: () -> Void
    let onRefresh: () -> Void
    let onCopyCommand: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            cardHeader

            if !isCollapsed {
                cardBody
            }
        }
        .padding(.horizontal, 11)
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

    private var cardHeader: some View {
        HStack(spacing: 7) {
            // Provider brand monogram badge
            Text(snapshot.kind.shortMonogram)
                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                .foregroundStyle(MagpieTheme.brandColor(for: snapshot.kind))
                .frame(width: 20, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: 5.5)
                        .fill(MagpieTheme.brandColor(for: snapshot.kind).opacity(0.13))
                )

            Text(snapshot.displayName)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(MagpieTheme.fg)
                .lineLimit(1)

            if let badge = snapshot.badgeText, !badge.isEmpty {
                Text(badge)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(MagpieTheme.muted)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1.5)
                    .background(
                        Capsule()
                            .fill(MagpieTheme.pill)
                    )
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if isCollapsed, let summary = collapsedSummaryText {
                Text(summary)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MagpieTheme.fg2)
                    .monospacedDigit()
            }

            Button(action: onRefresh) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(isRefreshing ? MagpieTheme.accent : MagpieTheme.faint)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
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
            VStack(alignment: .leading, spacing: 5) {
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
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(MagpieTheme.cardSub)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .strokeBorder(MagpieTheme.line, lineWidth: 1)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Click to copy command")
                }
            }

        case .error(let message):
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(MagpieTheme.red)
                    .padding(.top, 1)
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
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(snapshot.windows) { window in
                            QuotaWindowRowView(window: window, percentageMode: percentageMode)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Quota Window Row (.quota-track + reset countdown)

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

            // Crisp 4pt Magpie progress track
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(MagpieTheme.pill)
                    if let fill = barFillFraction {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(MagpieTheme.barColor(for: window.severity))
                            .frame(width: max(fill > 0 ? 3 : 0, geo.size.width * fill))
                    }
                }
            }
            .frame(height: 4)

            // Reset countdown & optional detail
            HStack(spacing: 6) {
                if let resetLine = resetCaption {
                    Text(resetLine)
                        .font(.system(size: 10.5))
                        .foregroundStyle(MagpieTheme.faint)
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

// MARK: - API Balance Block

private struct BalanceBlockView: View {
    let balance: BalanceSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(UsageFormatters.formatCurrency(amount: balance.primaryAmount, currency: balance.currency))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(MagpieTheme.fg)
                    .monospacedDigit()

                Text(balance.primaryLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(MagpieTheme.muted)

                Spacer()

                if let rem = balance.remainingFraction {
                    Text("\(UsageFormatters.formatPercentage(rem)) left")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(MagpieTheme.barColor(for: QuotaSeverity.from(remainingFraction: rem)))
                        .monospacedDigit()
                }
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
                        HStack(spacing: 3) {
                            Text(item.label)
                                .foregroundStyle(MagpieTheme.faint)
                            Text(item.value)
                                .foregroundStyle(MagpieTheme.fg2)
                                .monospacedDigit()
                        }
                        .font(.system(size: 10.5))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(
                            RoundedRectangle(cornerRadius: 5)
                                .fill(MagpieTheme.cardSub)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5)
                                        .strokeBorder(MagpieTheme.lineSoft, lineWidth: 1)
                                )
                        )
                    }
                }
            }
        }
    }
}
