import Foundation
import CommonCrypto
import CryptoKit

// Exact port of iPodDB/ic_info/cipher.py: table-described 128-bit block transform.
nonisolated struct ICInfoCipherTables: Sendable {
    static let defaultShift: [Int] = (0..<4).flatMap { column in
        (0..<4).map { row in (column * 4 + row * 5) % 16 }
    }

    let keyInput: [UInt8]
    let keySubstitution: [UInt8]
    let keyRoundSubstitution: [UInt8]
    let input: [UInt8]
    let output: [UInt8]
    let finalSubstitution: [UInt8]
    let rounds: [UInt32]
    let shift: [Int]
    let keyMixing: [UInt32]?
    let reverseSchedule: Bool

    init(
        keyInput: [UInt8],
        keySubstitution: [UInt8],
        keyRoundSubstitution: [UInt8],
        input: [UInt8],
        output: [UInt8],
        finalSubstitution: [UInt8],
        rounds: [UInt32],
        shift: [Int] = defaultShift,
        keyMixing: [UInt32]? = nil,
        reverseSchedule: Bool = false
    ) {
        self.keyInput = keyInput
        self.keySubstitution = keySubstitution
        self.keyRoundSubstitution = keyRoundSubstitution
        self.input = input
        self.output = output
        self.finalSubstitution = finalSubstitution
        self.rounds = rounds
        self.shift = shift
        self.keyMixing = keyMixing
        self.reverseSchedule = reverseSchedule
    }
}

