import SwiftUI

struct NewPlaylistSheet: View {
    
    @Binding var playlists: [Playlist]
    
    // Called with the finished playlist when the user creates a smart playlist instead.
    var onSaveSmart: (Playlist) -> Void
    
    @Environment(\.dismiss) private var dismiss
    
    @State private var playlistName = ""
    
    @State private var isSmart = false
    
    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $isSmart) {
                Text("newPlaylist.type.regular").tag(false)
                Text("newPlaylist.type.smart").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding([.top, .horizontal])
            .frame(width: isSmart ? 560 : 300)
            
            if isSmart {
                SmartPlaylistEditorSheet(onSave: onSaveSmart)
            } else {
                regularPlaylistForm
            }
        }
    }
    
    private var regularPlaylistForm: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("newPlaylist.title")
                .font(.title2)
                .bold()
            
            VStack(alignment: .leading, spacing: 5) {
                Text("newPlaylist.nameLabel")
                    .font(.headline)
                TextField("newPlaylist.namePlaceholder", text: $playlistName)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
            }
            
            HStack {
                Spacer()
                Button("newPlaylist.cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                
                Button("newPlaylist.create") {
                    createPlaylist()
                }
                .disabled(playlistName.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 300)
    }
    
    private func createPlaylist() {
        let newPlaylist = Playlist(name: playlistName, songs: [])
        playlists.append(newPlaylist)
        PlaylistStore.shared.save(playlists)
        dismiss()
    }
}
