import Foundation
import CryptoKit

// Codec family identifiers matching iOpenPod's game authorization mapping.
nonisolated enum GameAuthorizationFamily: Int, Sendable, CaseIterable {
    case video5 = 13
    case video55 = 25
    case classic6 = 24
    case classic65 = 33
    case classic7 = 35
    case nano3 = 26
    case nano4 = 31
    case nano5 = 34

    // Additional tested updater families mapped to the same codec groups.
    static let supportedFamilies: Set<Int> = [13, 20, 25, 24, 33, 35, 38, 26, 31, 34]

    static let testedReleases: [Int: (Int, Int, Int)] = [
        13: (1, 3, 0),
        20: (1, 3, 0),
        25: (1, 3, 0),
        24: (1, 1, 2),
        33: (2, 0, 1),
        35: (2, 0, 4),
        38: (2, 0, 5),
        26: (1, 1, 3),
        31: (1, 0, 4),
        34: (1, 0, 2),
    ]

    static func forUSBProductID(_ productID: Int) -> Int? {
        switch productID {
        case 0x1209: return Self.video5.rawValue
        case 0x1261: return Self.classic65.rawValue
        case 0x1262: return Self.nano3.rawValue
        case 0x1263: return Self.nano4.rawValue
        case 0x1265: return Self.nano5.rawValue
        default: return nil
        }
    }
}

// Lossless IC-Info record tree (`sean` / `grup` / `user` / `key `) ported from iPodDB/ic_info/records.py.
nonisolated struct ICInfoRecord: Equatable, Sendable {
    let tag: Data
    let identifier: UInt32
    let reserved: UInt32
    let payload: Data
    let children: [ICInfoRecord]

    static let maxStoreBytes = 0x80000
    static let headerSize = 20
    static let prefix = Data(count: 12)
    static let maxDepth = 16

    func child(tag: String) throws -> ICInfoRecord {
        let tagData = Data(tag.utf8)
        let matches = children.filter { $0.tag == tagData }
        guard matches.count == 1 else {
            throw GameFailure(message: "IC-Info requires exactly one '\(tag)' record here.")
        }
        return matches[0]
    }

    func replacingChild(_ replacement: ICInfoRecord) throws -> ICInfoRecord {
        let original = try child(tag: String(decoding: replacement.tag, as: UTF8.self))
        var replaced = false
        let updated = children.map { row -> ICInfoRecord in
            if !replaced && row == original {
                replaced = true
                return replacement
            }
            return row
        }
        return ICInfoRecord(tag: tag, identifier: identifier, reserved: reserved, payload: payload, children: updated)
    }

    static func parse(_ data: Data) throws -> ICInfoRecord {
        guard data.count >= 32, data.count <= maxStoreBytes, data.prefix(12) == prefix else {
            throw GameFailure(message: "Invalid decoded IC-Info size or prefix.")
        }
        let bytes = [UInt8](data)

        func readUInt32(_ offset: Int) -> UInt32 {
            (UInt32(bytes[offset]) << 24)
                | (UInt32(bytes[offset + 1]) << 16)
                | (UInt32(bytes[offset + 2]) << 8)
                | UInt32(bytes[offset + 3])
        }

        func readRecord(start: Int, end: Int, depth: Int) throws -> (ICInfoRecord, Int) {
            guard depth <= maxDepth, end - start >= headerSize else {
                throw GameFailure(message: "Truncated or excessively nested IC-Info record.")
            }
            let size = Int(readUInt32(start))
            let tag = Data(bytes[(start + 4)..<(start + 8)])
            let identifier = readUInt32(start + 8)
            let count = Int(readUInt32(start + 12))
            let reserved = readUInt32(start + 16)
            guard size >= headerSize, size <= end - start else {
                throw GameFailure(message: "IC-Info record crosses its parent boundary.")
            }
            let stop = start + size
            var cursor = start + headerSize
            guard count <= (size - headerSize) / headerSize else {
                throw GameFailure(message: "IC-Info child count exceeds the record size.")
            }
            var children: [ICInfoRecord] = []
            if count > 0 {
                children.reserveCapacity(count)
                for _ in 0..<count {
                    let (child, next) = try readRecord(start: cursor, end: stop, depth: depth + 1)
                    children.append(child)
                    cursor = next
                }
                guard cursor == stop else {
                    throw GameFailure(message: "IC-Info child count leaves unclaimed bytes.")
                }
            }
            let payload = count == 0 ? Data(bytes[cursor..<stop]) : Data()
            return (ICInfoRecord(tag: tag, identifier: identifier, reserved: reserved, payload: payload, children: children), stop)
        }

        let (root, end) = try readRecord(start: 12, end: bytes.count, depth: 0)
        guard root.tag == Data("sean".utf8), end == bytes.count else {
            throw GameFailure(message: "IC-Info requires exactly one 'sean' root record.")
        }
        return root
    }

    func serialized() throws -> Data {
        guard tag == Data("sean".utf8) else {
            throw GameFailure(message: "IC-Info requires a 'sean' root record.")
        }
        var output = Data(Self.prefix)

        func writeUInt32(_ value: UInt32, into data: inout Data, at offset: Int) {
            data[offset] = UInt8((value >> 24) & 0xFF)
            data[offset + 1] = UInt8((value >> 16) & 0xFF)
            data[offset + 2] = UInt8((value >> 8) & 0xFF)
            data[offset + 3] = UInt8(value & 0xFF)
        }

        func write(_ record: ICInfoRecord, depth: Int) throws {
            guard depth <= Self.maxDepth else {
                throw GameFailure(message: "IC-Info nesting exceeds the supported bound.")
            }
            guard record.tag.count == 4, record.children.isEmpty || record.payload.isEmpty else {
                throw GameFailure(message: "Invalid IC-Info record fields.")
            }
            let start = output.count
            output.append(Data(count: Self.headerSize))
            if !record.children.isEmpty {
                for child in record.children {
                    try write(child, depth: depth + 1)
                }
            } else {
                guard record.payload.count <= Self.maxStoreBytes - output.count else {
                    throw GameFailure(message: "IC-Info exceeds the supported byte limit.")
                }
                output.append(record.payload)
            }
            guard output.count <= Self.maxStoreBytes else {
                throw GameFailure(message: "IC-Info exceeds the supported byte limit.")
            }
            let size = UInt32(output.count - start)
            writeUInt32(size, into: &output, at: start)
            output.replaceSubrange((start + 4)..<(start + 8), with: record.tag)
            writeUInt32(record.identifier, into: &output, at: start + 8)
            writeUInt32(UInt32(record.children.count), into: &output, at: start + 12)
            writeUInt32(record.reserved, into: &output, at: start + 16)
        }

        try write(self, depth: 0)
        return output
    }
}

