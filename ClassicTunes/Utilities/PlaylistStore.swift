import Foundation

// Reads and writes the playlists file, keeping one backup and importing playlists from earlier UserDefaults storage.
final class PlaylistStore {

    static let shared = PlaylistStore()

    private let fileName = "userPlaylists.v1.json"

    // Where playlists were stored before the JSON file; read once by `migrateIfNeeded`.
    private let userDefaultsKeys = ["userPlaylists.v1", "playlists"]

    // Overrides where the playlists file lives (used by tests); `nil` means Application Support.
    private let directoryOverride: URL?

    init(directory: URL? = nil) {
        self.directoryOverride = directory
    }

    private func playlistsFileURL() -> URL? {
        do {
            let fm = FileManager.default
            let dir: URL
            if let directoryOverride {
                dir = directoryOverride
            } else {
                let appSupport = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                let bundleID = Bundle.main.bundleIdentifier ?? "ClassicTunes"
                dir = appSupport.appendingPathComponent(bundleID, isDirectory: true)
            }
            if !fm.fileExists(atPath: dir.path) {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            return dir.appendingPathComponent(fileName)
        } catch {
            print("PlaylistStore: Failed to get Application Support directory: \(error)")
            return nil
        }
    }

    // The single backup copy kept beside the playlists file, refreshed before every save.
    private func backupFileURL(for fileURL: URL) -> URL {
        fileURL.appendingPathExtension("bak")
    }

    // An existing file that can't be decoded is set aside (so the next save can't overwrite it) and the
    // backup is tried instead; it is never treated as "no playlists".
    func load() -> [Playlist] {
        migrateIfNeeded()
        guard let fileURL = playlistsFileURL() else { return [] }

        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }

        do {
            return try decodePlaylists(at: fileURL)
        } catch {
            print("PlaylistStore: Failed to load playlists from disk: \(error)")
            quarantine(fileURL)
        }

        // The main file was unreadable; fall back to the last good copy.
        let backupURL = backupFileURL(for: fileURL)
        if FileManager.default.fileExists(atPath: backupURL.path) {
            do {
                let recovered = try decodePlaylists(at: backupURL)
                print("PlaylistStore: Recovered \(recovered.count) playlists from backup")
                return recovered
            } catch {
                print("PlaylistStore: Backup is unreadable too: \(error)")
            }
        }
        return []
    }

    func save(_ playlists: [Playlist]) {
        guard let fileURL = playlistsFileURL() else { return }
        do {
            let encoder = JSONEncoder()
            let data = try encoder.encode(playlists)

            // A bad write (or a bug) stays recoverable from the previous version.
            let fm = FileManager.default
            if fm.fileExists(atPath: fileURL.path) {
                let backupURL = backupFileURL(for: fileURL)
                try? fm.removeItem(at: backupURL)
                try? fm.copyItem(at: fileURL, to: backupURL)
            }

            try data.write(to: fileURL, options: [.atomic])
            let defaults = UserDefaults.standard
            for key in userDefaultsKeys {
                if defaults.object(forKey: key) != nil {
                    defaults.removeObject(forKey: key)
                }
            }
        } catch {
            print("PlaylistStore: Failed to save playlists to disk: \(error)")
        }
    }

    // Songs saved with random per-scan IDs no longer match the library or play history; recomputing
    // each ID from the song's path re-links them.
    private func decodePlaylists(at url: URL) throws -> [Playlist] {
        let data = try Data(contentsOf: url)
        var playlists = try JSONDecoder().decode([Playlist].self, from: data)
        for index in playlists.indices {
            playlists[index].songs = playlists[index].songs.map { $0.withStableID() }
        }
        return playlists
    }

    // Renames an unreadable playlists file out of the way instead of letting a later save replace it.
    private func quarantine(_ fileURL: URL) {
        let stamp = Int(Date().timeIntervalSince1970)
        let target = fileURL.deletingLastPathComponent()
            .appendingPathComponent("userPlaylists.v1.unreadable-\(stamp).json")
        do {
            try FileManager.default.moveItem(at: fileURL, to: target)
            print("PlaylistStore: Moved unreadable playlists file to \(target.path)")
        } catch {
            print("PlaylistStore: Could not set aside unreadable playlists file: \(error)")
        }
    }

    private func migrateIfNeeded() {
        guard let fileURL = playlistsFileURL() else { return }
        let fm = FileManager.default
        if fm.fileExists(atPath: fileURL.path) { return }

        let defaults = UserDefaults.standard
        for key in userDefaultsKeys {
            if let data = defaults.data(forKey: key) {
                do {
                    let decoder = JSONDecoder()
                    _ = try decoder.decode([Playlist].self, from: data)
                    try data.write(to: fileURL, options: [.atomic])
                    defaults.removeObject(forKey: key)
                    print("PlaylistStore: Migrated playlists from UserDefaults key '\(key)' to \(fileURL.path)")
                    return
                } catch {
                    print("PlaylistStore: Migration decode failed for key '\(key)': \(error)")
                    continue
                }
            }
        }
    }
}