nonisolated struct ICInfoTableCipher: Sendable {
    private let tables: ICInfoCipherTables
    private let inputInverse: [UInt8]
    private let outputInverse: [UInt8]
    private let finalInverse: [UInt8]
    private let roundSubInverse: [UInt8]
    private let mixInverse: [UInt32]
    private let mixOrigin: UInt32
    private let keys: [[UInt8]]

    private static func rotateRight(_ value: UInt32, by count: Int) -> UInt32 {
        let shift = count & 31
        return shift == 0 ? value : (value >> shift) | (value << (32 - shift))
    }

    private static func inversePermutation(_ table: [UInt8]) throws -> [UInt8] {
        guard table.count == 256 else {
            throw GameFailure(message: "Invalid cipher permutation length.")
        }
        var result = [UInt8](repeating: 0, count: 256)
        var seen = [Bool](repeating: false, count: 256)
        for (source, destination) in table.enumerated() {
            let idx = Int(destination)
            if seen[idx] {
                throw GameFailure(message: "Invalid cipher permutation (duplicate entry).")
            }
            seen[idx] = true
            result[idx] = UInt8(source)
        }
        return result
    }

    private static func inverseMatrix(rounds: [UInt32], roundSubInverse: [UInt8]) throws -> ([UInt32], UInt32) {
        let origin = rounds[Int(roundSubInverse[0])]
        let affine = origin
            ^ rotateRight(origin, by: 8)
            ^ rotateRight(origin, by: 16)
            ^ rotateRight(origin, by: 24)

        var columns: [UInt32] = []
        columns.reserveCapacity(32)
        for row in 0..<4 {
            for bit in 0..<8 {
                let col = rotateRight(rounds[Int(roundSubInverse[1 << bit])] ^ origin, by: row * 8)
                columns.append(col)
            }
        }

        for value in 0..<256 {
            var linear: UInt32 = 0
            for bit in 0..<8 where (value & (1 << bit)) != 0 {
                linear ^= columns[bit]
            }
            if linear != (rounds[Int(roundSubInverse[value])] ^ origin) {
                throw GameFailure(message: "Cipher mixing table is not linear.")
            }
        }

        var rows = [UInt64](repeating: 0, count: 32)
        for bit in 0..<32 {
            var row: UInt64 = 1 << (32 + bit)
            for (index, column) in columns.enumerated() {
                if ((column >> bit) & 1) != 0 {
                    row |= 1 << index
                }
            }
            rows[bit] = row
        }

        for bit in 0..<32 {
            let mask: UInt64 = 1 << bit
            guard let pivot = (bit..<32).first(where: { (rows[$0] & mask) != 0 }) else {
                throw GameFailure(message: "Cipher mixing matrix is singular.")
            }
            rows.swapAt(bit, pivot)
            for index in 0..<32 where index != bit && (rows[index] & mask) != 0 {
                rows[index] ^= rows[bit]
            }
        }

        return (rows.map { UInt32($0 >> 32) }, affine)
    }

    init(tables: ICInfoCipherTables, key: [UInt8]) throws {
        guard key.count == 16, tables.keyRoundSubstitution.count == 2560, tables.rounds.count == 256 else {
            throw GameFailure(message: "Invalid cipher key or round tables.")
        }
        guard tables.shift.sorted() == Array(0..<16) else {
            throw GameFailure(message: "Invalid cipher state permutation.")
        }
        self.tables = tables
        self.inputInverse = try Self.inversePermutation(tables.input)
        self.outputInverse = try Self.inversePermutation(tables.output)
        self.finalInverse = try Self.inversePermutation(tables.finalSubstitution)
        self.roundSubInverse = try Self.inversePermutation(tables.rounds.map { UInt8($0 >> 24) })
        let (inv, origin) = try Self.inverseMatrix(rounds: tables.rounds, roundSubInverse: self.roundSubInverse)
        self.mixInverse = inv
        self.mixOrigin = origin

        var expanded = key.map { tables.keyInput[Int($0)] }
        for roundIndex in 0..<10 {
            let previous = Array(expanded.suffix(16))
            var current = [UInt8](repeating: 0, count: 16)
            current[0] = previous[0] ^ tables.keyRoundSubstitution[roundIndex * 256 + Int(previous[13])]
            for index in 1..<4 {
                current[index] = previous[index] ^ tables.keySubstitution[Int(previous[12 + (index + 1) % 4])]
            }
            for index in 4..<16 {
                current[index] = previous[index] ^ current[index - 4]
            }
            expanded.append(contentsOf: current)
        }

        if let keyMixing = tables.keyMixing {
            guard keyMixing.count == 256 else {
                throw GameFailure(message: "Invalid cipher key mixing table.")
            }
            for offset in stride(from: 16, to: 160, by: 4) {
                var value: UInt32 = 0
                for row in 0..<4 {
                    value ^= Self.rotateRight(keyMixing[Int(expanded[offset + row])], by: row * 8)
                }
                expanded[offset] = UInt8((value >> 24) & 0xFF)
                expanded[offset + 1] = UInt8((value >> 16) & 0xFF)
                expanded[offset + 2] = UInt8((value >> 8) & 0xFF)
                expanded[offset + 3] = UInt8(value & 0xFF)
            }
        }

        var roundKeys: [[UInt8]] = []
        roundKeys.reserveCapacity(11)
        for offset in stride(from: 0, to: 176, by: 16) {
            roundKeys.append(Array(expanded[offset..<(offset + 16)]))
        }
        self.keys = tables.reverseSchedule ? roundKeys.reversed() : roundKeys
    }

    func encodeInput(_ data: [UInt8]) -> [UInt8] { data.map { tables.input[Int($0)] } }
    func decodeInput(_ data: [UInt8]) -> [UInt8] { data.map { inputInverse[Int($0)] } }
    func encodeOutput(_ data: [UInt8]) -> [UInt8] { data.map { tables.output[Int($0)] } }
    func decodeOutput(_ data: [UInt8]) -> [UInt8] { data.map { outputInverse[Int($0)] } }

    func encryptInternal(_ data: [UInt8]) throws -> [UInt8] {
        guard data.count == 16 else {
            throw GameFailure(message: "A cipher block must contain sixteen bytes.")
        }
        var state = zip(data, keys[0]).map(^)
        for roundIndex in 1..<10 {
            var result = [UInt8](repeating: 0, count: 16)
            for column in 0..<4 {
                let off = column * 4
                var value = (UInt32(keys[roundIndex][off]) << 24)
                    | (UInt32(keys[roundIndex][off + 1]) << 16)
                    | (UInt32(keys[roundIndex][off + 2]) << 8)
                    | UInt32(keys[roundIndex][off + 3])
                for row in 0..<4 {
                    let s = state[tables.shift[off + row]]
                    value ^= Self.rotateRight(tables.rounds[Int(s)], by: row * 8)
                }
                result[off] = UInt8((value >> 24) & 0xFF)
                result[off + 1] = UInt8((value >> 16) & 0xFF)
                result[off + 2] = UInt8((value >> 8) & 0xFF)
                result[off + 3] = UInt8(value & 0xFF)
            }
            state = result
        }
        return zip(tables.shift, keys[10]).map { index, keyByte in
            tables.finalSubstitution[Int(state[index])] ^ keyByte
        }
    }

    func decryptInternal(_ data: [UInt8]) throws -> [UInt8] {
        guard data.count == 16 else {
            throw GameFailure(message: "A cipher block must contain sixteen bytes.")
        }
        var state = [UInt8](repeating: 0, count: 16)
        for (outputIndex, sourceIndex) in tables.shift.enumerated() {
            state[sourceIndex] = finalInverse[Int(data[outputIndex] ^ keys[10][outputIndex])]
        }
        for roundIndex in stride(from: 9, through: 1, by: -1) {
            var previous = [UInt8](repeating: 0, count: 16)
            for column in 0..<4 {
                let off = column * 4
                let stateWord = (UInt32(state[off]) << 24)
                    | (UInt32(state[off + 1]) << 16)
                    | (UInt32(state[off + 2]) << 8)
                    | UInt32(state[off + 3])
                let keyWord = (UInt32(keys[roundIndex][off]) << 24)
                    | (UInt32(keys[roundIndex][off + 1]) << 16)
                    | (UInt32(keys[roundIndex][off + 2]) << 8)
                    | UInt32(keys[roundIndex][off + 3])
                let value = stateWord ^ keyWord ^ mixOrigin
                var decoded: UInt32 = 0
                for (bit, row) in mixInverse.enumerated() {
                    if ((row & value).nonzeroBitCount & 1) != 0 {
                        decoded |= 1 << bit
                    }
                }
                for row in 0..<4 {
                    previous[tables.shift[off + row]] = roundSubInverse[Int((decoded >> (row * 8)) & 0xFF)]
                }
            }
            state = previous
        }
        return zip(state, keys[0]).map(^)
    }

    func encrypt(_ data: [UInt8]) throws -> [UInt8] {
        encodeOutput(try encryptInternal(encodeInput(data)))
    }

    func decrypt(_ data: [UInt8]) throws -> [UInt8] {
        decodeInput(try decryptInternal(decodeOutput(data)))
    }
}

