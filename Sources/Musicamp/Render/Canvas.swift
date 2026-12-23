import AppKit

/// An offscreen framebuffer in Winamp coordinates (origin top-left, 1 unit = 1 skin pixel),
/// backed at `scale` device pixels per unit. Sprites are scaled with nearest-neighbour so they stay crisp.
final class Canvas {
    let size: CGSize
    let scale: CGFloat
    let ctx: CGContext
    private(set) var skin: Skin

    init?(size: CGSize, scale: CGFloat, skin: Skin) {
        let w = Int((size.width * scale).rounded()), h = Int((size.height * scale).rounded())
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        self.size = size
        self.scale = scale
        self.ctx = ctx
        self.skin = skin
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.interpolationQuality = .none
        ctx.setShouldAntialias(false)
    }

    func begin(skin: Skin, clip: CGPath?) {
        self.skin = skin
        ctx.resetClip()
        ctx.clear(CGRect(origin: .zero, size: size))
        if let clip {
            ctx.addPath(clip)
            ctx.clip(using: .winding)
        }
    }

    func makeImage() -> CGImage? { ctx.makeImage() }

    // MARK: Sprites

    func draw(_ sprite: Sprite, at x: CGFloat, _ y: CGFloat) {
        draw(sprite, in: CGRect(x: x, y: y, width: sprite.rect.width, height: sprite.rect.height))
    }

    func draw(_ sprite: Sprite, in dst: CGRect) {
        guard let img = skin.crop(sprite) else { return }
        blit(img, in: dst)
    }

    /// Draws part of a sheet that may be smaller than the requested rect (e.g. a short main.bmp).
    func drawClipped(_ sheet: Sheet, source: CGRect, at origin: CGPoint) {
        guard let img = skin.image(sheet) else { return }
        let r = source.intersection(CGRect(x: 0, y: 0, width: img.width, height: img.height))
        guard !r.isNull, r.width >= 1, r.height >= 1, let c = img.cropping(to: r) else { return }
        blit(c, in: CGRect(x: origin.x + r.minX - source.minX, y: origin.y + r.minY - source.minY, width: r.width, height: r.height))
    }

    /// Repeats a sprite across `dst`, clipping the last tile.
    func tile(_ sprite: Sprite, in dst: CGRect) {
        guard dst.width > 0, dst.height > 0, skin.crop(sprite) != nil else { return }
        ctx.saveGState()
        ctx.clip(to: dst)
        var y = dst.minY
        while y < dst.maxY {
            var x = dst.minX
            while x < dst.maxX {
                draw(sprite, at: x, y)
                x += sprite.rect.width
            }
            y += sprite.rect.height
        }
        ctx.restoreGState()
    }

    /// Draws a whole image right side up into a rect (the context is flipped, so CGContext.draw alone would invert it).
    func blit(_ img: CGImage, in dst: CGRect) {
        ctx.saveGState()
        ctx.translateBy(x: dst.minX, y: dst.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: dst.width, height: dst.height))
        ctx.restoreGState()
    }

    func fill(_ rect: CGRect, _ color: CGColor) {
        ctx.setFillColor(color)
        ctx.fill(rect)
    }

    // MARK: Text

    /// Winamp's 5x6 bitmap font from text.bmp. `offset` scrolls by pixels; `loop` repeats the string instead of padding with spaces.
    func bitmapText(_ text: String, at origin: CGPoint, width: CGFloat, offset: CGFloat = 0, loop: Bool = false) {
        let chars = Array(text)
        ctx.saveGState()
        ctx.clip(to: CGRect(x: origin.x, y: origin.y, width: width, height: 6))
        let first = Int(floor(offset / 5))
        let shift = offset - CGFloat(first) * 5
        let visible = Int(ceil(width / 5)) + 1
        for i in 0..<visible {
            let index = first + i
            let c: Character = chars.isEmpty ? " " : (index < chars.count ? chars[index] : (loop ? chars[index % chars.count] : " "))
            let g = Glyphs.origin(for: c)
            draw(Sprite(.text, Int(g.x), Int(g.y), 5, 6), at: origin.x + CGFloat(i) * 5 - shift, origin.y)
        }
        ctx.restoreGState()
    }

    /// Anti-aliased system text (playlist rows, titles the bitmap font can't spell), drawn at device resolution.
    func systemText(_ text: String, in rect: CGRect, font: NSFont, color: CGColor, alignment: NSTextAlignment = .left) {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = .byClipping
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(cgColor: color) ?? .green, .paragraphStyle: style]
        let s = NSAttributedString(string: text, attributes: attrs)
        let lineHeight = font.ascender - font.descender
        let r = CGRect(x: rect.minX, y: rect.midY - lineHeight / 2, width: rect.width, height: lineHeight)
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.setShouldAntialias(true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        s.draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }

    static func textWidth(_ text: String, font: NSFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }
}
