import Foundation
import SwiftUI
import Combine

// Owns the user's custom playlists and persists them through `PlaylistStore`.
class PlaylistManager: ObservableObject {
    
    @Published var userPlaylists: [Playlist] = []

    init() {
        loadPlaylists()
    }

    func loadPlaylists() {
        let loaded = PlaylistStore.shared.load()
        userPlaylists = loaded.filter { !$0.isSystem }
    }

    func savePlaylists() {
        PlaylistStore.shared.save(userPlaylists.filter { !$0.isSystem })
    }

    // Saves immediately. Does nothing if the song is already in the playlist.
    func addSong(_ song: Song, to playlist: Playlist) {
        guard var target = userPlaylists.first(where: { $0.id == playlist.id }), !target.isSmart else { return }
        guard !target.songs.contains(where: { $0.id == song.id }) else { return }
        target.songs.append(song)
        if let index = userPlaylists.firstIndex(where: { $0.id == playlist.id }) {
            userPlaylists[index] = target
            savePlaylists()
        }
    }

    func createPlaylist(named name: String) {
        let newPlaylist = Playlist(name: name, songs: [])
        userPlaylists.append(newPlaylist)
        savePlaylists()
    }

    func deletePlaylist(_ playlist: Playlist) {
        userPlaylists.removeAll { $0.id == playlist.id }
        savePlaylists()
    }
}