// AES-128-ECB boundary using CommonCrypto (exact equivalent of iPodDB/ic_info/aes.py).
nonisolated enum ICInfoAES {
    static func ecbCrypt(_ data: Data, key: Data, operation: CCOperation) throws -> Data {
        guard key.count == kCCKeySizeAES128, data.count % kCCBlockSizeAES128 == 0 else {
            throw GameFailure(message: "Invalid AES-128-ECB key or block length.")
        }
        var output = Data(count: data.count)
        var moved = 0
        let status = output.withUnsafeMutableBytes { outBuf in
            data.withUnsafeBytes { inBuf in
                key.withUnsafeBytes { keyBuf in
                    CCCrypt(
                        operation,
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionECBMode),
                        keyBuf.baseAddress, kCCKeySizeAES128,
                        nil,
                        inBuf.baseAddress, data.count,
                        outBuf.baseAddress, data.count,
                        &moved
                    )
                }
            }
        }
        guard status == kCCSuccess, moved == data.count else {
            throw GameFailure(message: "AES-128-ECB operation failed (\(status)).")
        }
        return output
    }

    static func ecbEncrypt(_ data: Data, key: Data) throws -> Data {
        try ecbCrypt(data, key: key, operation: CCOperation(kCCEncrypt))
    }

    static func ecbDecrypt(_ data: Data, key: Data) throws -> Data {
        try ecbCrypt(data, key: key, operation: CCOperation(kCCDecrypt))
    }
}

// Pure math helpers from iPodDB/ic_info/derivation.py and envelope.py.
nonisolated enum ICInfoMath {
    // GF(256) multiplication modulo the AES polynomial 0x11B.
    static func mixByte(_ left: UInt8, _ right: UInt8) -> UInt8 {
        var a = UInt16(left)
        var b = right
        var result: UInt16 = 0
        for _ in 0..<8 {
            if (b & 1) != 0 {
                result ^= a
            }
            a = (a << 1) ^ ((a & 0x80) != 0 ? 0x11B : 0)
            b >>= 1
        }
        return UInt8(result & 0xFF)
    }

    // Derives the (authKey, bodyKey) 16-byte pair from an 8-byte FireWire GUID.
    static func identityMaterial(guid: Data) throws -> (authKey: [UInt8], bodyKey: [UInt8]) {
        guard guid.count == 8 else {
            throw GameFailure(message: "A FireWire GUID must contain exactly eight bytes.")
        }
        let guidBytes = [UInt8](guid)
        let indices = (0..<16).map { (UInt64($0) << 8) | UInt64(guidBytes[$0 % 8]) }
        let authKey = indices.map { value in
            UInt8((205 * ((34835 * value + 142695406) % 65014) + 205) & 0xFF)
        }
        let bodyKey = indices.map { value in
            UInt8((185 * ((15280 * value + 125213766) % 63140) + 210) & 0xFF)
        }
        return (authKey, bodyKey)
    }
}
