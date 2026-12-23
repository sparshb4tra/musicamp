import AppKit
import ImageIO

/// A loaded classic Winamp skin. Bitmaps the skin leaves out come from the fallback (base) skin, like in Winamp.
final class Skin {
    struct PlaylistColors {
        var normal = CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
        var current = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        var normalBackground = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        var selectedBackground = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
        var fontName = "Arial"
    }

    enum LoadError: LocalizedError {
        case notASkin(String), modernSkin
        var errorDescription: String? {
            switch self {
            case .notASkin(let why): return "That file isn't a classic Winamp skin (\(why))."
            case .modernSkin: return "That's a Winamp 3/5 \"modern\" skin (.wal). Only classic .wsz skins work."
            }
        }
    }

    let name: String
    let url: URL?
    private let sheets: [Sheet: CGImage]
    /// Bitmaps the skin ships itself, as opposed to ones borrowed from the base skin.
    private let ownSheets: Set<Sheet>
    let visColors: [CGColor]
    let playlist: PlaylistColors
    /// Window shapes from region.txt, keyed by lowercase section ("normal", "equalizer", "windowshade", "equalizerws").
    let regions: [String: CGPath]
    private var crops: [Sprite: CGImage] = [:]

    private init(name: String, url: URL?, sheets: [Sheet: CGImage], ownSheets: Set<Sheet>, visColors: [CGColor], playlist: PlaylistColors, regions: [String: CGPath]) {
        self.name = name
        self.url = url
        self.sheets = sheets
        self.ownSheets = ownSheets
        self.visColors = visColors
        self.playlist = playlist
        self.regions = regions
    }

    func image(_ sheet: Sheet) -> CGImage? { sheets[sheet] }
    func ships(_ sheet: Sheet) -> Bool { ownSheets.contains(sheet) }

