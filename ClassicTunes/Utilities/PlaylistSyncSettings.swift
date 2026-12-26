import Foundation

// Which of the Mac's playlists are copied to one iPod. Every playlist is copied unless the user
// excluded it, so an iPod set up before this setting existed keeps receiving all of them.
//
// Kept per iPod because the same Mac playlist can be wanted on one device and not on another, and
// keyed by the volume name like the other per-device settings.
enum PlaylistSyncSettings {
    private static func key(_ volumeName: String) -> String { "excludedPlaylists.\(volumeName)" }

    static func excluded(for volumeName: String, defaults: UserDefaults = .standard) -> Set<UUID> {
        let strings = defaults.stringArray(forKey: key(volumeName)) ?? []
        return Set(strings.compactMap(UUID.init(uuidString:)))
    }

    static func setExcluded(_ ids: Set<UUID>, for volumeName: String, defaults: UserDefaults = .standard) {
        defaults.set(ids.map(\.uuidString).sorted(), forKey: key(volumeName))
    }

    static func syncable(_ playlists: [Playlist], excluded: Set<UUID>) -> [Playlist] {
        playlists.filter { !excluded.contains($0.id) }
    }

    // Playlists are matched to the iPod's by name when syncing, so removing an iPod playlist has to
    // exclude every Mac playlist with that name or the next sync would copy it straight back.
    static func ids(named names: Set<String>, in playlists: [Playlist]) -> Set<UUID> {
        Set(playlists.filter { names.contains($0.name) }.map(\.id))
    }
}
