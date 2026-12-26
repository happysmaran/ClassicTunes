import Testing
import Foundation
@testable import ClassicTunes

@MainActor
struct PlaylistSyncSettingsTests {

    private func isolatedDefaults() -> UserDefaults {
        let name = "PlaylistSyncSettingsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func everyPlaylistSyncsUntilOneIsExcluded() {
        let defaults = isolatedDefaults()
        let mix = Playlist(name: "Mix", songs: [])
        let road = Playlist(name: "Road Trip", songs: [])
        #expect(PlaylistSyncSettings.excluded(for: "Pod", defaults: defaults).isEmpty)

        PlaylistSyncSettings.setExcluded([mix.id], for: "Pod", defaults: defaults)
        let excluded = PlaylistSyncSettings.excluded(for: "Pod", defaults: defaults)
        #expect(PlaylistSyncSettings.syncable([mix, road], excluded: excluded).map(\.name) == ["Road Trip"])
    }

    @Test func exclusionsBelongToOneIPod() {
        let defaults = isolatedDefaults()
        let mix = Playlist(name: "Mix", songs: [])
        PlaylistSyncSettings.setExcluded([mix.id], for: "Pod A", defaults: defaults)
        #expect(PlaylistSyncSettings.excluded(for: "Pod B", defaults: defaults).isEmpty)
    }

    @Test func removedIPodPlaylistsExcludeEveryMacPlaylistOfThatName() {
        let first = Playlist(name: "K-Pop", songs: [])
        let second = Playlist(name: "K-Pop", songs: [])
        let other = Playlist(name: "K-Pop Mania", songs: [])
        let ids = PlaylistSyncSettings.ids(named: ["K-Pop"], in: [first, second, other])
        #expect(ids == [first.id, second.id])
    }
}
