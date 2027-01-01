import SwiftUI
import OnlyUsageCore

private let sources: [ProviderKind] = [.claudeCode, .codex, .antigravity]
private func tone(_ source: ProviderKind) -> Color {
    switch source {
    case .claudeCode: .orange
    case .codex: .blue
    default: .purple
    }
}
private func compact(_ count: Int64) -> String {
    guard count > 0 else { return "—" }
    return count.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)).locale(Locale(identifier: "en_US")))
}

struct TokenOverview: View {
    let history: TokenHistory
    @State private var range = 2
    private let periods = [1, 7, 30, 365]

    var body: some View {
        let today = Calendar.current.startOfDay(for: .now)
        let totals = periods.map { history.totals(days: $0, ending: today) }
        return VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 12) {
                ForEach(periods.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(["1 day", "1 week", "1 month", "1 year"][i]).font(.callout).foregroundStyle(MagpieTheme.panelLabel)
                        let n = totals[i].values.reduce(0, +)
                        Text(compact(n)).font(.system(size: 18, weight: .semibold)).minimumScaleFactor(0.75).help(n.formatted())
                    }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            share(totals[range]).padding(.top, 3)
            TokenActivity(history: history, today: today).padding(.top, 8)
        }.monospacedDigit()
    }

    @ViewBuilder private func share(_ counts: [ProviderKind: Int64]) -> some View {
        let total = counts.values.reduce(0, +)
        let visible = sources.filter { counts[$0] != nil }.sorted { counts[$0, default: 0] > counts[$1, default: 0] }
        VStack(spacing: 9) {
            HStack(spacing: 10) {
                if total > 0 {
                    ForEach(visible, id: \.self) { kind in
                        let percent = (Double(counts[kind, default: 0]) / Double(total)).formatted(.percent.precision(.fractionLength(0)))
                        let title = kind.defaultDisplayName + " " + percent
                        HStack(spacing: 4) {
                            Circle().fill(tone(kind)).frame(width: 7, height: 7)
                            ProviderBrandIconView(mark: ProviderMark(kind), size: 14)
                            Text(percent)
                        }.accessibilityElement(children: .ignore).accessibilityLabel(title).help(title)
                    }
                    ViewThatFits(in: .horizontal) {
                        Text("·  " + compact(total) + " Tokens").fixedSize()
                        Text("·  " + compact(total))
                    }.foregroundStyle(MagpieTheme.panelLabel).help(total.formatted() + " Tokens")
                } else {
                    Text("No token activity").foregroundStyle(MagpieTheme.panelLabel)
                }
                Spacer(minLength: 0)
                TokenTabs(names: ["1D", "1W", "1M", "1Y"], selection: $range).fixedSize()
            }.font(.system(size: 11.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            if total > 0 { shareBar(counts, visible: visible, total: total) }
        }
    }

    private func shareBar(_ counts: [ProviderKind: Int64], visible: [ProviderKind], total: Int64) -> some View {
        GeometryReader { proxy in
            HStack(spacing: 4) {
                ForEach(visible, id: \.self) { source in
                    let fraction = Double(counts[source, default: 0]) / Double(total)
                    let width = (proxy.size.width - CGFloat(visible.count - 1) * 4) * fraction
                    let percent = fraction.formatted(.percent.precision(.fractionLength(0)))
                    let title = source.defaultDisplayName + "  " + percent
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 5) {
                            ProviderBrandIconView(mark: ProviderMark(source), size: 18)
                            Text(percent)
                        }.fixedSize().padding(.horizontal, 6)
                        ProviderBrandIconView(mark: ProviderMark(source), size: 16).padding(.horizontal, 3)
                        Color.clear
                    }.fontWeight(.semibold).frame(width: width, height: 44)
                        .foregroundStyle(MagpieTheme.fg)
                        .background(tone(source).opacity(0.26), in: RoundedRectangle(cornerRadius: 4))
                        .accessibilityElement(children: .ignore).accessibilityLabel(title)
                        .help(title + " · " + counts[source, default: 0].formatted())
                }
            }.clipShape(RoundedRectangle(cornerRadius: 14))
        }.frame(height: 44)
    }
}

private struct TokenTabs: View {
    let names: [String]
    @Binding var selection: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(names.indices, id: \.self) { i in
                Button { selection = i } label: {
                    Text(names[i]).font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(.primary.opacity(selection == i ? 0.17 : 0.055), in: Capsule())
                        .foregroundStyle(selection == i ? MagpieTheme.fg : MagpieTheme.panelLabel)
                }.accessibilityAddTraits(selection == i ? .isSelected : [])
            }
        }
    }
}

struct TokenActivity: View {
    let history: TokenHistory
    let today: Date
    @State private var mode = 0

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Token activity").fontWeight(.semibold)
                Spacer()
                TokenTabs(names: ["Daily", "Weekly", "Cumulative"], selection: $mode)
            }
            ActivityGrid(history: history, today: today, mode: mode)
        }
    }
}

