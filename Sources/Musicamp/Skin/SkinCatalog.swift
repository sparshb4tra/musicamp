import AppKit
import CryptoKit

/// A skin from the Winamp Skin Museum (skins.webamp.org), which names every skin by the MD5 of its file.
struct MuseumSkin: Identifiable, Codable, Hashable {
    let md5: String
    let filename: String
    let screenshot_url: URL
    let download_url: URL
    /// Flagged not safe for work by the museum's reviewers. Absent in lists cached by older versions.
    var nsfw: Bool?
    var id: String { md5 }
    var name: String { SkinCatalog.displayName(filename) }
}

extension MuseumSkin {
    /// A skin known only by its MD5 and file name, as in the bundled list. The museum serves every skin and
    /// screenshot at an address made from its MD5.
    init(md5: String, filename: String, nsfw: Bool) {
        self.init(md5: md5, filename: filename,
                  screenshot_url: URL(string: "https://r2.webampskins.org/screenshots/\(md5).png")!,
                  download_url: URL(string: "https://r2.webampskins.org/skins/\(md5).wsz")!, nsfw: nsfw)
    }
}

/// The Winamp Skin Museum's public GraphQL API: every classic skin it holds (over 100,000), in its own order.
enum SkinMuseum {
    private static let endpoint = URL(string: "https://api.webamp.org/graphql")!
    private static let fields = "md5 filename screenshot_url download_url nsfw"

    private struct Envelope<T: Decodable>: Decodable { let data: T }
    private struct SearchData: Decodable { let search_classic_skins: [MuseumSkin] }
    struct Page: Decodable { let count: Int?; let nodes: [MuseumSkin] }
    private struct ListData: Decodable { let skins: Page }

    private static func query<T: Decodable>(_ text: String, _ variables: [String: Any], as: T.Type) async throws -> T {
        var request = URLRequest(url: endpoint, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": text, "variables": variables])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Envelope<T>.self, from: data).data
    }

    /// A slice of the museum's own order (its most-loved skins first, NSFW-flagged ones last) and its total.
    static func page(offset: Int, count: Int) async throws -> Page {
        try await query("query($first:Int,$offset:Int){ skins(first:$first, offset:$offset, sort: MUSEUM){ count nodes { \(fields) } } }",
                        ["first": count, "offset": offset], as: ListData.self).skins
    }

    /// Search results, or with an empty query the museum's own order. Browsing returns whole pages, NSFW-flagged skins
    /// included, so offsets stay in step with the museum; search leaves them out on the server unless `nsfw` is set.
    static func fetch(query text: String, offset: Int, count: Int, nsfw: Bool) async throws -> [MuseumSkin] {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return try await page(offset: offset, count: count).nodes }
        // The API's nsfw argument picks one side (true: only NSFW, false: none); leaving it out returns both.
        var variables: [String: Any] = ["q": q, "first": count, "offset": offset]
        if !nsfw { variables["nsfw"] = false }
        return try await query("query($q:String!,$first:Int,$offset:Int,$nsfw:Boolean){ search_classic_skins(query:$q, first:$first, offset:$offset, nsfw:$nsfw){ \(fields) } }",
                               variables, as: SearchData.self).search_classic_skins
    }

    /// Any skin in the museum, each equally likely. NSFW-flagged ones are drawn again unless `nsfw` allows them.
    static func random(total: Int, nsfw: Bool) async throws -> MuseumSkin {
        for _ in 0..<20 {
            if let skin = try await page(offset: Int.random(in: 0..<total), count: 1).nodes.first, nsfw || skin.nsfw != true { return skin }
        }
        throw URLError(.resourceUnavailable)
    }

    @MainActor private static var downloads: [String: Task<URL, Error>] = [:]

    /// Downloads into the museum folder, one subfolder per MD5 so the file keeps its real name, and returns the file.
    /// The folder keeps the 100 most recently used skins (and any in `sparing`), so trying random skins never fills
    /// the disk or the user's own skin list. Two requests for the same skin share one download.
    @MainActor
    static func download(_ skin: MuseumSkin, sparing: [URL]) async throws -> URL {
        if let running = downloads[skin.md5] { return try await running.value }
        let task = Task { @MainActor in try await fetch(skin, sparing: sparing) }
        downloads[skin.md5] = task
        defer { downloads[skin.md5] = nil }
        return try await task.value
    }

    @MainActor
    private static func fetch(_ skin: MuseumSkin, sparing: [URL]) async throws -> URL {
        let folder = AppModel.museumFolder.appendingPathComponent(skin.md5, isDirectory: true)
        let target = folder.appendingPathComponent(skin.filename.replacingOccurrences(of: "/", with: "-"))
        if let existing = try? Data(contentsOf: target), FileHash.md5(existing) == skin.md5 {
            markUsed(target)
            return target
        }
        let (tmp, response) = try await URLSession.shared.download(for: URLRequest(url: skin.download_url, timeoutInterval: 30))
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard (response as? HTTPURLResponse)?.statusCode == 200, let data = try? Data(contentsOf: tmp), FileHash.md5(data) == skin.md5 else {
            throw URLError(.badServerResponse)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: target, options: .atomic)
        markUsed(target)
        prune(keep: 100, sparing: Set(sparing.map { $0.deletingLastPathComponent().standardizedFileURL }))
        return target
    }

