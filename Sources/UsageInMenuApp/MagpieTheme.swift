import AppKit
import UsageInMenuCore
import SwiftUI

/// Design tokens matching `yetone/magpie`'s frosted tray panel & settings window (`app.css`).
enum MagpieTheme {
    private static func dynamic(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1.0, darkAlpha: CGFloat = 1.0) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            let alpha = isDark ? darkAlpha : lightAlpha
            let r = CGFloat((hex >> 16) & 0xFF) / 255.0
            let g = CGFloat((hex >> 8) & 0xFF) / 255.0
            let b = CGFloat(hex & 0xFF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
        })
    }

    // The window's layer mask and the glass backdrop share the same continuous corners.
    static let panelRadius: CGFloat = 26
    static let panelShape = RoundedRectangle(cornerRadius: panelRadius, style: .continuous)
    static let panelRim      = dynamic(light: 0x243354, dark: 0xE2EDFF, lightAlpha: 0.20, darkAlpha: 0.22)
    static let panelTint     = dynamic(light: 0xF2F5FB, dark: 0x090D16, lightAlpha: 0.16, darkAlpha: 0.42)
    static let panelSurface  = dynamic(light: 0xFFFFFF, dark: 0x1B1E27, lightAlpha: 0.46, darkAlpha: 0.40)
    static let panelLabel    = dynamic(light: 0x424550, dark: 0xD1D4DD)
    static let paceGreen     = dynamic(light: 0x006B3B, dark: 0x85E9B1)
    static let paceAmber     = dynamic(light: 0x944300, dark: 0xFFCA63)
    static let ringGreen     = dynamic(light: 0x008549, dark: 0x40E852)
    static let ringAmber     = dynamic(light: 0xAC6600, dark: 0xFFC429)
    static let ringRed       = dynamic(light: 0xC3332D, dark: 0xFF5247)
    static let card          = dynamic(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.38, darkAlpha: 0.075)
    static let tabTrack      = dynamic(light: 0x18181B, dark: 0x09090B, lightAlpha: 0.055, darkAlpha: 0.27)
    static let tabSelection  = dynamic(light: 0xFFFFFF, dark: 0x434347)
    static let cardBorder    = dynamic(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.08, darkAlpha: 0.11)

    // Solid opaque tooltip surface (zero bleed-through over chart/legend)
    static let tooltipSolid  = dynamic(light: 0xFFFFFF, dark: 0x26262C, lightAlpha: 1.0, darkAlpha: 1.0)
    static let tooltipBorder = dynamic(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.12, darkAlpha: 0.16)

    // Settings window surfaces
    static let settingsCanvas = dynamic(light: 0xF4F4F6, dark: 0x1A1A1E)
    static let settingsCard   = dynamic(light: 0xFFFFFF, dark: 0x232327)

    static let pill          = dynamic(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.06, darkAlpha: 0.09)
    static let pillHover     = dynamic(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.10, darkAlpha: 0.14)
    static let line          = dynamic(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.09, darkAlpha: 0.10)
    static let lineSoft      = dynamic(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.06, darkAlpha: 0.06)

    // Ink tokens
    static let fg            = dynamic(light: 0x1C1C21, dark: 0xEDEDF1)
    static let fg2           = dynamic(light: 0x4B4B53, dark: 0xB9B9C1)
    static let muted         = dynamic(light: 0x68686F, dark: 0x9C9CA6)
    static let faint         = dynamic(light: 0x6E6E76, dark: 0x90909A)

    // Semantic tokens
    static let accent        = dynamic(light: 0x4F46E5, dark: 0xA5B4FC)
    static let accentInk     = dynamic(light: 0xFFFFFF, dark: 0x14142A)
    static let red           = dynamic(light: 0xC13232, dark: 0xF28B82)
    static let green         = dynamic(light: 0x189A58, dark: 0x6FD99B)
    static let amber         = dynamic(light: 0xB45309, dark: 0xF2B544)

    // Chart categorical palette (--c1 .. --c7 from app.css)
    static let c1            = dynamic(light: 0x2563EB, dark: 0x60A5FA)
    static let c2            = dynamic(light: 0xD97706, dark: 0xFBBF24)
    static let c3            = dynamic(light: 0x059669, dark: 0x34D399)
    static let c4            = dynamic(light: 0xDB2777, dark: 0xF472B6)
    static let c5            = dynamic(light: 0x0891B2, dark: 0x22D3EE)
    static let c6            = dynamic(light: 0x7C3AED, dark: 0xA78BFA)
    static let c7            = dynamic(light: 0x64748B, dark: 0x94A3B8)

    static func brandColor(for kind: ProviderKind) -> Color {
        switch kind {
        case .antigravity: return c1
        case .codex, .openAIAdmin: return c3
        case .claudeCode, .anthropicAdmin: return c2
        case .geminiCLI: return accent
        case .openRouter: return c6
        case .deepSeek: return dynamic(light: 0x0284C7, dark: 0x38BDF8)
        case .siliconFlow: return dynamic(light: 0x6D28D9, dark: 0xA78BFA)
        case .moonshot: return c5
        case .miniMax: return c4
        case .customRelay: return c7
        }
    }
}

struct PanelAction: View {
    let symbol: String
    let title: String
    var busy = false
    var size: CGFloat = 26
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size * 0.48, weight: .medium))
                .frame(width: size, height: size).opacity(busy ? 0 : 1)
        }
        .buttonStyle(MagpieButton(.icon))
        .disabled(busy)
        .overlay {
            if busy {
                ProgressView().progressViewStyle(.circular).controlSize(size < 22 ? .mini : .small)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .accessibilityLabel(title)
        .help(title)
    }
}