// Game authorization helpers and path management.
// Key material is never bundled in the repository; callers supply a user-chosen local source file at runtime.
nonisolated enum GameAuthorization {
    static let authorizationRelativePath = "iPod_Control/iTunes/IC-Info.sidb"
    static let maxAuthorizationBytes = 0x80000
    static let sourceBookmarkDefaultsKey = "gameAuthorizationSourceBookmark"

    static func authorizationURL(base: URL) -> URL {
        base.appendingPathComponent(authorizationRelativePath)
    }

    static func hasAuthorization(base: URL) -> Bool {
        FileManager.default.fileExists(atPath: authorizationURL(base: base).path)
    }

    static func parseGUID(_ hex: String) -> Data? {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "0x", with: "")
            .replacingOccurrences(of: "0X", with: "")
        guard cleaned.count == 16 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(8)
        var index = cleaned.startIndex
        for _ in 0..<8 {
            let next = cleaned.index(index, offsetBy: 2)
            guard let byte = UInt8(cleaned[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return Data(bytes)
    }

    // Verifies a user-chosen authorization file against an optional expected SHA-256 hex digest.
    static func loadSourceFile(at url: URL, expectedSHA256: String? = nil) throws -> Data {
        let data = try Data(contentsOf: url)
        guard !data.isEmpty, data.count <= maxAuthorizationBytes else {
            throw GameFailure(message: String(localized: "app.theSelectedGameAuthorizationFile"))
        }
        if let expectedSHA256 {
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard digest.caseInsensitiveCompare(expectedSHA256) == .orderedSame else {
                throw GameFailure(message: String(localized: "app.theSelectedGameAuthorizationFile2"))
            }
        }
        return data
    }

    // Reads the "guid" field from a companion source.json in the same folder as the chosen IC-Info.sidb, if present.
    static let sourceGUIDDefaultsKey = "gameAuthorizationSourceGUID"

    static func readSourceGUID(nextTo sourceURL: URL) -> String? {
        readSourceGUID(fromMetadata: sourceURL.deletingLastPathComponent().appendingPathComponent("source.json"))
    }

    static func readSourceGUID(fromMetadata metadataURL: URL) -> String? {
        guard let data = try? Data(contentsOf: metadataURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let guid = json["guid"] as? String,
              parseGUID(guid) != nil
        else { return nil }
        return guid
    }

    // Installs a user-supplied IC-Info.sidb onto the iPod if one is not already present (or when replacing).
    static func installAuthorization(from sourceURL: URL, to base: URL, expectedSHA256: String? = nil) throws {
        let data = try loadSourceFile(at: sourceURL, expectedSHA256: expectedSHA256)
        let destination = authorizationURL(base: base)
        let directory = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: destination, options: .atomic)
    }

    // Re-binds a source IC-Info.sidb (and optional source GUID) to the destination iPod's GUID and codec family,
    // merging with any existing IC-Info.sidb on the iPod before writing atomically.
    static func authorizeIPod(
        from sourceURL: URL,
        sourceGUIDHex: String,
        to base: URL,
        destinationGUID: Data,
        destinationFamily: Int,
        expectedSHA256: String? = nil,
        tables: ICInfoTables? = nil,
        sessions: ICInfoSessions? = nil
    ) throws -> ICInfoTransferResult {
        guard let sourceGUID = parseGUID(sourceGUIDHex) else {
            throw GameFailure(message: String(localized: "app.theSourceGameAuthorizationGuid"))
        }
        let sourceData = try loadSourceFile(at: sourceURL, expectedSHA256: expectedSHA256)
        let resolvedTables = try tables ?? ICInfoTables.loadFromBundle()
        let resolvedSessions = try sessions ?? ICInfoSessions.loadFromBundle()
        let destination = authorizationURL(base: base)
        let existing = try? Data(contentsOf: destination)

        let result = try ICInfoTransfer.prepareTransfer(
            source: sourceData,
            sourceGUID: sourceGUID,
            destinationGUID: destinationGUID,
            destinationFamily: destinationFamily,
            existing: existing,
            tables: resolvedTables,
            sessions: resolvedSessions
        )

        let directory = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try result.data.write(to: destination, options: .atomic)
        return result
    }
}
