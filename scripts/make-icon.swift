// Draws Musicamp's app icon (a little spectrum analyser on a dark tile) into an .iconset folder.
// usage: swift scripts/make-icon.swift <out.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let u = s / 1024
    let tile = CGRect(x: 100 * u, y: 100 * u, width: 824 * u, height: 824 * u)
    let shape = CGPath(roundedRect: tile, cornerWidth: 185 * u, cornerHeight: 185 * u, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * u), blur: 24 * u, color: CGColor(gray: 0, alpha: 0.35))
    ctx.addPath(shape)
    ctx.setFillColor(CGColor(srgbRed: 0.09, green: 0.10, blue: 0.16, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let bg = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [
        CGColor(srgbRed: 0.20, green: 0.22, blue: 0.34, alpha: 1), CGColor(srgbRed: 0.06, green: 0.07, blue: 0.11, alpha: 1),
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])

    // LCD panel
    let panel = tile.insetBy(dx: 118 * u, dy: 170 * u)
    ctx.addPath(CGPath(roundedRect: panel, cornerWidth: 36 * u, cornerHeight: 36 * u, transform: nil))
    ctx.setFillColor(CGColor(srgbRed: 0.01, green: 0.02, blue: 0.03, alpha: 1))
    ctx.fillPath()

    // 11 bars, each made of segments coloured from green (bottom) to red (top)
    let heights: [CGFloat] = [0.55, 0.82, 0.95, 0.74, 0.62, 0.78, 0.52, 0.64, 0.44, 0.33, 0.24]
    let inner = panel.insetBy(dx: 44 * u, dy: 44 * u)
    let gap = 12 * u
    let barW = (inner.width - gap * CGFloat(heights.count - 1)) / CGFloat(heights.count)
    let segments = 12
    let segH = inner.height / CGFloat(segments)
    for (i, h) in heights.enumerated() {
        let lit = Int((h * CGFloat(segments)).rounded())
        for j in 0..<lit {
            let t = CGFloat(j) / CGFloat(segments - 1)
            let color = t < 0.55 ? CGColor(srgbRed: 0.20 + t * 1.2, green: 0.85, blue: 0.15, alpha: 1)
                : CGColor(srgbRed: 0.95, green: 0.95 - (t - 0.55) * 1.7, blue: 0.10, alpha: 1)
            ctx.setFillColor(color)
            ctx.fill(CGRect(x: inner.minX + CGFloat(i) * (barW + gap), y: inner.minY + CGFloat(j) * segH + 3 * u, width: barW, height: segH - 6 * u))
        }
        // peak dot
        let peak = min(segments - 1, lit + 1)
        ctx.setFillColor(CGColor(gray: 0.85, alpha: 1))
        ctx.fill(CGRect(x: inner.minX + CGFloat(i) * (barW + gap), y: inner.minY + CGFloat(peak) * segH + 3 * u, width: barW, height: segH * 0.35))
    }

    // gloss
    let gloss = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [
        CGColor(gray: 1, alpha: 0.16), CGColor(gray: 1, alpha: 0),
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gloss, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.midY), options: [])
    ctx.restoreGState()

    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try render(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try render(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
