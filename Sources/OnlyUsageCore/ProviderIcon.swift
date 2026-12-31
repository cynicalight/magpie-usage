import AppKit
import ImageIO
import UniformTypeIdentifiers

package enum ProviderIcon: Codable, Hashable, Sendable {
    case builtin(ProviderKind), zhipu, picture(UUID), letter(UUID)

    private var file: String? {
        switch self {
        case .builtin, .zhipu: return nil
        case .picture(let id), .letter(let id): return id.uuidString + ".png"
        }
    }

    package func load(from store: ConfigStore) -> CGImage? {
        guard let file, let src = CGImageSourceCreateWithURL(store.icons.appending(path: file) as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    package enum Source: Sendable {
        case picture(URL), letter(String), website(String), automatic
    }

    package static func create(_ source: Source, account: APIAccountConfig, store: ConfigStore) async throws -> (ProviderIcon, CGImage) {
        let icon: ProviderIcon
        let image: CGImage
        switch source {
        case .letter(let name):
            icon = .letter(UUID())
            image = try tile(name)
        case .picture(let url):
            guard url.isFileURL, let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 8_388_608 else {
                throw APIBalanceParseError.apiError("Choose a picture up to 8 MiB.")
            }
            guard let decoded = decode(try Data(contentsOf: url)) else { throw APIBalanceParseError.apiError("Cannot read this picture.") }
            icon = .picture(UUID())
            image = decoded
        case .website(let raw):
            icon = .picture(UUID())
            image = try await WebsiteIcon(account: account).fetch(raw)
        case .automatic:
            guard account.validBaseURL, var parts = URLComponents(string: account.effectiveBaseURL) else {
                throw APIBalanceParseError.apiError("Enter a Base URL first.")
            }
            parts.path = "/"
            icon = .picture(UUID())
            image = try await WebsiteIcon(account: account).fetch(parts.string ?? "", automatic: true)
        }
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: store.icons, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let file = icon.file, let output = CGImageDestinationCreateWithURL(store.icons.appending(path: file) as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw APIBalanceParseError.apiError("Cannot create the icon file.")
        }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw APIBalanceParseError.apiError("Cannot save the icon.") }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: store.icons.appending(path: file).path)
        return (icon, image)
    }

    private static func tile(_ name: String) throws -> CGImage {
        let initial = name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1).uppercased()
        guard !initial.isEmpty, let ctx = CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw APIBalanceParseError.apiError("Enter a provider name first.")
        }
        let hue = CGFloat(name.utf8.reduce(0) { ($0 * 31 + Int($1)) % 360 }) / 360
        ctx.setFillColor(NSColor(calibratedHue: hue, saturation: 0.68, brightness: 0.76, alpha: 1).cgColor)
        ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 128, height: 128), cornerWidth: 30, cornerHeight: 30, transform: nil))
        ctx.fillPath()
        let text = NSAttributedString(string: initial, attributes: [.font: NSFont.systemFont(ofSize: 84, weight: .bold), .foregroundColor: NSColor.white])
        let line = CTLineCreateWithAttributedString(text)
        let box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        ctx.textPosition = CGPoint(x: 64 - box.midX, y: 64 - box.midY)
        CTLineDraw(line, ctx)
        guard let image = ctx.makeImage() else { throw APIBalanceParseError.apiError("Cannot draw letter icon.") }
        return image
    }

    static func decode(_ data: Data) -> CGImage? {
        if let source = CGImageSourceCreateWithData(data as CFData, nil) {
            let count = CGImageSourceGetCount(source)
            // ICO files often put the 16px tile first. Prefer the nearest size at or above 128px.
            var index = 0
            if count > 1 {
                var best = Int.max
                for i in 0..<min(count, 64) {
                    guard let props = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any],
                          let width = props[kCGImagePropertyPixelWidth] as? Int else { continue }
                    let rank = width >= 128 ? width - 128 : 1_000_000 - width
                    if rank < best { best = rank; index = i }
                }
            }
            if count > 0, let image = CGImageSourceCreateThumbnailAtIndex(source, index, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 128, kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary) { return image }
        }
        // SVG is handled by AppKit on macOS releases without an ImageIO SVG decoder.
        guard String(decoding: data.prefix(4096), as: UTF8.self).contains("<svg"),
              let source = NSImage(data: data), source.size.width > 0, source.size.height > 0,
              let ctx = CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let scale = 128 / max(source.size.width, source.size.height)
        let w = source.size.width * scale, h = source.size.height * scale
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        source.draw(in: CGRect(x: (128 - w) / 2, y: (128 - h) / 2, width: w, height: h))
        return ctx.makeImage()
    }
}

private extension ConfigStore {
    var icons: URL { fileURL.deletingLastPathComponent().appending(path: "icons", directoryHint: .isDirectory) }
}
