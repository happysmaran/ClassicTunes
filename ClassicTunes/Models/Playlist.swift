import Foundation

// A user, smart or system playlist.
struct Playlist: Identifiable, Codable {
    
    let id: UUID
    
    var name: String
    
    var songs: [Song]
    
    // System playlists cannot be deleted.
    var isSystem: Bool = false
    
    // Nil for regular playlists. Smart playlists store rules, not songs; `songs` is derived via `resolved(against:)`.
    var smartRules: SmartPlaylistRules? = nil
    
    // System playlists use English names as stable identifiers; this is the localized label.
    var displayName: String {
        guard isSystem else { return name }
        let keys = ["Recently Played": "recentlyPlayed", "Top 25 Most Played": "top25",
                    "Recently Added": "recentlyAdded", "Classical Music": "classicalMusic", "90s Music": "nineties"]
        guard let key = keys[name] else { return name }
        return NSLocalizedString("playlist.system.\(key)", comment: "")
    }

    init(id: UUID = UUID(), name: String, songs: [Song], isSystem: Bool = false, smartRules: SmartPlaylistRules? = nil) {
        self.id = id
        self.name = name
        self.songs = songs
        self.isSystem = isSystem
        self.smartRules = smartRules
    }
}
