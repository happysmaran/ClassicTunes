import Foundation
import CryptoKit

// Loads the bundled IC-Info lookup tables from Resources/ICInfo (or a custom directory for tests).
nonisolated final class ICInfoTables: @unchecked Sendable {
    let auth: ICInfoCipherTables
    let body: ICInfoCipherTables
    let device: ICInfoCipherTables
    let bindingTables: [UInt8]       // 40,960 bytes
    let bindingMixing: [UInt32]      // 256 words
    let bindingFirst: [UInt8]        // 256 bytes
    let bindingSecond: [UInt8]       // 256 bytes
    let derivationWords: Data        // 262,144 bytes (65,536 little-endian UInt32)

    private struct RawCipherTable: Decodable {
        let key_input: String
        let key_substitution: String
        let key_round_substitution: String
        let input: String
        let output: String
        let final_substitution: String
        let rounds: [UInt32]
        let shift: [Int]
        let key_mixing: [UInt32]?
        let reverse_schedule: Bool

        func decode() throws -> ICInfoCipherTables {
            ICInfoCipherTables(
                keyInput: try hexBytes(key_input),
                keySubstitution: try hexBytes(key_substitution),
                keyRoundSubstitution: try hexBytes(key_round_substitution),
                input: try hexBytes(input),
                output: try hexBytes(output),
                finalSubstitution: try hexBytes(final_substitution),
                rounds: rounds,
                shift: shift,
                keyMixing: key_mixing,
                reverseSchedule: reverse_schedule
            )
        }
    }

    private struct RawCipherTablesFile: Decodable {
        let auth: RawCipherTable
        let body: RawCipherTable
        let device: RawCipherTable
    }

    static func hexBytes(_ hex: String) throws -> [UInt8] {
        guard hex.count % 2 == 0 else {
            throw GameFailure(message: "Invalid hex string in IC-Info cipher tables.")
        }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else {
                throw GameFailure(message: "Invalid hex byte in IC-Info cipher tables.")
            }
            bytes.append(byte)
            index = next
        }
        return bytes
    }

    static func loadFromBundle(_ bundle: Bundle = .main) throws -> ICInfoTables {
        guard let dir = bundle.url(forResource: "cipher_tables", withExtension: "json", subdirectory: "ICInfo")?.deletingLastPathComponent()
            ?? bundle.url(forResource: "cipher_tables", withExtension: "json")?.deletingLastPathComponent()
        else {
            throw GameFailure(message: "Missing bundled IC-Info resource tables.")
        }
        return try load(from: dir)
    }

    static func load(from directory: URL) throws -> ICInfoTables {
        let cipherData = try Data(contentsOf: directory.appendingPathComponent("cipher_tables.json"))
        let raw = try JSONDecoder().decode(RawCipherTablesFile.self, from: cipherData)

        let bindingData = try Data(contentsOf: directory.appendingPathComponent("binding_tables.bin"))
        guard bindingData.count == 42496 else {
            throw GameFailure(message: "Invalid IC-Info binding_tables.bin size.")
        }
        let bBytes = [UInt8](bindingData)
        var mixing: [UInt32] = []
        mixing.reserveCapacity(256)
        for i in 0..<256 {
            let off = 40960 + i * 4
            let w = (UInt32(bBytes[off]) << 24)
                | (UInt32(bBytes[off + 1]) << 16)
                | (UInt32(bBytes[off + 2]) << 8)
                | UInt32(bBytes[off + 3])
            mixing.append(w)
        }

        let derivationData = try Data(contentsOf: directory.appendingPathComponent("derivation_words.bin"))
        guard derivationData.count == 65536 * 4 else {
            throw GameFailure(message: "Invalid IC-Info derivation_words.bin size.")
        }

        return ICInfoTables(
            auth: try raw.auth.decode(),
            body: try raw.body.decode(),
            device: try raw.device.decode(),
            bindingTables: Array(bBytes[0..<40960]),
            bindingMixing: mixing,
            bindingFirst: Array(bBytes[41984..<42240]),
            bindingSecond: Array(bBytes[42240..<42496]),
            derivationWords: derivationData
        )
    }

    init(
        auth: ICInfoCipherTables,
        body: ICInfoCipherTables,
        device: ICInfoCipherTables,
        bindingTables: [UInt8],
        bindingMixing: [UInt32],
        bindingFirst: [UInt8],
        bindingSecond: [UInt8],
        derivationWords: Data
    ) {
        self.auth = auth
        self.body = body
        self.device = device
        self.bindingTables = bindingTables
        self.bindingMixing = bindingMixing
        self.bindingFirst = bindingFirst
        self.bindingSecond = bindingSecond
        self.derivationWords = derivationWords
    }

    func nextDerivationWord(seed: UInt16) -> UInt32 {
        let rawSeed = Int((UInt32(seed) &* 0x8945 &+ 0xE16B) & 0xFFFF)
        let off = rawSeed * 4
        let raw: UInt32 = derivationWords.withUnsafeBytes { buf in
            let b0 = UInt32(buf[off])
            let b1 = UInt32(buf[off + 1]) << 8
            let b2 = UInt32(buf[off + 2]) << 16
            let b3 = UInt32(buf[off + 3]) << 24
            return b0 | b1 | b2 | b3
        }
        return raw &* 0xD6DDF37F &+ 0x5C2CD6FF
    }
}

