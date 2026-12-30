import AppKit
import MagpieUsageCore
import SwiftUI

/// Loads crisp bundled vector PDF brand icons (and the Magpie tray bird silhouette)
/// with automatic Light/Dark mode template tinting for monochrome logos.
enum BrandIconLoader {
    private static func iconURL(named fileName: String) -> URL? {
        if let url = Bundle.module.url(forResource: fileName, withExtension: nil, subdirectory: "Resources/Icons") {
            return url
        }
        if let url = Bundle.main.url(forResource: fileName, withExtension: nil, subdirectory: "Icons") {
            return url
        }
        if let url = Bundle.main.url(forResource: fileName, withExtension: nil, subdirectory: "MagpieUsage_MagpieUsageApp.bundle/Contents/Resources/Resources/Icons") {
            return url
        }
        if let url = Bundle.main.url(forResource: fileName, withExtension: nil, subdirectory: "MagpieUsage_MagpieUsageApp.bundle/Resources/Icons") {
            return url
        }
        return nil
    }

    static func resourceSpec(for kind: ProviderKind) -> (fileName: String, isTemplate: Bool) {
        switch kind {
        case .antigravity: return ("antigravity.pdf", false)
        case .codex: return ("codex.pdf", false)
        case .claudeCode: return ("claudecode.pdf", false)
        case .geminiCLI: return ("gemini.pdf", false)
        case .openRouter: return ("openrouter.pdf", true)
        case .deepSeek: return ("deepseek.pdf", false)
        case .siliconFlow: return ("siliconflow.pdf", false)
        case .moonshot: return ("kimi.pdf", true)
        case .miniMax: return ("minimax.pdf", false)
        case .openAIAdmin: return ("openai.pdf", true)
        case .anthropicAdmin: return ("anthropic.pdf", true)
        case .customRelay: return ("newapi.pdf", false)
        }
    }

    @MainActor private static var images: [ProviderKind: NSImage] = [:]

    @MainActor
    static func nsImage(for kind: ProviderKind) -> NSImage? {
        if let cached = images[kind] { return cached }
        let spec = resourceSpec(for: kind)
        guard let url = iconURL(named: spec.fileName),
              let image = NSImage(contentsOf: url)
        else {
            return nil
        }
        image.isTemplate = spec.isTemplate
        images[kind] = image
        return image
    }

    static func trayBirdImage() -> NSImage? {
        if let url = iconURL(named: "tray-magpie.png"),
           let image = NSImage(contentsOf: url)
        {
            image.size = NSSize(width: 17, height: 17)
            image.isTemplate = true
            return image
        }
        if let symbol = NSImage(systemSymbolName: "bird.fill", accessibilityDescription: "Magpie Usage") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
            let img = symbol.withSymbolConfiguration(cfg) ?? symbol
            img.isTemplate = true
            return img
        }
        return nil
    }
}

struct ProviderBrandIconView: View {
    let kind: ProviderKind
    var size: CGFloat = 17

    var body: some View {
        if let img = BrandIconLoader.nsImage(for: kind) {
            let spec = BrandIconLoader.resourceSpec(for: kind)
            Image(nsImage: img)
                .renderingMode(spec.isTemplate ? .template : .original)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(spec.isTemplate ? MagpieTheme.fg : .primary)
                .frame(width: size, height: size)
        } else {
            Text(kind.shortMonogram)
                .font(.system(size: size * 0.52, weight: .bold, design: .rounded))
                .foregroundStyle(MagpieTheme.brandColor(for: kind))
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: size * 0.28)
                        .fill(MagpieTheme.brandColor(for: kind).opacity(0.14))
                )
        }
    }
}
