import Foundation

// A click wheel game: a folder holding a Manifest.plist whose GUID names it on the iPod.
nonisolated struct IPodGame: Identifiable, Hashable {
    let directory: String
    let title: String
    let version: String
    let identifier: String
    let url: URL

    var id: String { "\(directory)|\(identifier)" }
    var artworkURL: URL { url.appendingPathComponent("iTunesArtwork") }
    // The collection keeps games that only run on the iPod Video in their own group folder.
    var isVideoOnly: Bool { url.path.contains("iPod Videos (5G and 5.5G only)") }
}

nonisolated struct GameFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// Click wheel games live as plain folders, not iTunesDB entries, so no database or signing work is involved.
nonisolated enum GameStore {
    static let gamesFolder = "iPod_Control/Games_RO"
    // Saved progress and high scores, keyed by the game's GUID.
    static let dataFolders = ["iPod_Control/GameData_RW", "iPod_Control/GameStats_WO"]

    private static let maxManifestBytes = 1_048_576
    // "<collection>/<group>/iPod_Control/Games_RO/<game>" is the deepest layout.
    private static let maxSearchDepth = 5

    static func readManifest(in folder: URL) -> IPodGame? {
        let manifest = folder.appendingPathComponent("Manifest.plist")
        guard let data = try? Data(contentsOf: manifest), data.count <= maxManifestBytes,
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let title = (plist["Name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let version = (plist["Version"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let guid = (plist["GUID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty, !guid.isEmpty, isSingleComponent(guid)
        else { return nil }
        return IPodGame(directory: folder.lastPathComponent, title: title, version: version, identifier: guid, url: folder)
    }

    static func installed(base: URL) -> [IPodGame] {
        let root = base.appendingPathComponent(gamesFolder, isDirectory: true)
        return sorted(subdirectories(of: root).compactMap(readManifest))
    }

    // Any folder with a manifest counts as a game, whatever the nesting.
    static func available(in source: URL) -> [IPodGame] {
        var found: [IPodGame] = []
        func walk(_ folder: URL, depth: Int) {
            if let game = readManifest(in: folder) {
                found.append(game)
                return
            }
            guard depth < maxSearchDepth else { return }
            for child in subdirectories(of: folder) { walk(child, depth: depth + 1) }
        }
        walk(source, depth: 0)
        var seen = Set<String>()
        return sorted(found.filter { seen.insert($0.identifier.lowercased()).inserted })
    }

    // Games only launch with an IC-Info.sidb authorization file on the iPod.
    static func hasAuthorization(base: URL) -> Bool {
        GameAuthorization.hasAuthorization(base: base)
    }

    static func freeBytes(base: URL) -> Int64? {
        (try? base.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity.map(Int64.init)
    }

    // Games, their saved progress and high scores, for the capacity bar.
    static func totalBytes(base: URL) -> Int64 {
        let fm = FileManager.default
        return ([gamesFolder] + dataFolders).reduce(Int64(0)) { total, folder in
            let root = base.appendingPathComponent(folder, isDirectory: true)
            let paths = (try? fm.subpathsOfDirectory(atPath: root.path)) ?? []
            return total + paths.reduce(Int64(0)) { sum, path in
                let attributes = try? fm.attributesOfItem(atPath: root.appendingPathComponent(path).path)
                return sum + ((attributes?[.size] as? NSNumber)?.int64Value ?? 0)
            }
        }
    }

    static func size(of game: IPodGame) -> Int64 {
        let fm = FileManager.default
        let paths = (try? fm.subpathsOfDirectory(atPath: game.url.path)) ?? []
        return paths.reduce(0) { total, path in
            let attributes = try? fm.attributesOfItem(atPath: game.url.appendingPathComponent(path).path)
            return total + ((attributes?[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }

    // The manifest is copied last so an interrupted copy never looks like a complete game.
    static func install(
        _ games: [IPodGame],
        to base: URL,
        authorizationSource: URL? = nil,
        sourceGUIDHex: String? = nil,
        destinationGUID: Data? = nil,
        destinationFamily: Int? = nil,
        progress: @Sendable (Int) -> Void
    ) throws {
        let fm = FileManager.default
        let root = base.appendingPathComponent(gamesFolder, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for folder in dataFolders {
            try fm.createDirectory(at: base.appendingPathComponent(folder, isDirectory: true), withIntermediateDirectories: true)
        }

        var taken = Set<String>()
        for game in installed(base: base) {
            taken.insert(game.identifier.lowercased())
            taken.insert(game.directory.lowercased())
        }
        for game in games where taken.contains(game.identifier.lowercased()) {
            throw GameFailure(message: String(localized: "\(game.title) is already on this iPod."))
        }

        let needed = games.reduce(Int64(0)) { $0 + size(of: $1) }
        let free = (try? base.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
        if let free, needed > free {
            throw GameFailure(message: String(localized: "These games need \(ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)) but the iPod has \(ByteCountFormatter.string(fromByteCount: free, countStyle: .file)) free."))
        }

        for (index, game) in games.enumerated() {
            let destination = root.appendingPathComponent(game.identifier, isDirectory: true)
            guard !fm.fileExists(atPath: destination.path) else {
                throw GameFailure(message: String(localized: "The folder for \(game.title) already exists on this iPod."))
            }
            do {
                try copy(game, to: destination)
            } catch {
                try? fm.removeItem(at: destination)
                throw error
            }
            progress(index + 1)
        }

        if let authorizationSource, !hasAuthorization(base: base) {
            if let sourceGUIDHex, let destinationGUID, let destinationFamily {
                _ = try GameAuthorization.authorizeIPod(
                    from: authorizationSource,
                    sourceGUIDHex: sourceGUIDHex,
                    to: base,
                    destinationGUID: destinationGUID,
                    destinationFamily: destinationFamily
                )
            } else {
                try GameAuthorization.installAuthorization(from: authorizationSource, to: base)
            }
        }
    }

    // The manifest is removed first so the iPod's firmware stops showing the game immediately,
    // even when the remaining file cleanup is interrupted by an eject or crash.
    static func uninstall(_ game: IPodGame, from base: URL) throws {
        guard isSingleComponent(game.directory), isSingleComponent(game.identifier) else {
            throw GameFailure(message: String(localized: "\(game.title) has an invalid folder name."))
        }
        let fm = FileManager.default
        let gameDir = base.appendingPathComponent(gamesFolder).appendingPathComponent(game.directory)
        let manifest = gameDir.appendingPathComponent("Manifest.plist")
        if fm.fileExists(atPath: manifest.path) { try fm.removeItem(at: manifest) }
        try fm.removeItem(at: gameDir)
        for folder in dataFolders {
            let data = base.appendingPathComponent(folder).appendingPathComponent(game.identifier)
            if fm.fileExists(atPath: data.path) { try fm.removeItem(at: data) }
        }
    }

    static func uninstall(_ games: [IPodGame], from base: URL, progress: @Sendable (Int) -> Void) throws {
        for (index, game) in games.enumerated() {
            try uninstall(game, from: base)
            progress(index + 1)
        }
    }

    private static func copy(_ game: IPodGame, to destination: URL) throws {
        let source = game.url
        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        let relatives = try fm.subpathsOfDirectory(atPath: source.path)
            .filter { path in !path.split(separator: "/").contains { $0.hasPrefix(".") } }
        for relative in relatives where relative != "Manifest.plist" {
            let from = source.appendingPathComponent(relative)
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: from.path, isDirectory: &isDirectory) else { continue }
            let to = destination.appendingPathComponent(relative)
            if isDirectory.boolValue {
                try fm.createDirectory(at: to, withIntermediateDirectories: true)
            } else {
                try fm.copyItem(at: from, to: to)
            }
        }
        try fm.copyItem(at: source.appendingPathComponent("Manifest.plist"),
                        to: destination.appendingPathComponent("Manifest.plist"))

        // A copy that returns without error can still leave files missing when the iPod is ejected mid-write.
        for relative in relatives where !fm.fileExists(atPath: destination.appendingPathComponent(relative).path) {
            throw GameFailure(message: String(localized: "The copy of \(game.title) is incomplete."))
        }
    }

    private static func subdirectories(of folder: URL) -> [URL] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return entries.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
    }

    private static func sorted(_ games: [IPodGame]) -> [IPodGame] {
        games.sorted { ($0.title.lowercased(), $0.directory) < ($1.title.lowercased(), $1.directory) }
    }

    // Names come from files on the iPod or a downloaded collection and end up in paths.
    private static func isSingleComponent(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }
}
