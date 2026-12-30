import SwiftUI

/// Magpie app.css: .text.primary, .text.action, .text, .text.danger, .icon and .tile.
struct MagpieButton: ButtonStyle {
    enum Kind { case primary, secondary, ghost, danger, icon, tile }
    let kind: Kind
    init(_ kind: Kind) { self.kind = kind }

    func makeBody(configuration: Configuration) -> some View {
        Face(kind: kind, configuration: configuration)
    }

    // Hover belongs to a single rendered button, including when a parent sets the style.
    private struct Face: View {
        let kind: Kind
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hover = false
        private var active: Bool { enabled && (hover || configuration.isPressed) }
        private var sizedByLabel: Bool { kind == .tile || kind == .icon }

        private var ink: Color {
            switch kind {
            case .primary: MagpieTheme.accentInk
            case .danger: MagpieTheme.red
            case .tile: MagpieTheme.fg
            case .secondary: active ? MagpieTheme.fg : MagpieTheme.fg2
            case .ghost, .icon: active ? MagpieTheme.fg : MagpieTheme.muted
            }
        }

        private var fill: Color {
            switch kind {
            case .primary: MagpieTheme.accent
            case .danger: MagpieTheme.red.opacity(active ? 0.14 : 0.035)
            case .secondary, .ghost, .icon, .tile:
                configuration.isPressed ? MagpieTheme.pillHover : (active ? MagpieTheme.pill : .clear)
            }
        }

        private var border: Color {
            switch kind {
            case .secondary: MagpieTheme.fg.opacity(active ? 0.32 : 0.16)
            case .danger: MagpieTheme.red.opacity(active ? 0.45 : 0.24)
            default: .clear
            }
        }

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: kind == .tile ? 8 : 7, style: .continuous)
            configuration.label
                .font(sizedByLabel ? nil : .system(size: 12, weight: kind == .primary ? .medium : .regular))
                .foregroundStyle(ink)
                .padding(.horizontal, sizedByLabel ? 0 : kind == .ghost ? 7 : 10)
                .frame(minHeight: sizedByLabel ? nil : kind == .ghost ? 22 : 27)
                .background {
                    shape.fill(fill).brightness(kind == .primary && active ? (configuration.isPressed ? -0.06 : 0.06) : 0)
                }
                .overlay(shape.strokeBorder(border, lineWidth: 0.75).allowsHitTesting(false))
                .contentShape(shape)
                .opacity(enabled ? 1 : 0.48)
                .scaleEffect(reduceMotion || !configuration.isPressed ? 1 : kind == .icon ? 0.90 : 0.96)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: active)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
                .onHover { hover = $0 }
        }
    }
}

/// Keep the native menu and keyboard navigation, without the AppKit popup bezel.
struct MagpieMenuTrigger: ViewModifier {
    @State private var hover = false
    func body(content: Content) -> some View {
        content.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .font(.system(size: 12)).foregroundStyle(hover ? MagpieTheme.fg : MagpieTheme.fg2)
            .padding(.leading, 9).padding(.trailing, 6).frame(height: 24)
            .background(hover ? MagpieTheme.pillHover : MagpieTheme.pill, in: RoundedRectangle(cornerRadius: 7))
            .onHover { hover = $0 }
    }
}

struct MagpieToggle: ToggleStyle {
    var checkbox = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 7) {
                if checkbox {
                    RoundedRectangle(cornerRadius: 4).fill(configuration.isOn ? MagpieTheme.accent : .clear)
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(MagpieTheme.fg.opacity(0.2)))
                        .overlay {
                            if configuration.isOn {
                                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(MagpieTheme.accentInk)
                            }
                        }.frame(width: 14, height: 14)
                    configuration.label
                } else {
                    Capsule().fill(configuration.isOn ? MagpieTheme.accent : MagpieTheme.fg.opacity(0.2))
                        .frame(width: 30, height: 17)
                        .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                            Circle().fill(.white).frame(width: 13, height: 13).padding(2)
                        }
                }
            }.frame(minHeight: 24).contentShape(Rectangle())
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: configuration.isOn)
        }.buttonStyle(.plain)
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.automatic) }
    }
}
