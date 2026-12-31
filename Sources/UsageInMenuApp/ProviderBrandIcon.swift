import AppKit
import UsageInMenuCore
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
        if let url = Bundle.main.url(forResource: fileName, withExtension: nil, subdirectory: "UsageInMenu_UsageInMenuApp.bundle/Contents/Resources/Resources/Icons") {
            return url
        }
        if let url = Bundle.main.url(forResource: fileName, withExtension: nil, subdirectory: "UsageInMenu_UsageInMenuApp.bundle/Resources/Icons") {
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
    @MainActor private static var resources: [String: Data] = [:]
    @MainActor private(set) static var zhipu: NSImage?
    @MainActor private static var pictures: [ProviderIcon: NSImage] = [:]

    @MainActor static func cache(_ image: CGImage, as icon: ProviderIcon) {
        pictures[icon] = NSImage(cgImage: image, size: .zero)
    }

    @MainActor static func custom(_ icon: ProviderIcon?) -> NSImage? {
        guard let icon else { return nil }
        switch icon {
        case .builtin(let kind): return nsImage(for: kind)
        case .zhipu: return zhipu
        case .picture, .letter: return pictures[icon]
        }
    }

    @MainActor static func preload(_ accounts: [APIAccountConfig], store: ConfigStore) async {
        let icons = Set(accounts.compactMap(\.icon))
        guard !icons.isEmpty else { return }
        let loaded = await Task.detached {
            icons.compactMap { icon in icon.load(from: store).map { (icon, $0) } }
        }.value
        for (icon, image) in loaded { cache(image, as: icon) }
    }

    @MainActor static func prepare() async {
        resources = await Task.detached {
            var files: [String: Data] = [:]
            for file in ProviderKind.allCases.map({ resourceSpec(for: $0).fileName }) + ["tray-magpie.png", "zhipu.svg"] {
                if let url = iconURL(named: file) { files[file] = try? Data(contentsOf: url) }
            }
            if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
                ?? Bundle.module.url(forResource: "icon_512x512@2x", withExtension: "png", subdirectory: "Resources/AppIcon.iconset") {
                files["app"] = try? Data(contentsOf: url)
            }
            return files
        }.value
        zhipu = resources.removeValue(forKey: "zhipu.svg").flatMap(NSImage.init(data:))
        if let data = resources.removeValue(forKey: "app"), let icon = NSImage(data: data) {
            NSApp.applicationIconImage = icon
        }
    }

    @MainActor
    static func nsImage(for kind: ProviderKind) -> NSImage? {
        if let cached = images[kind] { return cached }
        let spec = resourceSpec(for: kind)
        guard let data = resources.removeValue(forKey: spec.fileName),
              let image = NSImage(data: data)
        else {
            return nil
        }
        image.isTemplate = spec.isTemplate
        images[kind] = image
        return image
    }

    @MainActor static func trayBirdImage() -> NSImage? { bird }
    @MainActor private static let bird: NSImage? = {
        if let data = resources.removeValue(forKey: "tray-magpie.png"),
           let image = NSImage(data: data)
        {
            image.size = NSSize(width: 17, height: 17)
            image.isTemplate = true
            return image
        }
        if let symbol = NSImage(systemSymbolName: "bird.fill", accessibilityDescription: "Usage in Menu") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
            let img = symbol.withSymbolConfiguration(cfg) ?? symbol
            img.isTemplate = true
            return img
        }
        return nil
    }()
}

struct ProviderBrandIconView: View {
    let kind: ProviderKind
    var size: CGFloat = 17
    var brand: NSImage?

    var body: some View {
        if let img = brand ?? BrandIconLoader.nsImage(for: kind) {
            let template = img.isTemplate
            Image(nsImage: img)
                .renderingMode(template ? .template : .original)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(template ? MagpieTheme.fg : .primary)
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
