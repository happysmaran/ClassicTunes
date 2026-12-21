import Foundation
import Compression

// EPUB and comic archives are ZIP files, and Foundation cannot read ZIPs. This reader covers what
// real books use (stored and deflated entries, no encryption, no ZIP64) so the app needs no
// third-party package for it.
nonisolated struct ZipArchive {
    struct Entry {
        let name: String
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let headerOffset: Int
    }

    enum ZipError: Error {
        case unreadable
        case unsupported
        case corrupt
    }

    private let data: Data
    let entries: [String: Entry]
    let orderedNames: [String]

    init(url: URL) throws {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { throw ZipError.unreadable }
        self.data = data
        var found: [String: Entry] = [:]
        var order: [String] = []
        try Self.readDirectory(data) { entry in
            found[entry.name] = entry
            order.append(entry.name)
        }
        entries = found
        orderedNames = order
    }

    func contains(_ name: String) -> Bool { entries[name] != nil }

    func data(for name: String) throws -> Data {
        guard let entry = entries[name] else { throw ZipError.corrupt }
        let local = entry.headerOffset
        guard local + 30 <= data.count, Self.u32(data, local) == 0x04034b50 else { throw ZipError.corrupt }
        let start = local + 30 + Int(Self.u16(data, local + 26)) + Int(Self.u16(data, local + 28))
        let end = start + entry.compressedSize
        guard start >= 0, end <= data.count else { throw ZipError.corrupt }
        let raw = data.subdata(in: start..<end)
        switch entry.method {
        case 0:
            return raw
        case 8:
            return try Self.inflate(raw, expected: entry.uncompressedSize)
        default:
            throw ZipError.unsupported
        }
    }

    // Names inside an archive are untrusted, so anything that could leave the target folder is skipped.
    func extractAll(to folder: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let root = folder.standardizedFileURL.path
        for name in orderedNames where !name.hasSuffix("/") {
            let target = folder.appendingPathComponent(name).standardizedFileURL
            guard target.path.hasPrefix(root + "/") else { continue }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data(for: name).write(to: target, options: .atomic)
        }
    }

    // MARK: Parsing

    private static func readDirectory(_ data: Data, _ add: (Entry) -> Void) throws {
        let minimum = 22
        guard data.count >= minimum else { throw ZipError.corrupt }
        // The end-of-central-directory record sits at the very end, behind an optional comment.
        var position = data.count - minimum
        let limit = max(0, data.count - minimum - 65535)
        while position >= limit, u32(data, position) != 0x06054b50 { position -= 1 }
        guard position >= limit else { throw ZipError.corrupt }

        let count = Int(u16(data, position + 10))
        var cursor = Int(u32(data, position + 16))
        for _ in 0..<count {
            guard cursor + 46 <= data.count, u32(data, cursor) == 0x02014b50 else { throw ZipError.corrupt }
            let method = u16(data, cursor + 10)
            let compressed = Int(u32(data, cursor + 20))
            let uncompressed = Int(u32(data, cursor + 24))
            let nameLength = Int(u16(data, cursor + 28))
            let extraLength = Int(u16(data, cursor + 30))
            let commentLength = Int(u16(data, cursor + 32))
            let offset = Int(u32(data, cursor + 42))
            guard cursor + 46 + nameLength <= data.count else { throw ZipError.corrupt }
            let nameData = data.subdata(in: (cursor + 46)..<(cursor + 46 + nameLength))
            let name = String(data: nameData, encoding: .utf8) ?? String(decoding: nameData, as: UTF8.self)
            add(Entry(name: name, method: method, compressedSize: compressed, uncompressedSize: uncompressed, headerOffset: offset))
            cursor += 46 + nameLength + extraLength + commentLength
        }
    }

    // COMPRESSION_ZLIB is raw deflate, which is exactly what ZIP stores.
    private static func inflate(_ raw: Data, expected: Int) throws -> Data {
        if expected == 0 { return Data() }
        var output = Data(count: expected)
        let written = output.withUnsafeMutableBytes { destination -> Int in
            raw.withUnsafeBytes { source -> Int in
                guard let destinationBase = destination.bindMemory(to: UInt8.self).baseAddress,
                      let sourceBase = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(destinationBase, expected, sourceBase, raw.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expected else { throw ZipError.corrupt }
        return output
    }

    private static func u16(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[data.startIndex + offset]) | UInt16(data[data.startIndex + offset + 1]) << 8
    }

    private static func u32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(u16(data, offset)) | UInt32(u16(data, offset + 2)) << 16
    }
}
