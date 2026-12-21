import Foundation
import Testing
@testable import ClassicTunes

// Writes a game folder the way the preserved collection lays one out.
@discardableResult
private func writeGame(
    in parent: URL, folder: String? = nil, guid: String, title: String, version: String = "1.0",
    files: [String: String] = ["Executables/game.bin": "binary", "iTunesArtwork": "cover"],
    includeManifest: Bool = true
) throws -> URL {
    let directory = parent.appendingPathComponent(folder ?? guid, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    for (path, text) in files {
        let url = directory.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    if includeManifest {
        let manifest: [String: Any] = ["Name": title, "Version": version, "GUID": guid]
        let data = try PropertyListSerialization.data(fromPropertyList: manifest, format: .xml, options: 0)
        try data.write(to: directory.appendingPathComponent("Manifest.plist"))
    }
    return directory
}

private func gamesRoot(_ base: URL) -> URL {
    base.appendingPathComponent(GameStore.gamesFolder, isDirectory: true)
}

struct GameStoreTests {
    @Test func readsTitleVersionAndGUIDFromTheManifest() throws {
        let scratch = try makeScratchDirectory("Games")
        let folder = try writeGame(in: scratch, guid: "14020", title: "PAC-MAN", version: "1.1")
        let game = try #require(GameStore.readManifest(in: folder))
        #expect(game.title == "PAC-MAN")
        #expect(game.version == "1.1")
        #expect(game.identifier == "14020")
        #expect(game.directory == "14020")
    }

    @Test func foldersWithoutAManifestAreNotGames() throws {
        let scratch = try makeScratchDirectory("Games")
        let folder = try writeGame(in: scratch, guid: "22020", title: "Asphalt", includeManifest: false)
        #expect(GameStore.readManifest(in: folder) == nil)
    }

    // The GUID becomes a folder name on the iPod, so one that could escape Games_RO is rejected.
    @Test func manifestsWithPathLikeGUIDsAreRejected() throws {
        let scratch = try makeScratchDirectory("Games")
        let folder = try writeGame(in: scratch, folder: "evil", guid: "../escape", title: "Evil")
        #expect(GameStore.readManifest(in: folder) == nil)
    }

    @Test func installedGamesAreSortedByTitleAndSkipIncompleteFolders() throws {
        let base = try makeScratchDirectory("iPod")
        let root = gamesRoot(base)
        try writeGame(in: root, guid: "66686", title: "Tetris")
        try writeGame(in: root, guid: "14020", title: "PAC-MAN")
        try writeGame(in: root, guid: "22020", title: "Asphalt", includeManifest: false)
        #expect(GameStore.installed(base: base).map(\.title) == ["PAC-MAN", "Tetris"])
    }

    @Test func availableGamesAreFoundInNestedGroupFolders() throws {
        let source = try makeScratchDirectory("Collection")
        let all = source.appendingPathComponent("All iPods/iPod_Control/Games_RO", isDirectory: true)
        let videoOnly = source.appendingPathComponent("iPod Videos (5G and 5.5G only)/iPod_Control/Games_RO", isDirectory: true)
        try writeGame(in: all, guid: "14020", title: "PAC-MAN")
        try writeGame(in: videoOnly, guid: "30000", title: "Video Game")
        let found = GameStore.available(in: source)
        #expect(found.map(\.title) == ["PAC-MAN", "Video Game"])
        #expect(found.first { $0.identifier == "14020" }?.isVideoOnly == false)
        #expect(found.first { $0.identifier == "30000" }?.isVideoOnly == true)
    }

    @Test func availableGamesListEachIdentifierOnce() throws {
        let source = try makeScratchDirectory("Collection")
        try writeGame(in: source.appendingPathComponent("a"), guid: "14020", title: "PAC-MAN")
        try writeGame(in: source.appendingPathComponent("b"), guid: "14020", title: "PAC-MAN")
        #expect(GameStore.available(in: source).count == 1)
    }

    @Test func installCopiesAGameAndCreatesTheDataFolders() throws {
        let source = try makeScratchDirectory("Collection")
        let base = try makeScratchDirectory("iPod")
        try writeGame(in: source, guid: "14020", title: "PAC-MAN", files: ["Executables/game.bin": "binary", "audio/a.m4a": "sound"])
        let games = GameStore.available(in: source)

        try GameStore.install(games, to: base) { _ in }

        let installed = gamesRoot(base).appendingPathComponent("14020")
        #expect(try String(contentsOf: installed.appendingPathComponent("Executables/game.bin"), encoding: .utf8) == "binary")
        #expect(FileManager.default.fileExists(atPath: installed.appendingPathComponent("audio/a.m4a").path))
        #expect(GameStore.installed(base: base).map(\.identifier) == ["14020"])
        for folder in GameStore.dataFolders {
            #expect(FileManager.default.fileExists(atPath: base.appendingPathComponent(folder).path))
        }
    }

    @Test func installSkipsHiddenFiles() throws {
        let source = try makeScratchDirectory("Collection")
        let base = try makeScratchDirectory("iPod")
        try writeGame(in: source, guid: "14020", title: "PAC-MAN", files: ["game.bin": "binary", ".DS_Store": "junk", "._game.bin": "junk"])
        try GameStore.install(GameStore.available(in: source), to: base) { _ in }
        let installed = gamesRoot(base).appendingPathComponent("14020")
        #expect(FileManager.default.fileExists(atPath: installed.appendingPathComponent("game.bin").path))
        #expect(!FileManager.default.fileExists(atPath: installed.appendingPathComponent(".DS_Store").path))
        #expect(!FileManager.default.fileExists(atPath: installed.appendingPathComponent("._game.bin").path))
    }

    @Test func installReportsProgressPerGame() throws {
        let source = try makeScratchDirectory("Collection")
        let base = try makeScratchDirectory("iPod")
        try writeGame(in: source, guid: "1", title: "A")
        try writeGame(in: source, guid: "2", title: "B")
        let reported = ProgressLog()
        try GameStore.install(GameStore.available(in: source), to: base) { reported.append($0) }
        #expect(reported.values == [1, 2])
    }

    @Test func installRefusesAGameAlreadyOnTheIPodAndKeepsIt() throws {
        let source = try makeScratchDirectory("Collection")
        let base = try makeScratchDirectory("iPod")
        try writeGame(in: gamesRoot(base), guid: "14020", title: "PAC-MAN", files: ["game.bin": "original"])
        try writeGame(in: source, guid: "14020", title: "PAC-MAN", files: ["game.bin": "replacement"])

        #expect(throws: GameFailure.self) {
            try GameStore.install(GameStore.available(in: source), to: base) { _ in }
        }
        let kept = gamesRoot(base).appendingPathComponent("14020/game.bin")
        #expect(try String(contentsOf: kept, encoding: .utf8) == "original")
    }

    // A half-copied folder from an interrupted install must not be overwritten silently either.
    @Test func installRefusesAnOccupiedDestinationFolder() throws {
        let source = try makeScratchDirectory("Collection")
        let base = try makeScratchDirectory("iPod")
        try writeGame(in: gamesRoot(base), guid: "22020", title: "Asphalt", includeManifest: false)
        try writeGame(in: source, guid: "22020", title: "Asphalt")
        #expect(throws: GameFailure.self) {
            try GameStore.install(GameStore.available(in: source), to: base) { _ in }
        }
    }

    @Test func uninstallRemovesTheGameItsSavedDataAndNothingElse() throws {
        let base = try makeScratchDirectory("iPod")
        try writeGame(in: gamesRoot(base), guid: "14020", title: "PAC-MAN")
        try writeGame(in: gamesRoot(base), guid: "66686", title: "Tetris")
        for folder in GameStore.dataFolders {
            for guid in ["14020", "66686"] {
                let directory = base.appendingPathComponent(folder).appendingPathComponent(guid)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try Data("save".utf8).write(to: directory.appendingPathComponent("data"))
            }
        }
        let pacman = try #require(GameStore.installed(base: base).first { $0.identifier == "14020" })

        try GameStore.uninstall(pacman, from: base)

        #expect(GameStore.installed(base: base).map(\.identifier) == ["66686"])
        for folder in GameStore.dataFolders {
            #expect(!FileManager.default.fileExists(atPath: base.appendingPathComponent(folder).appendingPathComponent("14020").path))
            #expect(FileManager.default.fileExists(atPath: base.appendingPathComponent(folder).appendingPathComponent("66686").path))
        }
    }

    @Test func uninstallRejectsFolderNamesThatEscapeTheGamesFolder() throws {
        let base = try makeScratchDirectory("iPod")
        let outside = try writeGame(in: base, guid: "keep", title: "Keep")
        let hostile = IPodGame(directory: "../keep", title: "x", version: "1", identifier: "x", url: outside)
        #expect(throws: GameFailure.self) { try GameStore.uninstall(hostile, from: base) }
        #expect(FileManager.default.fileExists(atPath: outside.path))
    }

    @Test func batchUninstallReportsProgressPerGame() throws {
        let base = try makeScratchDirectory("iPod")
        try writeGame(in: gamesRoot(base), guid: "1", title: "A")
        try writeGame(in: gamesRoot(base), guid: "2", title: "B")
        try writeGame(in: gamesRoot(base), guid: "3", title: "C")
        let all = GameStore.installed(base: base)
        let reported = ProgressLog()
        try GameStore.uninstall(Array(all.prefix(2)), from: base) { reported.append($0) }
        #expect(reported.values == [1, 2])
        #expect(GameStore.installed(base: base).count == 1)
    }

    // An interrupted install leaves a folder without a manifest; removing it must still work so the user can retry.
    @Test func uninstallCleansUpAFolderWithoutAManifest() throws {
        let base = try makeScratchDirectory("iPod")
        let folder = try writeGame(in: gamesRoot(base), guid: "22020", title: "Asphalt", includeManifest: false)
        let partial = IPodGame(directory: "22020", title: "Asphalt", version: "1", identifier: "22020", url: folder)
        try GameStore.uninstall(partial, from: base)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func installedCopyHasEveryFileOfTheSource() throws {
        let source = try makeScratchDirectory("Collection")
        let base = try makeScratchDirectory("iPod")
        let files = ["a/1.bin": "1", "a/b/2.bin": "2", "3.bin": "3", "iTunesArtwork": "art"]
        try writeGame(in: source, guid: "14020", title: "PAC-MAN", files: files)
        try GameStore.install(GameStore.available(in: source), to: base) { _ in }
        let installed = gamesRoot(base).appendingPathComponent("14020")
        for path in files.keys + ["Manifest.plist"] {
            #expect(FileManager.default.fileExists(atPath: installed.appendingPathComponent(path).path))
        }
    }

    @Test func authorizationIsDetectedByItsFile() throws {
        let base = try makeScratchDirectory("iPod")
        #expect(!GameStore.hasAuthorization(base: base))
        let directory = base.appendingPathComponent("iPod_Control/iTunes", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: directory.appendingPathComponent("IC-Info.sidb"))
        #expect(GameStore.hasAuthorization(base: base))
    }

    @Test func totalBytesCoversGamesAndTheirSavedData() throws {
        let base = try makeScratchDirectory("iPod")
        try writeGame(in: gamesRoot(base), guid: "14020", title: "PAC-MAN", files: ["game.bin": String(repeating: "a", count: 1000)])
        let saved = base.appendingPathComponent("iPod_Control/GameData_RW/14020", isDirectory: true)
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: true)
        try Data(count: 500).write(to: saved.appendingPathComponent("data"))
        #expect(GameStore.totalBytes(base: base) >= 1500)
        #expect(GameStore.totalBytes(base: try makeScratchDirectory("Empty")) == 0)
    }

    @Test func authorizationGUIDParsingAndFamilyMapping() {
        #expect(GameAuthorization.parseGUID("000A2700138A422D")?.count == 8)
        #expect(GameAuthorization.parseGUID("0x000A2700138A422D")?.count == 8)
        #expect(GameAuthorization.parseGUID("invalid") == nil)
        #expect(GameAuthorizationFamily.forUSBProductID(0x1209) == 13)
        #expect(GameAuthorizationFamily.forUSBProductID(0x1261) == 33)
        #expect(GameAuthorizationFamily.forUSBProductID(0x1262) == 26)
        #expect(GameAuthorizationFamily.forUSBProductID(0x1263) == 31)
        #expect(GameAuthorizationFamily.forUSBProductID(0x1265) == 34)
        #expect(GameAuthorizationFamily.forUSBProductID(0x1300) == nil)
    }

    @Test func installWritesAuthorizationSourceWhenMissing() throws {
        let source = try makeScratchDirectory("Collection")
        let base = try makeScratchDirectory("iPod")
        let authSource = try makeScratchDirectory("Auth").appendingPathComponent("IC-Info.sidb")
        try Data("auth-bytes".utf8).write(to: authSource)
        try writeGame(in: source, guid: "14020", title: "PAC-MAN")

        try GameStore.install(GameStore.available(in: source), to: base, authorizationSource: authSource) { _ in }

        #expect(GameStore.hasAuthorization(base: base))
        let installedAuth = GameAuthorization.authorizationURL(base: base)
        #expect(try Data(contentsOf: installedAuth) == Data("auth-bytes".utf8))
    }

    @Test func icInfoRecordRoundTripsLosslessly() throws {
        let guid = try #require(GameAuthorization.parseGUID("000A2700138A422D"))
        let guidRecord = ICInfoRecord(tag: Data("guid".utf8), identifier: 1, reserved: 0, payload: guid, children: [])
        let head = ICInfoRecord(tag: Data("head".utf8), identifier: 0, reserved: 0, payload: Data(), children: [guidRecord])
        let group = ICInfoRecord(tag: Data("grup".utf8), identifier: 0, reserved: 0, payload: Data(), children: [head])
        let root = ICInfoRecord(tag: Data("sean".utf8), identifier: 0, reserved: 0, payload: Data(), children: [group])

        let encoded = try root.serialized()
        let decoded = try ICInfoRecord.parse(encoded)
        #expect(decoded == root)
        #expect(try decoded.child(tag: "grup").child(tag: "head").child(tag: "guid").payload == guid)
    }

    @Test func icInfoEnvelopeAndSessionRoundTrip() throws {
        let tables = try ICInfoTables.loadFromBundle()
        let sessions = try ICInfoSessions.loadFromBundle()
        let guid = try #require(GameAuthorization.parseGUID("000A2700138A422D"))

        let guidRecord = ICInfoRecord(tag: Data("guid".utf8), identifier: 1, reserved: 0, payload: guid, children: [])
        let head = ICInfoRecord(tag: Data("head".utf8), identifier: 0, reserved: 0, payload: Data(), children: [guidRecord])
        let group = ICInfoRecord(tag: Data("grup".utf8), identifier: 0, reserved: 0, payload: Data(), children: [head])
        let root = ICInfoRecord(tag: Data("sean".utf8), identifier: 0, reserved: 0, payload: Data(), children: [group])
        let backing = try root.serialized()

        let envelope = try ICInfoEnvelope.encode(backing, guid: guid, version: 0x00060002, tables: tables)
        let (version, decodedBacking) = try ICInfoEnvelope.decode(envelope, guid: guid, tables: tables)
        #expect(version == 0x00060002)
        #expect(decodedBacking == backing)

        let session = Data(0..<16)
        for family in [13, 24, 26, 34] {
            let wrapped = try sessions.encodeSession(session, family: family)
            let unwrapped = try sessions.decodeSession(wrapped, family: family)
            #expect(unwrapped == session)
        }
    }
}

// The progress callback is @Sendable, so the log guards its storage.
private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Int] = []
    var values: [Int] { lock.lock(); defer { lock.unlock() }; return storage }
    func append(_ value: Int) { lock.lock(); storage.append(value); lock.unlock() }
}
