import Foundation
import Security

// RSA-OAEP-SHA1 session unwrap/rewrap using macOS Security.framework (port of iPodDB/ic_info/sessions.py).
nonisolated final class ICInfoSessions: @unchecked Sendable {
    private static let familyGroups: [Int: String] = [
        13: "video", 20: "video", 25: "video",
        24: "classic", 33: "classic", 35: "classic", 38: "classic",
        26: "nano34", 31: "nano34",
        34: "nano5",
    ]

    private struct KeyPairEntry: Decodable {
        let private_der: String
        let public_der: String
    }

    private let entries: [String: KeyPairEntry]

    static func loadFromBundle(_ bundle: Bundle = .main) throws -> ICInfoSessions {
        guard let url = bundle.url(forResource: "session_keys", withExtension: "json", subdirectory: "ICInfo")
            ?? bundle.url(forResource: "session_keys", withExtension: "json")
        else {
            throw GameFailure(message: "Missing bundled IC-Info session_keys.json.")
        }
        return try load(from: url)
    }

    static func load(from url: URL) throws -> ICInfoSessions {
        let data = try Data(contentsOf: url)
        let decoded = try JSONDecoder().decode([String: KeyPairEntry].self, from: data)
        return ICInfoSessions(entries: decoded)
    }

    private init(entries: [String: KeyPairEntry]) {
        self.entries = entries
    }

    private func makeKey(family: Int, isPrivate: Bool) throws -> SecKey {
        guard let group = Self.familyGroups[family], let entry = entries[group] else {
            throw GameFailure(message: "Unsupported IC-Info updater family: \(family).")
        }
        let b64 = isPrivate ? entry.private_der : entry.public_der
        guard let der = Data(base64Encoded: b64) else {
            throw GameFailure(message: "Invalid base64 key data for IC-Info group '\(group)'.")
        }
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: isPrivate ? kSecAttrKeyClassPrivate : kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits as String: 1024,
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(der as CFData, attributes as CFDictionary, &error) else {
            let reason = error?.takeRetainedValue().localizedDescription ?? "unknown error"
            throw GameFailure(message: "Failed to load IC-Info RSA key: \(reason)")
        }
        return key
    }

    func decodeSession(_ ciphertext: Data, family: Int) throws -> Data {
        guard ciphertext.count == 128 else {
            throw GameFailure(message: "IC-Info account session must contain 128 encrypted bytes.")
        }
        let key = try makeKey(family: family, isPrivate: true)
        var error: Unmanaged<CFError>?
        guard let plain = SecKeyCreateDecryptedData(key, .rsaEncryptionOAEPSHA1, ciphertext as CFData, &error) as Data? else {
            let reason = error?.takeRetainedValue().localizedDescription ?? "unknown error"
            throw GameFailure(message: "Failed to decrypt IC-Info account session: \(reason)")
        }
        guard plain.count == 16 else {
            throw GameFailure(message: "IC-Info decoded account session must contain 16 bytes.")
        }
        return plain
    }

    func encodeSession(_ session: Data, family: Int) throws -> Data {
        guard session.count == 16 else {
            throw GameFailure(message: "IC-Info account session must contain 16 bytes.")
        }
        let key = try makeKey(family: family, isPrivate: false)
        var error: Unmanaged<CFError>?
        guard let cipher = SecKeyCreateEncryptedData(key, .rsaEncryptionOAEPSHA1, session as CFData, &error) as Data? else {
            let reason = error?.takeRetainedValue().localizedDescription ?? "unknown error"
            throw GameFailure(message: "Failed to encrypt IC-Info account session: \(reason)")
        }
        return cipher
    }
}

// Validated account and store projections (port of inspect_store in iPodDB/ic_info/records.py).
nonisolated struct ICInfoAccount: Equatable, Sendable {
    let record: ICInfoRecord
    let version: UInt32
    let session: Data
    let keys: [ICInfoRecord]
}

