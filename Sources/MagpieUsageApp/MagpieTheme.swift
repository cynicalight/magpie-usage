import AppKit
import MagpieUsageCore
import SwiftUI

/// Design tokens 1:1 matching `yetone/magpie`'s `app.css` frosted tray panel and chart palette.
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

    // Surface tokens (body.panel)
    static let panelBg     = dynamic(light: 0xF2F2F5, dark: 0x1B1C20, lightAlpha: 0.78, darkAlpha: 0.82)
    static let card        = dynamic(light: 0xFFFFFF, dark: 0x25262C)
    static let cardHover   = dynamic(light: 0xFAFAFC, dark: 0x2A2B32)
    static let cardSub     = dynamic(light: 0xF8F8FA, dark: 0x212227)
    static let popBg       = dynamic(light: 0xFFFFFF, dark: 0x26262B, lightAlpha: 0.96, darkAlpha: 0.96)
    static let pill        = dynamic(light: 0xF1F1F4, dark: 0x2E2F36)
    static let pillHover   = dynamic(light: 0xE9E9EE, dark: 0x383942)
    static let segTrack    = dynamic(light: 0xE6E6EB, dark: 0xFFFFFF, lightAlpha: 1.0, darkAlpha: 0.05)
    static let segThumb    = dynamic(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 1.0, darkAlpha: 0.15)
    static let line        = dynamic(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.07, darkAlpha: 0.07)
    static let lineSoft    = dynamic(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.05, darkAlpha: 0.05)

    // Ink tokens
    static let fg          = dynamic(light: 0x1C1C21, dark: 0xEDEDF1)
    static let fg2         = dynamic(light: 0x4B4B53, dark: 0xB9B9C1)
    static let muted       = dynamic(light: 0x63636B, dark: 0x9C9CA6)
    static let faint       = dynamic(light: 0x6E6E76, dark: 0x90909A)

    // Semantic tokens
    static let accent      = dynamic(light: 0x4F46E5, dark: 0xA5B4FC)
    static let accentSoft  = dynamic(light: 0xEEEDFD, dark: 0x2B2C47)
    static let green       = dynamic(light: 0x189A58, dark: 0x6FD99B)
    static let greenSoft   = dynamic(light: 0xE4F6EC, dark: 0x1E3A2B)
    static let amber       = dynamic(light: 0xB45309, dark: 0xF2B544)
    static let amberSoft   = dynamic(light: 0xFBF0DF, dark: 0x3F3220)
    static let red         = dynamic(light: 0xC13232, dark: 0xF28B82)
    static let redSoft     = dynamic(light: 0xFBE9E9, dark: 0x45272A)

    // Chart categorical series palette (--c1 .. --c7 from app.css)
    static let c1          = dynamic(light: 0x2563EB, dark: 0x60A5FA)
    static let c2          = dynamic(light: 0xD97706, dark: 0xFBBF24)
    static let c3          = dynamic(light: 0x059669, dark: 0x34D399)
    static let c4          = dynamic(light: 0xDB2777, dark: 0xF472B6)
    static let c5          = dynamic(light: 0x0891B2, dark: 0x22D3EE)
    static let c6          = dynamic(light: 0x7C3AED, dark: 0xA78BFA)
    static let c7          = dynamic(light: 0x64748B, dark: 0x94A3B8)

    static func barColor(for severity: QuotaSeverity) -> Color {
        switch severity {
        case .healthy: return accent
        case .warning: return amber
        case .critical: return red
        case .unknown: return muted
        }
    }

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

/// Native macOS frosted backdrop (`NSVisualEffectView`) matching Magpie's tray panel glass.
struct FrostedPanelBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}
