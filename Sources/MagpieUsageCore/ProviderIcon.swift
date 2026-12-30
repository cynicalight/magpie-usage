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
            image = try await download(raw, account: account)
        case .automatic:
            guard account.validBaseURL, var parts = URLComponents(string: account.effectiveBaseURL) else {
                throw APIBalanceParseError.apiError("Enter a Base URL first.")
            }
            parts.path = "/"
            icon = .picture(UUID())
            image = try await download(parts.string ?? "", account: account)
        }
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: store.icons, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let file = icon.file, let output = CGImageDestinationCreateWithURL(store.icons.appending(path: file) as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw APIBalanceParseError.apiError("Cannot create the icon file.")
        }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw APIBalanceParseError.apiError("Cannot save the icon.") }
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

    private static func decode(_ data: Data) -> CGImage? {
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 128, kCGImageSourceShouldCacheImmediately: true
           ] as CFDictionary) { return image }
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

    private static func download(_ raw: String, account: APIAccountConfig) async throws -> CGImage {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let site = URL(string: value.contains("://") ? value : "https://" + value),
              let host = site.host, !host.isEmpty, site.user == nil, site.password == nil,
              site.scheme == "https" || (site.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host)) else {
            throw APIBalanceParseError.apiError("Enter an HTTPS image or website URL.")
        }
        let client = APIBalanceClient()
        var candidates: [URL] = []
        do {
            let data = try await client.iconData(at: site, account: account)
            if let image = decode(data) { return image }
            candidates = links(in: String(decoding: data.prefix(524288), as: UTF8.self), site: site)
        } catch APIBalanceParseError.http(let code) where site.path.isEmpty || site.path == "/" {
            if code >= 500 { throw APIBalanceParseError.http(code) }
        }
        if candidates.isEmpty || candidates.first?.path == "/logo.png",
           let status = URL(string: "/api/status", relativeTo: site)?.absoluteURL,
           let data = try? await client.iconData(at: status, account: account),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let details = root["data"] as? [String: Any], let logo = details["logo"] as? String, !logo.isEmpty,
           let url = URL(string: logo, relativeTo: site)?.absoluteURL, url.host == site.host, url.scheme == site.scheme,
           url.port == site.port, url.user == nil, url.password == nil {
            candidates.insert(url, at: 0)
        }
        var seen = Set([site])
        candidates += ["/apple-touch-icon.png", "/favicon.ico", "/favicon.png"].compactMap { URL(string: $0, relativeTo: site)?.absoluteURL }
        for url in candidates where seen.insert(url).inserted {
            try Task.checkCancellation()
            if let data = try? await client.iconData(at: url, account: account), let image = decode(data) { return image }
        }
        throw APIBalanceParseError.apiError("No usable website icon found. Try a direct image URL.")
    }

    static func links(in html: String, site: URL) -> [URL] {
        var urls: [URL] = []
        for match in html.matches(of: /(?i)<link\s+[^>]{1,2048}>/) {
            let tag = match.output
            guard tag.firstMatch(of: /(?i)\brel\s*=\s*["']?(?:shortcut\s+)?(?:apple-touch-)?icon\b/) != nil,
                  let href = tag.firstMatch(of: /(?i)\bhref\s*=\s*["']?([^\s"'<>]+)/)?.1,
                  let url = URL(string: String(href), relativeTo: site)?.absoluteURL,
                  url.user == nil, url.password == nil, url.host == site.host, url.scheme == site.scheme, url.port == site.port else { continue }
            urls.append(url)
            if urls.count == 4 { break }
        }
        return urls
    }
}

private extension ConfigStore {
    var icons: URL { fileURL.deletingLastPathComponent().appending(path: "icons", directoryHint: .isDirectory) }
}