struct ProviderTotals: View {
    let usage: TokenHistory.Detail

    var body: some View {
        HStack(spacing: 8) {
            total("1 day", usage.daily.last?.tokens ?? 0)
            total("30 days", usage.daily.reduce(0) { $0 + $1.tokens })
            total("All time", usage.total)
        }
    }

    private func total(_ title: String, _ count: Int64) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout).foregroundStyle(MagpieTheme.panelLabel)
            Text(count == 0 ? "0" : compact(count)).font(.system(size: 19, weight: .semibold))
        }.frame(maxWidth: .infinity, alignment: .leading).help(count.formatted() + " tokens")
    }
}

struct DailyTokens: View {
    let usage: TokenHistory.Detail

    var body: some View {
        let peak = max(1, usage.daily.lazy.map(\.tokens).max() ?? 0)
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Daily tokens").fontWeight(.semibold)
                Text("30 days").font(.callout).foregroundStyle(MagpieTheme.panelLabel)
            }
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(usage.daily, id: \.date) { day in
                    let ratio = Double(day.tokens) / Double(peak)
                    let label = day.date.formatted(.dateTime.month().day()) + " · " + day.tokens.formatted() + " tokens"
                    RoundedRectangle(cornerRadius: 3)
                        .fill(MagpieTheme.fg.opacity(day.tokens == 0 ? 0.2 : 0.48 + ratio * 0.52))
                        .frame(height: max(2, 62 * ratio))
                        .frame(height: 62, alignment: .bottom).contentShape(Rectangle())
                        .accessibilityLabel(label).help(label)
                }
            }
        }
    }
}

// Adapted from QuotaView's IslandUsageBento: local-day columns and weekly bar modes.
private struct ActivityGrid: View {
    let today: Date
    let mode: Int
    let dates: [Date]
    let cells: [Int64]
    let maximum: Int64
    @State private var hover: Int?
    @Environment(\.colorScheme) private var scheme

    init(history: TokenHistory, today: Date, mode: Int) {
        self.today = today
        self.mode = mode
        let cal = Calendar.current
        let offset = (cal.component(.weekday, from: today) + 7 - cal.firstWeekday) % 7
        let days = (0..<371).compactMap { cal.date(byAdding: .day, value: $0 - 364 - offset, to: today) }
        dates = days
        let amounts = days.map { day in day > today ? 0 : history.days.values.reduce(Int64(0)) { $0 + ($1[day] ?? 0) } }
        if mode == 0 { cells = amounts }
        else {
            var sum: Int64 = 0
            cells = stride(from: 0, to: amounts.count, by: 7).map { start in
                let week = amounts[start..<(start + 7)].reduce(0, +)
                sum += week
                return mode == 1 ? week : sum
            }
        }
        maximum = max(1, cells.max() ?? 0)
    }

    var body: some View {
        GeometryReader { proxy in
            let pitch = proxy.size.width / 53
            let side = pitch - 2
            VStack(spacing: 6) {
                let cellInk = scheme == .dark ? Color(white: 0.97) : Color(white: 0.11)
                Canvas { context, _ in
                    for column in 0..<53 {
                        for row in 0..<7 {
                            let index = mode == 0 ? column * 7 + row : column
                            if mode == 0 && dates[index] > today { continue }
                            let value = Double(cells[index]) / Double(maximum)
                            let intensity = mode == 0 ? sqrt(value) : (ceil(value * 7) >= Double(7 - row) ? 0.86 : 0)
                            let rect = CGRect(x: CGFloat(column) * pitch, y: CGFloat(row) * pitch, width: side, height: side)
                            let path = Path(roundedRect: rect, cornerRadius: 1.65)
                            context.fill(path, with: .color(cellInk.opacity(0.12 + intensity * 0.86)))
                            if hover == index { context.stroke(path, with: .color(.primary), lineWidth: 1) }
                        }
                    }
                }.frame(height: pitch * 7).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        guard case .active(let point) = phase else { hover = nil; return }
                        let col = min(52, max(0, Int(point.x / pitch)))
                        let day = col * 7 + min(6, max(0, Int(point.y / pitch)))
                        hover = mode == 0 ? (dates[day] > today ? nil : day) : col
                    }
                if let hover, cells.indices.contains(hover) {
                    let date = dates[mode == 0 ? hover : hover * 7]
                    Text(date.formatted(.dateTime.month().day().year()) + " · " + cells[hover].formatted() + " tokens")
                } else {
                    HStack(spacing: 0) {
                        ForEach(0..<12, id: \.self) { index in
                            Text(dates[14 + index * 30].formatted(.dateTime.month(.abbreviated))).frame(maxWidth: .infinity)
                        }
                    }
                }
            }.font(.system(size: 10, weight: .medium)).foregroundStyle(MagpieTheme.panelLabel)
        }.frame(height: 94).onChange(of: mode) { hover = nil }
    }
}