    /// Whether a skin file is one of the museum downloads rather than one of the user's own.
    static func isMuseumDownload(_ url: URL) -> Bool {
        url.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL == AppModel.museumFolder.standardizedFileURL
    }

    /// Keeps a museum download from being pruned while it's in use.
    static func markUsed(_ url: URL) {
        guard isMuseumDownload(url) else { return }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.deletingLastPathComponent().path)
    }

    private static func prune(keep: Int, sparing: Set<URL>) {
        let key = URLResourceKey.contentModificationDateKey
        let folders = (try? FileManager.default.contentsOfDirectory(at: AppModel.museumFolder, includingPropertiesForKeys: [key])) ?? []
        let dated = folders.map { ($0, (try? $0.resourceValues(forKeys: [key]).contentModificationDate) ?? .distantPast) }
        for (folder, _) in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(keep) where !sparing.contains(folder.standardizedFileURL) {
            try? FileManager.default.removeItem(at: folder)
        }
    }
}

enum FileHash {
    static func md5(_ data: Data) -> String { Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}

/// What the Skins drop-down offers: the skins in the user's folder and the Skin Museum's top picks, each with a
/// small picture of its main window. The museum list and screenshots are cached on disk, so the menu opens instantly.
final class SkinCatalog {
    static let baseMD5 = "5e4f10275dcb1fb211d4a8b4f1bda236"
    static let topCount = 100
    static let thumbnailSize = NSSize(width: 92, height: 39)

    private(set) var top: [MuseumSkin] = []
    /// How many skins the museum holds; 0 until it has answered once.
    private(set) var total = 0
    private var thumbnails: [String: NSImage] = [:]
    private var fetchingThumbnails: Set<String> = []
    private var localHashes: [String: (Date, String)] = [:]
    private var lastRefresh: Date = .distantPast

    private static var cacheFolder: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(Bundle.main.bundleIdentifier ?? "Musicamp", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("Screenshots"), withIntermediateDirectories: true)
        return dir
    }
    private static var topFile: URL { cacheFolder.appendingPathComponent("museum-top.json") }
    private struct Cached: Codable { let total: Int; let top: [MuseumSkin] }

    init() {
        if let data = try? Data(contentsOf: Self.topFile), let cached = try? JSONDecoder().decode(Cached.self, from: data) {
            top = cached.top
            total = cached.total
        }
    }

    /// Refreshes the top list and the museum's size once a day, retrying at most once a minute while offline.
    func refreshIfStale() {
        let age = (try? Self.topFile.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { -$0.timeIntervalSinceNow } ?? .infinity
        guard top.isEmpty || total == 0 || age > 86_400 else { prefetchThumbnails(); return }
        guard -lastRefresh.timeIntervalSinceNow > 60 else { return }
        lastRefresh = Date()
        Task { @MainActor in _ = await refresh() }
    }

    @MainActor
    func refresh() async -> Bool {
        guard let page = try? await SkinMuseum.page(offset: 0, count: Self.topCount), let count = page.count, count > 0 else { return false }
        top = page.nodes.filter { $0.nsfw != true }
        total = count
        try? JSONEncoder().encode(Cached(total: total, top: top)).write(to: Self.topFile)
        prefetchThumbnails()
        return true
    }

    private func prefetchThumbnails() {
        for skin in top { _ = thumbnail(md5: skin.md5) }
    }

    /// The main-window part of the museum's screenshot, or nil while it downloads (the next menu shows it).
    func thumbnail(md5: String) -> NSImage? {
        if let image = thumbnails[md5] { return image }
        let file = Self.cacheFolder.appendingPathComponent("Screenshots/\(md5).png")
        if let image = Self.mainWindowImage(file) {
            thumbnails[md5] = image
            return image
        }
        guard !fetchingThumbnails.contains(md5), let url = URL(string: "https://r2.webampskins.org/screenshots/\(md5).png") else { return nil }
        fetchingThumbnails.insert(md5)
        Task { @MainActor in
            defer { fetchingThumbnails.remove(md5) }
            guard let (tmp, response) = try? await URLSession.shared.download(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.moveItem(at: tmp, to: file)
        }
        return nil
    }

    private static func mainWindowImage(_ file: URL) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let full = CGImageSourceCreateImageAtIndex(source, 0, nil), full.width >= 275, full.height >= 116,
              let main = full.cropping(to: CGRect(x: 0, y: 0, width: 275, height: 116)) else { return nil }
        return NSImage(cgImage: main, size: thumbnailSize)
    }

    /// The museum knows nearly every classic skin, so a local file's MD5 finds its screenshot too.
    func md5(ofLocal url: URL) -> String? {
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        if let (date, hash) = localHashes[url.path], date == modified { return hash }
        guard let data = try? Data(contentsOf: url) else { return nil }
        let hash = FileHash.md5(data)
        localHashes[url.path] = (modified, hash)
        return hash
    }

    /// "Winamp3_Classified_v5.5.wsz" -> "Winamp3 Classified v5.5". scripts/update-skin-list.swift sorts by the same name.
    static func displayName(_ filename: String) -> String {
        let lower = filename.lowercased()
        let base = [".wsz", ".zip", ".wal"].contains(where: lower.hasSuffix) ? String(filename.dropLast(4)) : filename
        let name = base.replacingOccurrences(of: "_", with: " ").split(separator: " ").joined(separator: " ")
        return name.isEmpty ? filename : name
    }
}