    /// The sprite's pixels, clipped to the bitmap (nil when the bitmap is too small to hold any of it).
    func crop(_ sprite: Sprite) -> CGImage? {
        if let hit = crops[sprite] { return hit }
        guard let img = sheets[sprite.sheet] else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: img.width, height: img.height)
        let r = sprite.rect.intersection(bounds)
        guard !r.isNull, r.width >= 1, r.height >= 1, r.size == sprite.rect.size, let c = img.cropping(to: r) else { return nil }
        crops[sprite] = c
        return c
    }

    /// Whether the sheet is big enough to contain the sprite (some skins ship short volume/balance bitmaps with no thumbs).
    func has(_ sprite: Sprite) -> Bool {
        guard let img = sheets[sprite.sheet] else { return false }
        return CGFloat(img.width) >= sprite.rect.maxX && CGFloat(img.height) >= sprite.rect.maxY
    }

    /// The digit bitmap: nums_ex when the skin has one, otherwise numbers.
    var digitSheet: Sheet { sheets[.numsEx] != nil ? .numsEx : .numbers }

    private var pixelData: [Sheet: CFData] = [:]

    func pixel(_ sheet: Sheet, _ x: Int, _ y: Int) -> CGColor? {
        guard let img = sheets[sheet], x >= 0, y >= 0, x < img.width, y < img.height else { return nil }
        if pixelData[sheet] == nil { pixelData[sheet] = img.dataProvider?.data }
        guard let data = pixelData[sheet], let p = CFDataGetBytePtr(data) else { return nil }
        let o = y * img.bytesPerRow + x * 4
        return CGColor(srgbRed: CGFloat(p[o]) / 255, green: CGFloat(p[o + 1]) / 255, blue: CGFloat(p[o + 2]) / 255, alpha: 1)
    }

    // MARK: - Loading

    static func load(url: URL, fallback: Skin?) throws -> Skin {
        var files: [String: Data] = [:]
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
            while let f = e?.nextObject() as? URL {
                if let d = try? Data(contentsOf: f) { files[f.lastPathComponent.lowercased()] = files[f.lastPathComponent.lowercased()] ?? d }
            }
        } else {
            let data = try Data(contentsOf: url)
            let zip: ZipArchive
            do { zip = try ZipArchive(data: data) } catch { throw LoadError.notASkin("not a zip archive") }
            // Prefer files nearest the root when a skin ships duplicates in subfolders.
            for entry in zip.entries.sorted(by: { $0.path.split(separator: "/").count < $1.path.split(separator: "/").count }) {
                guard !entry.path.hasSuffix("/") else { continue }
                let base = (entry.path as NSString).lastPathComponent.lowercased()
                guard files[base] == nil, base.hasSuffix(".bmp") || base.hasSuffix(".txt") || base == "skin.xml" else { continue }
                files[base] = try? zip.data(for: entry)
            }
        }
        if files["skin.xml"] != nil, files["main.bmp"] == nil { throw LoadError.modernSkin }

        var sheets: [Sheet: CGImage] = [:]
        for sheet in Sheet.allCases {
            if let d = files["\(sheet.rawValue).bmp"], let img = decodeBitmap(d) { sheets[sheet] = img }
        }
        guard !sheets.isEmpty else { throw LoadError.notASkin("no bitmaps") }
        let own = Set(sheets.keys)

        // Winamp's own fallbacks: balance borrows volume, digits use numbers when nums_ex is absent.
        if sheets[.balance] == nil, let v = sheets[.volume] { sheets[.balance] = v }
        if let fb = fallback {
            for sheet in Sheet.allCases where sheets[sheet] == nil {
                if sheet == .numsEx, sheets[.numbers] != nil { continue }
                if sheet == .numbers, sheets[.numsEx] != nil { continue }
                sheets[sheet] = fb.sheets[sheet]
            }
        }

        let vis = files["viscolor.txt"].map { parseVisColors(String(decoding: $0, as: UTF8.self)) } ?? (fallback?.visColors ?? defaultVisColors)
        let pl = files["pledit.txt"].map { parsePlaylistColors(String(decoding: $0, as: UTF8.self)) } ?? (fallback?.playlist ?? PlaylistColors())
        let regions = files["region.txt"].map { parseRegions(String(decoding: $0, as: UTF8.self)) } ?? [:]
        let name = url.deletingPathExtension().lastPathComponent
        return Skin(name: name, url: url, sheets: sheets, ownSheets: own, visColors: vis, playlist: pl, regions: regions)
    }

    /// Decodes a BMP into 8-bit sRGB RGBA so cropping, pixel sampling and drawing all agree.
    static func decodeBitmap(_ data: Data) -> CGImage? {
        let decoded: CGImage? = {
            if let src = CGImageSourceCreateWithData(data as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) { return img }
            return BMPDecoder.decode(data)
        }()
        guard let img = decoded, img.width > 0, img.height > 0,
              let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .none
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx.makeImage()
    }

    // MARK: - Text files

    static let defaultVisColors: [CGColor] = [
        (0, 0, 0), (24, 33, 41), (239, 49, 16), (206, 41, 16), (214, 90, 0), (214, 102, 0), (214, 115, 0), (198, 123, 8),
        (222, 165, 24), (214, 181, 33), (189, 222, 41), (148, 222, 33), (41, 206, 16), (50, 190, 16), (57, 181, 16), (49, 156, 8),
        (41, 148, 0), (24, 132, 8), (255, 255, 255), (214, 214, 222), (181, 189, 189), (160, 170, 175), (148, 156, 165), (150, 150, 150),
    ].map { CGColor(srgbRed: CGFloat($0.0) / 255, green: CGFloat($0.1) / 255, blue: CGFloat($0.2) / 255, alpha: 1) }

    static func parseVisColors(_ text: String) -> [CGColor] {
        var colors: [CGColor] = []
        let rx = try! NSRegularExpression(pattern: #"^\s*(\d+)\s*,?\s*(\d+)\s*,?\s*(\d+)"#)
        for line in text.components(separatedBy: .newlines) {
            let ns = line as NSString
            guard let m = rx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
            let v = (1...3).map { CGFloat(min(255, Int(ns.substring(with: m.range(at: $0))) ?? 0)) / 255 }
            colors.append(CGColor(srgbRed: v[0], green: v[1], blue: v[2], alpha: 1))
            if colors.count == 24 { break }
        }
        if colors.count < 24 { colors += defaultVisColors[colors.count...] }
        return colors
    }

    static func parseIni(_ text: String) -> [String: [String: String]] {
        var out: [String: [String: String]] = [:]
        var section = ""
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                section = line.trimmingCharacters(in: CharacterSet(charactersIn: "[] ")).lowercased()
                continue
            }
            guard let eq = line.firstIndex(of: "="), !line.hasPrefix(";") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            out[section, default: [:]][key] = value
        }
        return out
    }

    static func parsePlaylistColors(_ text: String) -> PlaylistColors {
        var p = PlaylistColors()
        let t = parseIni(text)["text"] ?? [:]
        func color(_ key: String) -> CGColor? {
            guard let v = t[key], let r = v.range(of: #"[0-9a-fA-F]{6}"#, options: .regularExpression),
                  let n = UInt32(v[r], radix: 16) else { return nil }
            return CGColor(srgbRed: CGFloat(n >> 16 & 255) / 255, green: CGFloat(n >> 8 & 255) / 255, blue: CGFloat(n & 255) / 255, alpha: 1)
        }
        p.normal = color("normal") ?? p.normal
        p.current = color("current") ?? p.current
        p.normalBackground = color("normalbg") ?? p.normalBackground
        p.selectedBackground = color("selectedbg") ?? p.selectedBackground
        if let f = t["font"], !f.isEmpty { p.fontName = f }
        return p
    }

    static func parseRegions(_ text: String) -> [String: CGPath] {
        var out: [String: CGPath] = [:]
        for (section, keys) in parseIni(text) {
            guard let counts = keys["numpoints"], let list = keys["pointlist"] else { continue }
            let n = counts.split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Int($0) }
            let v = list.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\t" }).compactMap { Double($0) }
            guard !n.isEmpty, v.count >= n.reduce(0, +) * 2 else { continue }
            let path = CGMutablePath()
            var i = 0
            for count in n {
                defer { i += count }
                guard count >= 3 else { continue }
                var pts = (0..<count).map { CGPoint(x: v[(i + $0) * 2], y: v[(i + $0) * 2 + 1]) }
                // Polygons are unioned (overlapping rectangles make rounded corners), so give them all the same
                // winding and fill with the non-zero rule.
                let area = zip(pts, pts.dropFirst() + [pts[0]]).reduce(0) { $0 + ($1.0.x * $1.1.y - $1.1.x * $1.0.y) }
                if area < 0 { pts.reverse() }
                path.addLines(between: pts)
                path.closeSubpath()
            }
            if !path.isEmpty { out[section] = path }
        }
        return out
    }
}

