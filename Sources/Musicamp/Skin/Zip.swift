import Compression
import Foundation

/// Just enough ZIP to read Winamp skins (.wsz): stored and deflated entries, no ZIP64.
struct ZipArchive {
    struct Entry {
        let path: String
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    enum Failure: Error { case notZip, corrupt(String), unsupported(UInt16) }

    private let bytes: [UInt8]
    let entries: [Entry]

    init(data: Data) throws {
        bytes = [UInt8](data)
        guard bytes.count >= 22 else { throw Failure.notZip }

        var eocd = -1
        var i = bytes.count - 22
        let floor = max(0, bytes.count - 22 - 65_535)
        while i >= floor {
            if bytes[i] == 0x50, bytes[i + 1] == 0x4B, bytes[i + 2] == 0x05, bytes[i + 3] == 0x06 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw Failure.notZip }

        let count = Int(Self.u16(bytes, eocd + 10))
        var p = Int(Self.u32(bytes, eocd + 16))
        var found: [Entry] = []
        found.reserveCapacity(count)
        for _ in 0..<count {
            guard p + 46 <= bytes.count, Self.u32(bytes, p) == 0x0201_4B50 else { throw Failure.corrupt("central directory") }
            let flags = Self.u16(bytes, p + 8)
            let nameLength = Int(Self.u16(bytes, p + 28))
            let extraLength = Int(Self.u16(bytes, p + 30))
            let commentLength = Int(Self.u16(bytes, p + 32))
            guard p + 46 + nameLength <= bytes.count else { throw Failure.corrupt("name") }
            let nameBytes = Array(bytes[(p + 46)..<(p + 46 + nameLength)])
            let utf8 = flags & 0x0800 != 0
            let path = (utf8 ? String(bytes: nameBytes, encoding: .utf8) : nil)
                ?? String(bytes: nameBytes, encoding: .windowsCP1252)
                ?? String(decoding: nameBytes, as: UTF8.self)
            found.append(Entry(
                path: path.replacingOccurrences(of: "\\", with: "/"),
                method: Self.u16(bytes, p + 10),
                compressedSize: Int(Self.u32(bytes, p + 20)),
                uncompressedSize: Int(Self.u32(bytes, p + 24)),
                localHeaderOffset: Int(Self.u32(bytes, p + 42))
            ))
            p += 46 + nameLength + extraLength + commentLength
        }
        entries = found
    }

    func data(for entry: Entry) throws -> Data {
        let h = entry.localHeaderOffset
        guard h + 30 <= bytes.count, Self.u32(bytes, h) == 0x0403_4B50 else { throw Failure.corrupt("local header") }
        let start = h + 30 + Int(Self.u16(bytes, h + 26)) + Int(Self.u16(bytes, h + 28))
        guard start + entry.compressedSize <= bytes.count else { throw Failure.corrupt("entry data") }

        switch entry.method {
        case 0:
            return Data(bytes[start..<(start + entry.compressedSize)])
        case 8:
            guard entry.uncompressedSize > 0 else { return Data() }
            var out = [UInt8](repeating: 0, count: entry.uncompressedSize)
            let written = bytes.withUnsafeBufferPointer { src in
                out.withUnsafeMutableBufferPointer { dst in
                    // COMPRESSION_ZLIB is raw DEFLATE (RFC 1951), which is what ZIP stores.
                    compression_decode_buffer(dst.baseAddress!, entry.uncompressedSize,
                                              src.baseAddress! + start, entry.compressedSize,
                                              nil, COMPRESSION_ZLIB)
                }
            }
            guard written > 0 else { throw Failure.corrupt("inflate \(entry.path)") }
            return Data(out.prefix(written))
        default:
            throw Failure.unsupported(entry.method)
        }
    }

    private static func u16(_ b: [UInt8], _ o: Int) -> UInt16 { UInt16(b[o]) | UInt16(b[o + 1]) << 8 }
    private static func u32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24
    }
}
