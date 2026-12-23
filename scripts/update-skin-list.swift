// Fetches every skin in the Winamp Skin Museum into Resources/museum-skins.tsv, which the app bundles for the
// Skins menu's "All Skins" list and for Next / Previous Skin. Run it now and then to pick up new skins; the skin
// browser and Random Skin always ask the live museum. Takes a few minutes: the API returns 1,000 skins at a time.
//
// usage: swift scripts/update-skin-list.swift
import Foundation

struct Node: Decodable { let md5: String; let filename: String; let nsfw: Bool? }
struct Response: Decodable {
    struct DataField: Decodable { let skins: Skins? }
    struct Skins: Decodable { let count: Int; let nodes: [Node] }
    let data: DataField?
}

func page(offset: Int) async throws -> Response.Skins {
    var request = URLRequest(url: URL(string: "https://api.webamp.org/graphql")!, timeoutInterval: 60)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONSerialization.data(withJSONObject: [
        "query": "query($offset:Int){ skins(first:1000, offset:$offset, sort: MUSEUM){ count nodes { md5 filename nsfw } } }",
        "variables": ["offset": offset],
    ])
    for attempt in 1...3 {
        if let (data, _) = try? await URLSession.shared.data(for: request),
           let skins = try? JSONDecoder().decode(Response.self, from: data).data?.skins { return skins }
        try await Task.sleep(for: .seconds(2 * attempt))
    }
    throw URLError(.badServerResponse)
}

// Same as SkinCatalog.displayName in the app.
func displayName(_ filename: String) -> String {
    let lower = filename.lowercased()
    let base = [".wsz", ".zip", ".wal"].contains(where: lower.hasSuffix) ? String(filename.dropLast(4)) : filename
    let name = base.replacingOccurrences(of: "_", with: " ").split(separator: " ").joined(separator: " ")
    return name.isEmpty ? filename : name
}

var skins: [(rank: Int, node: Node)] = []
var seen = Set<String>()
var total = 0, offset = 0
while true {
    let result = try await page(offset: offset)
    total = result.count
    for node in result.nodes where seen.insert(node.md5).inserted { skins.append((skins.count, node)) }
    offset += result.nodes.count
    FileHandle.standardError.write("\r\(offset) / \(total)".data(using: .utf8)!)
    if result.nodes.count < 1000 { break } // The last page.
}
FileHandle.standardError.write("\n".data(using: .utf8)!)
// The museum's count can lag a little behind what it pages through, but never ahead: fewer means a page went missing.
guard skins.count >= total else {
    FileHandle.standardError.write("Got \(skins.count) of the museum's \(total) skins; leaving the list as it was.\n".data(using: .utf8)!)
    exit(1)
}

let clean = { (s: String) in s.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ") }
// "Ébène" files under E and "Skin 9" before "Skin 10", the same on every Mac.
let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive, .numeric]
let names = Dictionary(uniqueKeysWithValues: skins.map { ($0.node.md5, displayName($0.node.filename)) })
let sorted = skins.sorted {
    let order = names[$0.node.md5]!.compare(names[$1.node.md5]!, options: options)
    return order == .orderedSame ? $0.rank < $1.rank : order == .orderedAscending
}
var out = "# Every skin in the Winamp Skin Museum (skins.webamp.org), \(skins.count) of them, fetched "
out += ISO8601DateFormatter.string(from: Date(), timeZone: .gmt, formatOptions: [.withFullDate]) + ".\n"
out += "# Sorted by name. Columns: MD5, NSFW flag (1 or 0), rank in the museum's own order, file name.\n"
for (rank, node) in sorted {
    out += "\(node.md5)\t\(node.nsfw == true ? 1 : 0)\t\(rank)\t\(clean(node.filename))\n"
}
let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Resources/museum-skins.tsv")
try out.write(to: file, atomically: true, encoding: .utf8)
print("Wrote \(skins.count) skins to \(file.path)")
