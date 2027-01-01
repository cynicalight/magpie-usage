import AppKit
import OnlyUsageCore
import SwiftUI

struct ProviderMark: Equatable {
    let kind: ProviderKind
    let icon: ProviderIcon?
    let fallback: ProviderIcon

    init(_ kind: ProviderKind, icon: ProviderIcon? = nil, host: String? = nil) {
        self.kind = kind
        self.icon = icon
        switch (kind, host) {
        case (.customRelay, "open.bigmodel.cn"): fallback = .zhipu
        case (.customRelay, "generativelanguage.googleapis.com"): fallback = .builtin(.geminiCLI)
        case (.customRelay, "api.anthropic.com"): fallback = .builtin(.claudeCode)
        case (.customRelay, "api.deepseek.com"): fallback = .builtin(.deepSeek)
        default: fallback = .builtin(kind)
        }
    }

    init(_ account: APIAccountConfig) {
        self.init(account.kind, icon: account.icon, host: account.kind == .customRelay
                  ? URL(string: account.effectiveBaseURL)?.host?.lowercased() : nil)
    }

    @MainActor func resolve<T>(_ load: (ProviderIcon) -> T?) -> T? {
        if let icon, let image = load(icon) { return image }
        if let image = load(fallback) { return image }
        return fallback == .builtin(kind) ? nil : load(.builtin(kind))
    }

    @MainActor var image: NSImage? { resolve { BrandIconLoader.custom($0) } }
}

extension AppConfig {
    func mark(for snapshot: ProviderSnapshot, menuBar: Bool = false) -> ProviderMark {
        if snapshot.kind.category == .apiBalance, let account = apiAccounts.first(where: { $0.id == snapshot.id }) {
            return ProviderMark(account)
        }
        return ProviderMark(menuBar && snapshot.kind == .claudeCode && menuBarAnthropicLogo == true ? .anthropicAdmin : snapshot.kind)
    }
}

/// Loads crisp bundled vector PDF brand icons
/// with automatic Light/Dark mode template tinting for monochrome logos.
enum BrandIconLoader {
    private static func iconURL(named fileName: String) -> URL? {
        if let url = Bundle.module.url(forResource: fileName, withExtension: nil, subdirectory: "Resources/Icons") {
            return url
        }
        if let url = Bundle.main.url(forResource: fileName, withExtension: nil, subdirectory: "Icons") {
            return url
        }
        if let url = Bundle.main.url(forResource: fileName, withExtension: nil, subdirectory: "OnlyUsage_OnlyUsageApp.bundle/Contents/Resources/Resources/Icons") {
            return url
        }
        if let url = Bundle.main.url(forResource: fileName, withExtension: nil, subdirectory: "OnlyUsage_OnlyUsageApp.bundle/Resources/Icons") {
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
        MenuBarImage.invalidate(icon)
    }

    @MainActor static func discardRemoved(from previous: [APIAccountConfig], keeping accounts: [APIAccountConfig]) {
        let retained = Set(accounts.compactMap(\.icon))
        for account in previous {
            guard let icon = account.icon, !retained.contains(icon), pictures.removeValue(forKey: icon) != nil else { continue }
            MenuBarImage.invalidate(icon)
        }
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
            for file in ProviderKind.allCases.map({ resourceSpec(for: $0).fileName }) + ["zhipu.svg"] {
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

    @MainActor static let trayIcon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            let ring = NSBezierPath()
            ring.appendArc(withCenter: NSPoint(x: 9, y: 9), radius: 6.6, startAngle: 90, endAngle: -144, clockwise: true)
            ring.lineWidth = 2.2
            ring.lineCapStyle = .round
            ring.move(to: NSPoint(x: 1, y: 9))
            ring.line(to: NSPoint(x: 4, y: 9))
            ring.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }()
}

struct ProviderBrandIconView: View {
    let mark: ProviderMark
    var size: CGFloat = 17

    var body: some View {
        let kind = mark.kind
        if let img = mark.image {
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