nonisolated struct ICInfoStore: Equatable, Sendable {
    let root: ICInfoRecord
    let group: ICInfoRecord
    let guid: Data
    let accounts: [ICInfoAccount]

    private static func readBigEndianUInt32(_ data: Data) -> UInt32 {
        let b = [UInt8](data)
        return (UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3])
    }

    private static func singletonField(_ parent: ICInfoRecord, tag: String) throws -> ICInfoRecord {
        let field = try parent.child(tag: tag)
        guard field.identifier == 1 else {
            throw GameFailure(message: "IC-Info singleton fields require identifier one.")
        }
        return field
    }

    static func keyKind(_ key: ICInfoRecord) throws -> Int {
        let kind = try singletonField(key, tag: "type")
        guard kind.children.isEmpty, kind.payload.count == 4 else {
            throw GameFailure(message: "IC-Info key type must be a four-byte leaf.")
        }
        return Int(readBigEndianUInt32(kind.payload))
    }

    static func inspect(root: ICInfoRecord, guid: Data) throws -> ICInfoStore {
        guard guid.count == 8, root.tag == Data("sean".utf8) else {
            throw GameFailure(message: "IC-Info requires an eight-byte GUID and a 'sean' root.")
        }
        let group = try root.child(tag: "grup")
        let identity = try singletonField(try group.child(tag: "head"), tag: "guid")
        guard identity.children.isEmpty, identity.payload == guid else {
            throw GameFailure(message: "IC-Info group GUID does not match the device.")
        }
        let userTag = Data("user".utf8)
        let keyTag = Data("key ".utf8)
        var accounts: [ICInfoAccount] = []
        var seenAccounts = Set<UInt32>()

        for user in group.children where user.tag == userTag {
            guard seenAccounts.insert(user.identifier).inserted else {
                throw GameFailure(message: "Duplicate IC-Info account selector.")
            }
            let versionRec = try singletonField(user, tag: "vers")
            let sessionRec = try singletonField(user, tag: "sess")
            guard versionRec.children.isEmpty, versionRec.payload.count == 4 else {
                throw GameFailure(message: "IC-Info account version must be a four-byte leaf.")
            }
            guard sessionRec.children.isEmpty, sessionRec.payload.count == 128 else {
                throw GameFailure(message: "IC-Info account session must be a 128-byte leaf.")
            }
            let keys = user.children.filter { $0.tag == keyTag }
            var seenKeys = Set<UInt32>()
            for key in keys {
                guard seenKeys.insert(key.identifier).inserted else {
                    throw GameFailure(message: "Duplicate IC-Info key selector within an account.")
                }
                let kind = try keyKind(key)
                let value = try singletonField(key, tag: "valu")
                guard value.children.isEmpty else {
                    throw GameFailure(message: "IC-Info key value must be a leaf.")
                }
                if [0, 1, 2].contains(kind) {
                    guard value.payload.count == 16 else {
                        throw GameFailure(message: "Known IC-Info key values must contain sixteen bytes.")
                    }
                    guard try singletonField(key, tag: "sign").children.isEmpty else {
                        throw GameFailure(message: "IC-Info key signature must be a leaf.")
                    }
                }
            }
            accounts.append(ICInfoAccount(
                record: user,
                version: readBigEndianUInt32(versionRec.payload),
                session: sessionRec.payload,
                keys: keys
            ))
        }
        return ICInfoStore(root: root, group: group, guid: guid, accounts: accounts)
    }
}

// Merge result and preservation-first merge (port of iPodDB/ic_info/merge.py).
nonisolated struct ICInfoTransferResult: Sendable {
    let data: Data
    let addedKeys: Int
    let replacedKeys: Int
    let unchangedKeys: Int
}