/// Fallback for the odd uncompressed BMP that ImageIO refuses (1/4/8/24/32 bpp, bottom-up or top-down).
enum BMPDecoder {
    static func decode(_ data: Data) -> CGImage? {
        let b = [UInt8](data)
        guard b.count > 54, b[0] == 0x42, b[1] == 0x4D else { return nil }
        func u16(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
        func i32(_ o: Int) -> Int { Int(Int32(bitPattern: UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24)) }
        let pixelOffset = i32(10), headerSize = i32(14), width = i32(18), rawHeight = i32(22)
        let bpp = u16(28), compression = i32(30)
        guard width > 0, rawHeight != 0, compression == 0 || compression == 3, [1, 4, 8, 24, 32].contains(bpp) else { return nil }
        let height = abs(rawHeight), topDown = rawHeight < 0
        var palette: [(UInt8, UInt8, UInt8)] = []
        if bpp <= 8 {
            let colors = i32(46) == 0 ? 1 << bpp : i32(46)
            let p = 14 + headerSize
            for i in 0..<colors where p + i * 4 + 2 < b.count { palette.append((b[p + i * 4 + 2], b[p + i * 4 + 1], b[p + i * 4])) }
        }
        let stride = ((width * bpp + 31) / 32) * 4
        var out = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            let row = pixelOffset + (topDown ? y : height - 1 - y) * stride
            for x in 0..<width {
                var rgb: (UInt8, UInt8, UInt8) = (0, 0, 0)
                switch bpp {
                case 24, 32:
                    let o = row + x * (bpp / 8)
                    if o + 2 < b.count { rgb = (b[o + 2], b[o + 1], b[o]) }
                default:
                    let bit = x * bpp, o = row + bit / 8
                    guard o < b.count else { continue }
                    let shift = 8 - bpp - bit % 8
                    let idx = Int(b[o] >> UInt8(shift)) & ((1 << bpp) - 1)
                    if idx < palette.count { rgb = palette[idx] }
                }
                let d = (y * width + x) * 4
                out[d] = rgb.0; out[d + 1] = rgb.1; out[d + 2] = rgb.2
            }
        }
        guard let provider = CGDataProvider(data: Data(out) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