// Exact port of iPodDB/ic_info/envelope.py.
nonisolated enum ICInfoEnvelope {
    static let maxEnvelopeBytes = 0x80000
    static let supportedVersions: Set<UInt32> = [0x00060002, 0x00060003]
    private static let bodyEncode: [UInt8] = (0..<256).map { UInt8(($0 * 181) & 0xFF) }
    private static let bodyDecode: [UInt8] = (0..<256).map { UInt8(($0 * 157) & 0xFF) }
    private static let iv: [UInt8] = [
        0x16, 0xB8, 0xC8, 0x43, 0x0C, 0xCE, 0x4E, 0xE8,
        0xD4, 0x48, 0x72, 0xFD, 0x98, 0xBD, 0xD7, 0x37,
    ]

    private static func backingLength(_ backing: [UInt8]) throws -> Int {
        guard backing.count >= 32,
              backing[0..<12].allSatisfy({ $0 == 0 }),
              Array(backing[16..<20]) == Array("sean".utf8)
        else {
            throw GameFailure(message: "The decoded authorization store has an invalid root.")
        }
        let length = Int(
            (UInt32(backing[12]) << 24)
            | (UInt32(backing[13]) << 16)
            | (UInt32(backing[14]) << 8)
            | UInt32(backing[15])
        ) + 12
        guard length >= 32, length <= backing.count else {
            throw GameFailure(message: "The decoded authorization store has an invalid length.")
        }
        return length
    }

    static func decode(_ blob: Data, guid: Data, tables: ICInfoTables) throws -> (version: UInt32, backing: Data) {
        let (authKey, bodyKey) = try ICInfoMath.identityMaterial(guid: guid)
        guard blob.count >= 52, blob.count <= maxEnvelopeBytes, (blob.count - 20) % 16 == 0 else {
            throw GameFailure(message: "Invalid IC-Info envelope size.")
        }
        let bytes = [UInt8](blob)
        let version = (UInt32(bytes[0]) << 24)
            | (UInt32(bytes[1]) << 16)
            | (UInt32(bytes[2]) << 8)
            | UInt32(bytes[3])
        guard supportedVersions.contains(version) else {
            throw GameFailure(message: "Unsupported IC-Info envelope version.")
        }
        let md5Digest = Array(Insecure.MD5.hash(data: Data(bytes[0..<(bytes.count - 16)])))
        let expectedTag = try ICInfoTableCipher(tables: tables.auth, key: authKey).encrypt(md5Digest)
        let actualTag = Array(bytes[(bytes.count - 16)..<bytes.count])
        guard expectedTag == actualTag else {
            throw GameFailure(message: "IC-Info authentication failed for the supplied device GUID.")
        }

        let bodyCipher = try ICInfoTableCipher(tables: tables.body, key: bodyKey)
        var chain = iv
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count - 20)
        for offset in stride(from: 4, to: bytes.count - 16, by: 16) {
            let encrypted = bodyCipher.decodeOutput(Array(bytes[offset..<(offset + 16)]))
            let plain = try bodyCipher.decryptInternal(encrypted)
            let xored = zip(plain, chain).map(^)
            let decoded = bodyCipher.decodeInput(xored).map { bodyDecode[Int($0)] }
            result.append(contentsOf: decoded)
            chain = encrypted
        }

        let length = try backingLength(result)
        guard result.count - length < 16, result[length...].allSatisfy({ $0 == 0 }) else {
            throw GameFailure(message: "Invalid IC-Info envelope padding.")
        }
        return (version, Data(result[0..<length]))
    }

    static func encode(_ backing: Data, guid: Data, version: UInt32 = 0x00060002, tables: ICInfoTables) throws -> Data {
        let (authKey, bodyKey) = try ICInfoMath.identityMaterial(guid: guid)
        guard supportedVersions.contains(version) else {
            throw GameFailure(message: "Unsupported IC-Info envelope version.")
        }
        let backingBytes = [UInt8](backing)
        guard try backingLength(backingBytes) == backingBytes.count else {
            throw GameFailure(message: "The authorization tree has trailing bytes.")
        }
        let paddedLength = (backingBytes.count + 15) & ~15
        guard paddedLength + 20 <= maxEnvelopeBytes else {
            throw GameFailure(message: "IC-Info envelope exceeds its size limit.")
        }
        var padded = backingBytes + [UInt8](repeating: 0, count: paddedLength - backingBytes.count)
        padded = padded.map { bodyEncode[Int($0)] }

        let bodyCipher = try ICInfoTableCipher(tables: tables.body, key: bodyKey)
        var result: [UInt8] = [
            UInt8((version >> 24) & 0xFF),
            UInt8((version >> 16) & 0xFF),
            UInt8((version >> 8) & 0xFF),
            UInt8(version & 0xFF),
        ]
        result.reserveCapacity(paddedLength + 20)
        var chain = iv
        for offset in stride(from: 0, to: padded.count, by: 16) {
            let plain = bodyCipher.encodeInput(Array(padded[offset..<(offset + 16)]))
            chain = try bodyCipher.encryptInternal(zip(plain, chain).map(^))
            result.append(contentsOf: bodyCipher.encodeOutput(chain))
        }
        let md5Digest = Array(Insecure.MD5.hash(data: Data(result)))
        let tag = try ICInfoTableCipher(tables: tables.auth, key: authKey).encrypt(md5Digest)
        result.append(contentsOf: tag)
        return Data(result)
    }
}