nonisolated enum ICInfoMerge {
    static func merge(destination: ICInfoStore, incoming: ICInfoStore) throws -> (store: ICInfoStore, added: Int, replaced: Int, unchanged: Int) {
        guard destination.guid == incoming.guid else {
            throw GameFailure(message: "Cannot merge IC-Info groups for different devices.")
        }
        let dest = try ICInfoStore.inspect(root: destination.root, guid: destination.guid)
        let inc = try ICInfoStore.inspect(root: incoming.root, guid: incoming.guid)
        let oldAccounts = Dictionary(uniqueKeysWithValues: dest.accounts.map { ($0.record.identifier, $0) })

        var replacements: [UInt32: ICInfoRecord] = [:]
        var additions: [ICInfoRecord] = []
        var added = 0
        var replacedCount = 0
        var unchanged = 0
        let keyTag = Data("key ".utf8)

        for account in inc.accounts {
            guard let old = oldAccounts[account.record.identifier] else {
                additions.append(account.record)
                added += account.keys.count
                continue
            }
            guard old.version == account.version, old.session == account.session else {
                throw GameFailure(message: "IC-Info merge requires reconciled account sessions and versions.")
            }
            let oldKeys = Dictionary(uniqueKeysWithValues: old.keys.map { ($0.identifier, $0) })
            var newKeys: [UInt32: ICInfoRecord] = [:]
            for key in account.keys {
                if let prev = oldKeys[key.identifier] {
                    let mergedKey = try replaceKeyValues(previous: prev, incoming: key)
                    newKeys[key.identifier] = mergedKey
                    if prev == mergedKey { unchanged += 1 } else { replacedCount += 1 }
                } else {
                    newKeys[key.identifier] = key
                    added += 1
                }
            }
            let updatedChildren = old.record.children.map { row in
                row.tag == keyTag ? (newKeys[row.identifier] ?? row) : row
            } + account.keys.filter { oldKeys[$0.identifier] == nil }
            replacements[account.record.identifier] = ICInfoRecord(
                tag: old.record.tag,
                identifier: old.record.identifier,
                reserved: old.record.reserved,
                payload: old.record.payload,
                children: updatedChildren
            )
        }

        let userTag = Data("user".utf8)
        let tailTag = Data("tail".utf8)
        var groupChildren: [ICInfoRecord] = []
        var inserted = false
        for row in dest.group.children {
            if row.tag == tailTag && !inserted {
                groupChildren.append(contentsOf: additions)
                inserted = true
            }
            groupChildren.append(row.tag == userTag ? (replacements[row.identifier] ?? row) : row)
        }
        if !inserted {
            groupChildren.append(contentsOf: additions)
        }
        let group = ICInfoRecord(
            tag: dest.group.tag,
            identifier: dest.group.identifier,
            reserved: dest.group.reserved,
            payload: dest.group.payload,
            children: groupChildren
        )
        let root = try dest.root.replacingChild(group)
        let merged = try ICInfoStore.inspect(root: root, guid: dest.guid)
        return (merged, added, replacedCount, unchanged)
    }

    private static func replaceKeyValues(previous: ICInfoRecord, incoming: ICInfoRecord) throws -> ICInfoRecord {
        let knownTags = [Data("valu".utf8), Data("type".utf8), Data("sign".utf8)]
        let knownSet = Set(knownTags)
        let replacements: [Data: ICInfoRecord] = [
            Data("valu".utf8): try incoming.child(tag: "valu"),
            Data("type".utf8): try incoming.child(tag: "type"),
            Data("sign".utf8): try incoming.child(tag: "sign"),
        ]
        var children = previous.children.map { replacements[$0.tag] ?? $0 }
        let present = Set(previous.children.map(\.tag))
        for tag in knownTags where !present.contains(tag) {
            if let rep = replacements[tag] { children.append(rep) }
        }
        for row in incoming.children where !knownSet.contains(row.tag) && !children.contains(row) {
            if children.contains(where: { $0.tag == row.tag && $0.identifier == row.identifier }) {
                throw GameFailure(message: "Conflicting unknown IC-Info key metadata.")
            }
            children.append(row)
        }
        return ICInfoRecord(
            tag: previous.tag,
            identifier: previous.identifier,
            reserved: previous.reserved,
            payload: previous.payload,
            children: children
        )
    }
}

