import UIKit
import ImageIO
import UniformTypeIdentifiers

/// Loading, saving and drawing pictures.
enum Pictures {
    struct Unreadable: Error {}
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Loads a picture the right way up, its longer side at most `side`. Handles JPEG, PNG and iPhone HEIC photos alike.
    static func decode(_ url: URL, _ side: Int) throws -> CGImage {
        let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: side]
        guard let s = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary), let c = CGImageSourceCreateThumbnailAtIndex(s, 0, o as CFDictionary) else { throw Unreadable() }
        return c
    }

    private static func context(_ i: Img, _ alpha: CGImageAlphaInfo) -> CGContext {
        CGContext(data: i.px, width: i.w, height: i.h, bitsPerComponent: 8, bytesPerRow: i.w * 4, space: sRGB, bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    }

    /// The picture's pixels, on white if it is see-through, shrunk to `side` if larger.
    static func img(_ c: CGImage, side: Int = .max) -> Img {
        let k = min(1, Double(side) / Double(max(c.width, c.height)))
        let i = Img(max(1, Int(Double(c.width) * k)), max(1, Int(Double(c.height) * k)))
        let ctx = context(i, .premultipliedFirst), all = CGRect(x: 0, y: 0, width: i.w, height: i.h)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(all)
        ctx.interpolationQuality = .high; ctx.draw(c, in: all)
        return i
    }

    /// A picture made from pixels, with `ink` drawn over them.
    static func cg(_ i: Img, ink: [Stroke] = []) -> CGImage {
        let i = ink.isEmpty ? i : i.copy()
        let ctx = context(i, .noneSkipFirst)
        ctx.translateBy(x: 0, y: CGFloat(i.h)); ctx.scaleBy(x: 1, y: -1)
        draw(ink, in: ctx, CGSize(width: i.w, height: i.h))
        return ctx.makeImage()!
    }

    /// Strokes as smooth lines. Expects y to run downwards.
    static func draw(_ l: [Stroke], in ctx: CGContext, _ size: CGSize) {
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        for s in l where !s.pts.isEmpty {
            ctx.setStrokeColor(CGColor(srgbRed: CGFloat(s.color.r) / 255, green: CGFloat(s.color.g) / 255, blue: CGFloat(s.color.b) / 255, alpha: 1))
            // Highlighter: print stays dark under it.
            ctx.setBlendMode(s.color >> 24 < 255 ? .multiply : .normal)
            if s.box, let a = s.pts.first, let b = s.pts.last {
                // Out to whole pixels, so that no edge of what lies under a box shines through.
                ctx.setFillColor(CGColor(srgbRed: CGFloat(s.color.r) / 255, green: CGFloat(s.color.g) / 255, blue: CGFloat(s.color.b) / 255, alpha: 1))
                let x = CGFloat(min(a.x, b.x)) * size.width, y = CGFloat(min(a.y, b.y)) * size.height
                ctx.fill(CGRect(x: x, y: y, width: CGFloat(abs(a.x - b.x)) * size.width, height: CGFloat(abs(a.y - b.y)) * size.height).integral); continue
            }
            ctx.setLineWidth(CGFloat(s.width) * min(size.width, size.height))
            ctx.addPath(line(s.pts, size)); ctx.strokePath()
        }
        ctx.setBlendMode(.normal)
    }

    static func line(_ pts: [Pt], _ size: CGSize) -> CGPath {
        let p = CGMutablePath(), at = pts.map { CGPoint(x: CGFloat($0.x) * size.width, y: CGFloat($0.y) * size.height) }
        guard let first = at.first, let last = at.last else { return p }
        p.move(to: first)
        for (a, b) in zip(at, at.dropFirst()) { p.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a) }
        p.addLine(to: CGPoint(x: last.x + 0.1, y: last.y))
        return p
    }

    static func jpeg(_ c: CGImage, _ quality: Double) throws -> Data {
        let d = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(d, UTType.jpeg.identifier as CFString, 1, nil) else { throw Unreadable() }
        CGImageDestinationAddImage(to, c, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(to) else { throw Unreadable() }
        return d as Data
    }

    /// Draws on a white sheet, with y running downwards and one unit per pixel.
    static func sheet(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) throws -> CGImage {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true; f.preferredRange = .standard
        let size = CGSize(width: w, height: h)
        guard let c = UIGraphicsImageRenderer(size: size, format: f).image(actions: { c in
            UIColor.white.setFill(); c.fill(CGRect(origin: .zero, size: size)); draw(c.cgContext)
        }).cgImage else { throw Unreadable() }
        return c
    }

    /// A scanner photo as plain upright pixels.
    static func upright(_ u: UIImage) throws -> CGImage {
        if u.imageOrientation == .up, let c = u.cgImage { return c }
        let w = Int(u.size.width * u.scale), h = Int(u.size.height * u.scale)
        return try sheet(max(1, w), max(1, h)) { _ in u.draw(in: CGRect(x: 0, y: 0, width: w, height: h)) }
    }
}