// Exact port of iPodDB/ic_info/binding.py.
nonisolated enum ICInfoBinding {
    private static let shift = [0, 5, 10, 15, 4, 9, 14, 3, 8, 13, 2, 7, 12, 1, 6, 11]
    private static let prefix: [UInt8] = [
        0x5B, 0x53, 0xBA, 0xE2, 0xA6, 0x6F, 0x01, 0x67,
        0x73, 0x29, 0x10, 0xC5, 0x20, 0x99, 0xB7, 0x33, 0x81,
    ]
    private static let suffix: [UInt8] = [
        0x54, 0xDA, 0x7B, 0x97, 0xE1, 0xF9, 0x0E, 0xC3,
        0xAE, 0x64, 0x6E, 0x3A,
    ]

    private static func rotateRight(_ value: UInt32, by count: Int) -> UInt32 {
        let s = count & 31
        return s == 0 ? value : (value >> s) | (value << (32 - s))
    }

    private static func fixedTransform(_ value: [UInt8], tables: ICInfoTables) -> [UInt8] {
        var state = value
        for roundIndex in 0..<9 {
            var result = [UInt8](repeating: 0, count: 16)
            for column in 0..<4 {
                var word: UInt32 = 0
                for row in 0..<4 {
                    let position = column * 4 + row
                    let sub = tables.bindingTables[roundIndex * 4096 + position * 256 + Int(state[shift[position]])]
                    word ^= rotateRight(tables.bindingMixing[Int(sub)], by: row * 8)
                }
                let off = column * 4
                result[off] = UInt8((word >> 24) & 0xFF)
                result[off + 1] = UInt8((word >> 16) & 0xFF)
                result[off + 2] = UInt8((word >> 8) & 0xFF)
                result[off + 3] = UInt8(word & 0xFF)
            }
            state = result
        }
        return (0..<16).map { position in
            tables.bindingTables[9 * 4096 + position * 256 + Int(state[shift[position]])]
        }
    }

    private static func beBytes(_ value: UInt32) -> [UInt8] {
        [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF),
        ]
    }

    static func deriveDeviceKey(
        guid: Data,
        account: UInt32,
        key: UInt32,
        accountVersion: UInt32,
        kind: Int,
        tables: ICInfoTables
    ) throws -> [UInt8] {
        guard guid.count == 8 else {
            throw GameFailure(message: "Invalid IC-Info GUID length.")
        }
        guard (accountVersion & 0x00FF00FF) == 0x00010001 else {
            throw GameFailure(message: "Unsupported IC-Info account-version binding.")
        }
        let identity = [UInt8](guid) + beBytes(key) + beBytes(account)
        if kind == 1 {
            let digest = Array(Insecure.SHA1.hash(data: Data(prefix + identity + suffix)))
            let transformed = fixedTransform(Array(digest[0..<16]), tables: tables)
            let s0 = (UInt16(digest[16]) << 8) | UInt16(digest[17])
            let s1 = (UInt16(digest[18]) << 8) | UInt16(digest[19])
            let generated = beBytes(tables.nextDerivationWord(seed: s0)) + beBytes(tables.nextDerivationWord(seed: s1))
            var output = [UInt8](repeating: 0, count: 16)
            for position in 0..<16 {
                var value: UInt8 = 0
                for (index, left) in generated.enumerated() {
                    value ^= ICInfoMath.mixByte(left, transformed[(position + index) & 7])
                }
                output[position] = UInt8((UInt16(value) * 239 + 154) & 0xFF)
            }
            return output
        }
        if kind == 0 {
            let transformed = fixedTransform(identity, tables: tables)
            var expanded: [UInt8] = []
            expanded.reserveCapacity(32)
            for v in transformed {
                expanded.append(tables.bindingFirst[Int(v)])
                expanded.append(tables.bindingSecond[Int(v)])
            }
            let s0 = (UInt16(transformed[0]) << 8) | UInt16(transformed[1])
            let s1 = (UInt16(transformed[2]) << 8) | UInt16(transformed[3])
            let generated = beBytes(tables.nextDerivationWord(seed: s0)) + beBytes(tables.nextDerivationWord(seed: s1))
            var swapped: [UInt8] = []
            swapped.reserveCapacity(16)
            for column in 0..<4 {
                let c = column * 4
                swapped.append(transformed[c])
                swapped.append(transformed[c + 2])
                swapped.append(transformed[c + 1])
                swapped.append(transformed[c + 3])
            }
            var tail: [UInt8] = []
            tail.reserveCapacity(32)
            for v in swapped {
                tail.append(tables.bindingFirst[Int(v)])
                tail.append(tables.bindingSecond[Int(v)])
            }
            let digest = Array(Insecure.MD5.hash(data: Data(generated + expanded[8...] + tail)))
            return digest.map { UInt8((UInt16($0) * 239 + 154) & 0xFF) }
        }
        throw GameFailure(message: "Unsupported IC-Info key kind.")
    }

    static func unwrapValue(
        _ value: Data,
        session: Data,
        guid: Data,
        account: UInt32,
        key: UInt32,
        accountVersion: UInt32,
        kind: Int,
        tables: ICInfoTables
    ) throws -> Data {
        guard value.count == 16, session.count == 16 else {
            throw GameFailure(message: "IC-Info values and account sessions must contain 16 bytes.")
        }
        let devKey = try deriveDeviceKey(guid: guid, account: account, key: key, accountVersion: accountVersion, kind: kind, tables: tables)
        let cipher = try ICInfoTableCipher(tables: tables.device, key: devKey)
        let inner = (accountVersion & 0x100) != 0 ? try ICInfoAES.ecbDecrypt(value, key: session) : value
        return Data(try cipher.encrypt([UInt8](inner)))
    }

    static func wrapValue(
        _ value: Data,
        session: Data,
        guid: Data,
        account: UInt32,
        key: UInt32,
        accountVersion: UInt32,
        kind: Int,
        tables: ICInfoTables
    ) throws -> Data {
        guard value.count == 16, session.count == 16 else {
            throw GameFailure(message: "IC-Info values and account sessions must contain 16 bytes.")
        }
        let devKey = try deriveDeviceKey(guid: guid, account: account, key: key, accountVersion: accountVersion, kind: kind, tables: tables)
        let cipher = try ICInfoTableCipher(tables: tables.device, key: devKey)
        let inner = Data(try cipher.decrypt([UInt8](value)))
        return (accountVersion & 0x100) != 0 ? try ICInfoAES.ecbEncrypt(inner, key: session) : inner
    }

    static func rebindValue(
        _ value: Data,
        session: Data,
        sourceGUID: Data,
        destinationGUID: Data,
        account: UInt32,
        key: UInt32,
        accountVersion: UInt32,
        kind: Int,
        tables: ICInfoTables
    ) throws -> Data {
        let finalKey = try unwrapValue(value, session: session, guid: sourceGUID, account: account, key: key, accountVersion: accountVersion, kind: kind, tables: tables)
        let rebound = try wrapValue(finalKey, session: session, guid: destinationGUID, account: account, key: key, accountVersion: accountVersion, kind: kind, tables: tables)
        let check = try unwrapValue(rebound, session: session, guid: destinationGUID, account: account, key: key, accountVersion: accountVersion, kind: kind, tables: tables)
        guard check == finalKey else {
            throw GameFailure(message: "IC-Info final-key verification failed.")
        }
        return rebound
    }
}
