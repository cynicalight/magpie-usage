import AppKit
import OnlyUsageCore

/// Metrics and glyph treatment adapted from yetone/magpie, internal/gui/trayimage_darwin.go (MIT).
enum MenuBarImage {
    private static let logo: CGFloat = 16
    private static let logoGap: CGFloat = 3
    private static let cellGap: CGFloat = 8
    private static let columnGap: CGFloat = 4
    private static let rowGap: CGFloat = 3.5

    private struct Glyph {
        let image: CGImage
        let tile: Bool
    }

    private struct Row {
        let text: String
        let font: NSFont
        let origin: CGPoint
    }

    @MainActor private static var glyphs: [ProviderIcon: Glyph] = [:]

    @MainActor static func invalidate(_ icon: ProviderIcon) {
        glyphs[icon] = nil
    }

    @MainActor static func render(_ cells: [MenuBarCell], showIcon: Bool) -> NSImage? {
        guard !cells.isEmpty else { return BrandIconLoader.trayIcon }
        let height = NSStatusBar.system.thickness
        var logos: [(CGImage, CGRect)] = []
        var rows: [Row] = []
        var separators: [CGRect] = []
        var x: CGFloat = 0
        if showIcon, let icon = BrandIconLoader.trayIcon.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            logos.append((icon, CGRect(x: 0, y: (height - 18) / 2, width: 18, height: 18)))
            x = 20
        }
        for (index, cell) in cells.enumerated() {
            if cell.plain {
                if index > 0 {
                    separators.append(CGRect(x: x + 5, y: ((height - 13) / 2).rounded(), width: 1, height: 13))
                    x += 11
                } else {
                    x += logoGap
                }
            } else if let glyph = cell.mark.resolve(glyph(for:)) {
                if index > 0 { x += cellGap }
                let image = glyph.image
                let scale = logo * (glyph.tile ? 0.9 : 1) / CGFloat(max(image.width, image.height))
                let width = CGFloat(image.width) * scale
                let h = CGFloat(image.height) * scale
                logos.append((image, CGRect(x: x + (logo - width) / 2, y: ((height - logo) / 2).rounded() + (logo - h) / 2, width: width, height: h)))
                x += logo
                if !cell.rows.isEmpty { x += logoGap }
            }
            guard !cell.rows.isEmpty else { continue }
            let stacked = cell.rows.count > 1
            let font = NSFont.monospacedDigitSystemFont(ofSize: stacked ? 10 : NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
            let cap = font.capHeight
            let top = (height - (stacked ? 2 * cap + rowGap : cap)) / 2
            let widths = cell.rows.map { ($0 as NSString).size(withAttributes: [.font: font]).width }
            for start in stride(from: 0, to: cell.rows.count, by: 2) {
                if start > 0 { x += columnGap }
                let end = min(start + 2, cell.rows.count)
                x += ceil(widths[start..<end].max() ?? 0)
                for index in start..<end {
                    let baseline = top + cap + CGFloat(index - start) * (cap + rowGap)
                    rows.append(Row(text: cell.rows[index], font: font, origin: CGPoint(x: x - widths[index], y: baseline - font.ascender)))
                }
            }
        }
        let image = NSImage(size: NSSize(width: ceil(x + 1), height: height), flipped: true) { [logos, rows, separators] _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.interpolationQuality = .high
            context.setFillColor(NSColor.black.withAlphaComponent(0.35).cgColor)
            for rect in separators { context.fill(rect) }
            for (glyph, rect) in logos {
                context.saveGState()
                context.translateBy(x: rect.minX, y: rect.maxY)
                context.scaleBy(x: 1, y: -1)
                context.draw(glyph, in: CGRect(origin: .zero, size: rect.size))
                context.restoreGState()
            }
            for row in rows {
                (row.text as NSString).draw(at: row.origin, withAttributes: [.font: row.font, .foregroundColor: NSColor.black])
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    // Rasterize the PDF once at 8×. Knock white lettering out of colored tiles
    // before AppKit tints the template; alpha alone would turn Codex into a blob.
    @MainActor private static func glyph(for icon: ProviderIcon) -> Glyph? {
        if let cached = glyphs[icon] { return cached }
        let n = 128
        guard let source = BrandIconLoader.custom(icon),
              let bitmap = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = bitmap.data else { return nil }
        let scale = CGFloat(n) / max(source.size.width, source.size.height)
        let w = source.size.width * scale, h = source.size.height * scale
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: false)
        source.draw(in: CGRect(x: (CGFloat(n) - w) / 2, y: (CGFloat(n) - h) / 2, width: w, height: h), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        var solid = 0, light = 0
        for i in stride(from: 0, to: n * n * 4, by: 4) where bytes[i + 3] >= 128 {
            solid += 1
            if Int(min(bytes[i], bytes[i + 1], bytes[i + 2])) * 255 > 200 * Int(bytes[i + 3]) { light += 1 }
        }
        let cutWhite = Double(light) < Double(solid) * 0.85
        var left = n, right = -1, top = n, bottom = -1
        for i in stride(from: 0, to: n * n * 4, by: 4) where bytes[i + 3] > 0 {
            if cutWhite {
                let alpha = Double(bytes[i + 3])
                let whiteness = Double(min(bytes[i], bytes[i + 1], bytes[i + 2])) * 255 / alpha
                bytes[i + 3] = UInt8((alpha * min(1, max(0, (200 - whiteness) / 50))).rounded())
            }
            bytes[i] = 0; bytes[i + 1] = 0; bytes[i + 2] = 0
            if bytes[i + 3] > 64 {
                let x = i / 4 % n, y = i / 4 / n
                left = min(x, left); right = max(x, right)
                top = min(y, top); bottom = max(y, bottom)
            }
        }
        guard right >= left else { return nil }
        let box = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        guard let image = bitmap.makeImage()?.cropping(to: box) else { return nil }
        let glyph = Glyph(image: image, tile: CGFloat(solid) > box.width * box.height * 0.8)
        glyphs[icon] = glyph
        return glyph
    }
}
