import SwiftUI

// Picks an existing playlist to add a song to; playlists that already contain it show a checkmark.
struct PlaylistSelectionView: View {
    let song: Song
    let onAddToPlaylist: (Playlist) -> Void
    @Environment(\.presentationMode) var presentationMode
    @EnvironmentObject var playlistManager: PlaylistManager

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("playlistSelection.title")
                .font(.headline)
                .padding(.top)

            Text(String(format: NSLocalizedString("playlistSelection.message", comment: "message"), song.title))
                .font(.subheadline)
                .foregroundColor(.secondary)

            if playlistManager.userPlaylists.filter({ !$0.isSmart }).isEmpty {
                // No playlists exist yet — show an empty-state message.
                Text(String(format: NSLocalizedString("playlistSelection.message", comment: "message"), song.title))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding()
            } else {
                List(playlistManager.userPlaylists.filter { !$0.isSmart }) { playlist in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(playlist.displayName)
                                .font(.body)

                            Text(String(format: NSLocalizedString("playlistSelection.songCount", comment: "songCount"), playlist.songs.count))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        if playlist.songs.contains(where: { $0.id == song.id }) {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                        }
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .accessibilityAddTraits(.isButton)
                    .onTapGesture {
                        onAddToPlaylist(playlist)
                        presentationMode.wrappedValue.dismiss()
                    }
                }
            }

            HStack {
                Spacer()
                Button("playlistSelection.cancel") {
                    presentationMode.wrappedValue.dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding()
        .frame(minWidth: 300, minHeight: 300)
    }
}
