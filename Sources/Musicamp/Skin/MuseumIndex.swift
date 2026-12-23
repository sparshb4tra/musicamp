import Foundation

/// Every skin the Winamp Skin Museum held when this build was made, from `museum-skins.tsv` in the app's resources
/// (written by `scripts/update-skin-list.swift`). It backs the Skins menu's full list and the order Next / Previous
/// Skin walk. The file stays memory-mapped and a skin's line is decoded only when it's needed.
final class MuseumIndex: Sendable {
    struct Entry {
        let md5: String
        let nsfw: Bool
        let rank: Int
        let filename: String
        var name: String { SkinCatalog.displayName(filename) }
        var skin: MuseumSkin { MuseumSkin(md5: md5, filename: filename, nsfw: nsfw) }
    }

    struct Group {
        let title: String
        /// Its skins' lines, in name order.
        let lines: [Int32]
    }

    static let bundled = Bundle.main.url(forResource: "museum-skins", withExtension: "tsv").flatMap(MuseumIndex.init)

    /// "0–9", "A" to "Z", then "Other" for names that start with anything else.
    let groups: [Group]
    let count: Int
    let nsfwCount: Int
    private let data: Data
    /// Where each line starts, in name order.
    private let starts: [Int32]
    /// The line of each rank in the museum's own order, or -1 where the file has none.
    private let lineOfRank: [Int32]
    private static let other: UInt8 = 0

    init?(url: URL) {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped), data.count < Int32.max else { return nil }
        var starts: [Int32] = [], ranks: [Int] = [], keys: [UInt8] = [], nsfw = 0
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            var i = 0
            while i < bytes.count {
                let end = Self.lineEnd(bytes, from: i)
                if let (rank, name) = Self.fields(bytes, start: i, end: end) {
                    starts.append(Int32(i))
                    ranks.append(rank)
                    keys.append(Self.groupKey(bytes, from: name, to: end))
                    if bytes[i + 33] == UInt8(ascii: "1") { nsfw += 1 }
                }
                i = end + 1
            }
        }
        guard !starts.isEmpty else { return nil }

        // Ranks run from 0 to the number of skins; one outside that is a malformed line and gets no rank.
        var lineOfRank = [Int32](repeating: -1, count: starts.count)
        for (line, rank) in ranks.enumerated() where rank < starts.count { lineOfRank[rank] = Int32(line) }
        var lines = [[Int32]](repeating: [], count: 256)
        for (line, key) in keys.enumerated() { lines[Int(key)].append(Int32(line)) }
        let order = [UInt8(ascii: "0")] + Array(UInt8(ascii: "A")...UInt8(ascii: "Z")) + [Self.other]
        groups = order.filter { !lines[Int($0)].isEmpty }.map { key in
            let title = key == Self.other ? "Other" : key == UInt8(ascii: "0") ? "0–9" : String(UnicodeScalar(key))
            return Group(title: title, lines: lines[Int(key)])
        }
        self.data = data
        self.starts = starts
        self.lineOfRank = lineOfRank
        count = starts.count
        nsfwCount = nsfw
    }

    func entry(line: Int) -> Entry {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            let start = Int(starts[line]), end = Self.lineEnd(bytes, from: start)
            let (rank, name) = Self.fields(bytes, start: start, end: end)!
            let text = { (a: Int, b: Int) in String(decoding: UnsafeBufferPointer(rebasing: bytes[a..<b]), as: UTF8.self) }
            return Entry(md5: text(start, start + 32), nsfw: bytes[start + 33] == UInt8(ascii: "1"), rank: rank, filename: text(name, end))
        }
    }

    func isNSFW(line: Int32) -> Bool {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in raw[Int(starts[Int(line)]) + 33] == UInt8(ascii: "1") }
    }

    /// Ranks run from 0 to one less than this.
    var rankCount: Int { lineOfRank.count }

    func entry(rank: Int) -> Entry? {
        guard lineOfRank.indices.contains(rank), lineOfRank[rank] >= 0 else { return nil }
        return entry(line: Int(lineOfRank[rank]))
    }

    /// A skin's rank in the museum's order, found by its MD5.
    func rank(of md5: String) -> Int? {
        let target = Array(md5.utf8)
        guard target.count == 32 else { return nil }
        let line = data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            starts.firstIndex { memcmp(raw.baseAddress! + Int($0), target, 32) == 0 }
        }
        return line.map { entry(line: $0).rank }
    }

    private static func lineEnd(_ bytes: UnsafeBufferPointer<UInt8>, from i: Int) -> Int {
        guard let newline = memchr(bytes.baseAddress! + i, 10, bytes.count - i) else { return bytes.count }
        return UnsafeRawPointer(newline) - UnsafeRawPointer(bytes.baseAddress!)
    }

    /// A line is the MD5 (32 characters), a tab, the NSFW flag (1 or 0), a tab, the rank, a tab and the file name.
    /// Returns the rank and where the file name starts, or nil for a comment or a malformed line.
    private static func fields(_ bytes: UnsafeBufferPointer<UInt8>, start: Int, end: Int) -> (rank: Int, name: Int)? {
        guard end - start > 36, bytes[start] != UInt8(ascii: "#"), bytes[start + 32] == 9, bytes[start + 34] == 9 else { return nil }
        var i = start + 35, rank = 0
        while i < end, bytes[i] != 9 {
            guard (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[i]), rank < 1 << 31 / 10 else { return nil }
            rank = rank * 10 + Int(bytes[i] - UInt8(ascii: "0"))
            i += 1
        }
        return i > start + 35 && i < end ? (rank, i + 1) : nil
    }

    /// The group a name belongs in: "0" for a digit, the capital letter for a letter, `other` for anything else.
    /// Leading underscores and spaces are skipped, as the menu doesn't show them, and "É" counts as "E".
    private static func groupKey(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int, to end: Int) -> UInt8 {
        var i = start
        while i < end, bytes[i] == UInt8(ascii: "_") || bytes[i] == UInt8(ascii: " ") { i += 1 }
        guard i < end else { return other }
        var c = bytes[i]
        if c >= 0x80 {
            let rest = String(decoding: UnsafeBufferPointer(rebasing: bytes[i..<min(end, i + 16)]), as: UTF8.self)
            guard let first = rest.first.map({ String($0).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) }),
                  let scalar = first.unicodeScalars.first, scalar.isASCII else { return other }
            c = UInt8(scalar.value)
        }
        switch c {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return UInt8(ascii: "0")
        case UInt8(ascii: "A")...UInt8(ascii: "Z"): return c
        case UInt8(ascii: "a")...UInt8(ascii: "z"): return c - 32
        default: return other
        }
    }
}
