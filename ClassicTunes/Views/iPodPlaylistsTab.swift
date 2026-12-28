import SwiftUI

// The Playlists tab of the device page: what the iPod holds, and which of the Mac's playlists are
// copied to it. Removing a playlist here deletes only the list; its songs stay on the iPod.
struct iPodPlaylistsTab: View {
    let device: iPodDevice
    @ObservedObject var syncEngine: iPodSyncEngine
    let devicePlaylists: [ClassicDevicePlaylist]
    let macPlaylists: [Playlist]
    @Binding var excluded: Set<UUID>
    // Re-reads the iPod after a change so the list shows what it holds.
    let onChanged: () -> Void

    @State private var selection: Set<UInt64> = []
    @State private var showRemoveConfirm = false
    @State private var errorMessage: String?

    private var busy: Bool { syncEngine.progress.isActive }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(String(localized: "common.onThisIpod", defaultValue: "On this iPod")).font(.headline)
                Spacer()
                Button(String(localized: "common.removeEllipsis", defaultValue: "Remove…")) { showRemoveConfirm = true }
                    .disabled(selection.isEmpty || busy)
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundColor(.red)
            }
            if devicePlaylists.isEmpty {
                Text(String(localized: "device.playlists.noPlaylistsAreOnThis", defaultValue: "No playlists are on this iPod."))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else {
                Table(devicePlaylists, selection: $selection) {
                    TableColumn(String(localized: "common.name", defaultValue: "Name")) { playlist in
                        Text(playlist.name)
                    }
                    TableColumn(String(localized: "common.songs", defaultValue: "Songs")) { playlist in
                        Text("\(playlist.trackIDs.count)")
                    }
                    .width(70)
                }
                .frame(minHeight: 120)
            }

            Divider()
            Text(String(localized: "device.playlists.macPlaylists", defaultValue: "Mac Playlists")).font(.headline)
            Text(String(localized: "device.playlists.checkedPlaylistsAreCopiedTo",
                        defaultValue: "Selected playlists will be synced to the iPod."))
                .font(.caption)
                .foregroundStyle(.secondary)
            if macPlaylists.isEmpty {
                Text(String(localized: "device.playlists.youHaveNoPlaylistsOn", defaultValue: "You have no playlists on this Mac."))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else {
                Table(macPlaylists) {
                    TableColumn(String(localized: "sync.sync")) { playlist in
                        Toggle("", isOn: syncBinding(for: playlist))
                            .labelsHidden()
                            .disabled(busy)
                    }
                    .width(50)
                    TableColumn(String(localized: "common.name", defaultValue: "Name")) { playlist in
                        Text(playlist.name)
                    }
                    TableColumn(String(localized: "common.songs", defaultValue: "Songs")) { playlist in
                        Text("\(playlist.songs.count)")
                    }
                    .width(70)
                }
                .frame(minHeight: 120)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .confirmationDialog(
            String(localized: "device.playlists.removeTheSelectedPlaylists", defaultValue: "Remove the selected playlists?"),
            isPresented: $showRemoveConfirm
        ) {
            Button(String(localized: "common.remove", defaultValue: "Remove"), role: .destructive) { remove(selection) }
        } message: {
            Text(String(localized: "device.playlists.thePlaylistsAreDeletedFrom",
                        defaultValue: "The playlists are deleted from the iPod. The songs stay on the iPod, and your playlists on this Mac are not touched."))
        }
    }

    private func syncBinding(for playlist: Playlist) -> Binding<Bool> {
        Binding(
            get: { !excluded.contains(playlist.id) },
            set: { on in
                if on { excluded.remove(playlist.id) } else { excluded.insert(playlist.id) }
            }
        )
    }

    private func remove(_ ids: Set<UInt64>) {
        let names = Set(devicePlaylists.filter { ids.contains($0.id) }.map(\.name))
        selection = []
        errorMessage = nil
        Task {
            do {
                try await syncEngine.removePlaylists(ids: Array(ids), from: device)
                excluded.formUnion(PlaylistSyncSettings.ids(named: names, in: macPlaylists))
            } catch {
                errorMessage = error.localizedDescription
            }
            onChanged()
        }
    }
}