// End-to-end Classic-source transfer and merge (port of iPodDB/ic_info/transfer.py).
nonisolated enum ICInfoTransfer {
    private static let classicFamilies: Set<Int> = [24, 33, 35, 38]

    static func prepareTransfer(
        source: Data,
        sourceGUID: Data,
        destinationGUID: Data,
        destinationFamily: Int,
        existing: Data? = nil,
        tables: ICInfoTables,
        sessions: ICInfoSessions
    ) throws -> ICInfoTransferResult {
        guard GameAuthorizationFamily.supportedFamilies.contains(destinationFamily) else {
            throw GameFailure(message: "Unsupported IC-Info destination updater family.")
        }
        guard sourceGUID.count == 8, destinationGUID.count == 8 else {
            throw GameFailure(message: "IC-Info device GUIDs must contain exactly eight bytes.")
        }
        let (srcVersion, srcBacking) = try ICInfoEnvelope.decode(source, guid: sourceGUID, tables: tables)
        guard srcVersion == 0x00060002 else {
            throw GameFailure(message: "The Classic source must use IC-Info version 0x00060002.")
        }
        let incoming = try ICInfoStore.inspect(root: ICInfoRecord.parse(srcBacking), guid: sourceGUID)

        var version = srcVersion
        var destination: ICInfoStore?
        var destinationBacking: Data?
        if let existing {
            let decoded = try ICInfoEnvelope.decode(existing, guid: destinationGUID, tables: tables)
            version = decoded.version
            destinationBacking = decoded.backing
            destination = try ICInfoStore.inspect(root: ICInfoRecord.parse(decoded.backing), guid: destinationGUID)
        }

        let prepared = try convertStore(
            incoming: incoming,
            destination: destination,
            guid: destinationGUID,
            family: destinationFamily,
            tables: tables,
            sessions: sessions
        )

        let merged: ICInfoStore
        let added: Int
        let replaced: Int
        let unchanged: Int
        if let destination {
            let res = try ICInfoMerge.merge(destination: destination, incoming: prepared)
            merged = res.store
            added = res.added
            replaced = res.replaced
            unchanged = res.unchanged
        } else {
            merged = prepared
            added = prepared.accounts.reduce(0) { $0 + $1.keys.count }
            replaced = 0
            unchanged = 0
        }

        let outputBacking = try merged.root.serialized()
        if let existing, let destinationBacking, outputBacking == destinationBacking {
            return ICInfoTransferResult(data: existing, addedKeys: added, replacedKeys: replaced, unchangedKeys: unchanged)
        }
        let output = try ICInfoEnvelope.encode(outputBacking, guid: destinationGUID, version: version, tables: tables)
        let (checkedVersion, checkedBacking) = try ICInfoEnvelope.decode(output, guid: destinationGUID, tables: tables)
        guard checkedVersion == version, checkedBacking == outputBacking else {
            throw GameFailure(message: "Prepared IC-Info failed its authentication round trip.")
        }
        _ = try ICInfoStore.inspect(root: ICInfoRecord.parse(checkedBacking), guid: destinationGUID)
        return ICInfoTransferResult(data: output, addedKeys: added, replacedKeys: replaced, unchangedKeys: unchanged)
    }

    private static func convertStore(
        incoming: ICInfoStore,
        destination: ICInfoStore?,
        guid: Data,
        family: Int,
        tables: ICInfoTables,
        sessions: ICInfoSessions
    ) throws -> ICInfoStore {
        let existingMap: [UInt32: ICInfoAccount] = destination.map {
            Dictionary(uniqueKeysWithValues: $0.accounts.map { ($0.record.identifier, $0) })
        } ?? [:]
        var converted: [UInt32: ICInfoRecord] = [:]
        for row in incoming.accounts {
            converted[row.record.identifier] = try convertAccount(
                incoming: row,
                destination: existingMap[row.record.identifier],
                sourceGUID: incoming.guid,
                guid: guid,
                family: family,
                tables: tables,
                sessions: sessions
            )
        }
        let userTag = Data("user".utf8)
        let newGroupChildren = incoming.group.children.map { row in
            row.tag == userTag ? (converted[row.identifier] ?? row) : row
        }
        var group = ICInfoRecord(
            tag: incoming.group.tag,
            identifier: incoming.group.identifier,
            reserved: incoming.group.reserved,
            payload: incoming.group.payload,
            children: newGroupChildren
        )
        let head = try group.child(tag: "head")
        let oldGUID = try head.child(tag: "guid")
        let newGUID = ICInfoRecord(tag: oldGUID.tag, identifier: oldGUID.identifier, reserved: oldGUID.reserved, payload: guid, children: [])
        group = try group.replacingChild(try head.replacingChild(newGUID))
        return try ICInfoStore.inspect(root: try incoming.root.replacingChild(group), guid: guid)
    }

    private static func convertAccount(
        incoming: ICInfoAccount,
        destination: ICInfoAccount?,
        sourceGUID: Data,
        guid: Data,
        family: Int,
        tables: ICInfoTables,
        sessions: ICInfoSessions
    ) throws -> ICInfoRecord {
        if let destination, destination.version != incoming.version {
            throw GameFailure(message: "Cannot merge incompatible IC-Info account versions.")
        }
        let sourceSession = try sessions.decodeSession(incoming.session, family: 33)
        let targetSession: Data
        let targetSessionRecord: ICInfoRecord
        if let destination {
            targetSession = try sessions.decodeSession(destination.session, family: family)
            targetSessionRecord = try destination.record.child(tag: "sess")
        } else {
            targetSession = sourceSession
            let oldSess = try incoming.record.child(tag: "sess")
            let payload = classicFamilies.contains(family)
                ? incoming.session
                : try sessions.encodeSession(sourceSession, family: family)
            targetSessionRecord = ICInfoRecord(
                tag: oldSess.tag,
                identifier: oldSess.identifier,
                reserved: oldSess.reserved,
                payload: payload,
                children: []
            )
        }

        var keys: [UInt32: ICInfoRecord] = [:]
        for key in incoming.keys {
            let kind = try ICInfoStore.keyKind(key)
            let valueRec = try key.child(tag: "valu")
            guard [0, 1, 2].contains(kind), valueRec.payload.count == 16 else {
                throw GameFailure(message: "Unsupported bundled IC-Info key kind or length.")
            }
            let signature = try key.child(tag: "sign")
            guard signature.children.isEmpty, signature.payload.isEmpty else {
                throw GameFailure(message: "Signed IC-Info key conversion is not supported.")
            }
            var rebound: Data
            if kind == 2 {
                rebound = valueRec.payload
            } else {
                rebound = try ICInfoBinding.rebindValue(
                    valueRec.payload,
                    session: sourceSession,
                    sourceGUID: sourceGUID,
                    destinationGUID: guid,
                    account: incoming.record.identifier,
                    key: key.identifier,
                    accountVersion: incoming.version,
                    kind: kind,
                    tables: tables
                )
            }
            if targetSession != sourceSession {
                guard (incoming.version & 0x100) != 0 else {
                    throw GameFailure(message: "Cannot reconcile an unprotected account session.")
                }
                let inner = try ICInfoAES.ecbDecrypt(rebound, key: sourceSession)
                rebound = try ICInfoAES.ecbEncrypt(inner, key: targetSession)
            }
            let newValueRec = ICInfoRecord(
                tag: valueRec.tag,
                identifier: valueRec.identifier,
                reserved: valueRec.reserved,
                payload: rebound,
                children: []
            )
            keys[key.identifier] = try key.replacingChild(newValueRec)
        }

        let keyTag = Data("key ".utf8)
        let newChildren = incoming.record.children.map { row in
            row.tag == keyTag ? (keys[row.identifier] ?? row) : row
        }
        let user = ICInfoRecord(
            tag: incoming.record.tag,
            identifier: incoming.record.identifier,
            reserved: incoming.record.reserved,
            payload: incoming.record.payload,
            children: newChildren
        )
        return try user.replacingChild(targetSessionRecord)
    }
}
