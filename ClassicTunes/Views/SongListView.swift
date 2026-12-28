import SwiftUI
import Combine
import UniformTypeIdentifiers

// MARK: - Column definition

enum SongColumn: String, CaseIterable, Codable, Identifiable, Hashable {
    case title, artist, album, genre, time, track, disc, year, composer, plays, comment

    var id: String { rawValue }
    
    static let defaultOrder: [SongColumn] = [
        .title, .artist, .album, .genre, .time, .track, .disc, .year, .composer, .plays, .comment
    ]

    static var defaultVisible: [SongColumn] {
        defaultOrder.filter { $0.isVisibleByDefault }
    }

    var isVisibleByDefault: Bool {
        switch self {
        case .title, .artist, .album, .genre: return true
        default: return false
        }
    }

    // The title column is always shown.
    var canHide: Bool { self != .title }

    var localizationKey: String {
        switch self {
        case .title: return "column.title"
        case .artist: return "column.artist"
        case .album: return "column.album"
        case .genre: return "column.genre"
        case .time: return "column.time"
        case .track: return "column.track"
        case .disc: return "column.disc"
        case .year: return "column.year"
        case .composer: return "column.composer"
        case .plays: return "column.plays"
        case .comment: return "column.comment"
        }
    }

    var localizedTitle: String {
        NSLocalizedString(localizationKey, comment: rawValue)
    }

    var defaultFraction: CGFloat {
        switch self {
        case .title: return 0.26
        case .artist: return 0.18
        case .album: return 0.20
        case .genre: return 0.12
        case .time: return 0.06
        case .track: return 0.05
        case .disc: return 0.05
        case .year: return 0.06
        case .composer: return 0.14
        case .plays: return 0.06
        case .comment: return 0.14
        }
    }

    var isNumeric: Bool {
        switch self {
        case .time, .track, .disc, .plays, .year: return true
        default: return false
        }
    }

    func displayValue(for song: Song) -> String {
        switch self {
        case .title: return song.title
        case .artist: return song.artist
        case .album: return song.album
        case .genre: return song.genre
        case .composer: return song.composer ?? ""
        case .comment: return song.comment ?? ""
        case .year: return song.year ?? ""
        case .track:
            guard let t = song.trackNumber else { return "" }
            return "\(t)"
        case .disc:
            guard let d = song.discNumber else { return "" }
            return "\(d)"
        case .plays:
            return song.playCount > 0 ? "\(song.playCount)" : ""
        case .time:
            guard let duration = song.duration, duration.isFinite, duration >= 0 else { return "" }
            let total = Int(duration.rounded())
            return String(format: "%d:%02d", total / 60, total % 60)
        }
    }

    func compare(_ lhs: Song, _ rhs: Song) -> ComparisonResult {
        switch self {
        case .title:
            return normalizedSortKey(lhs.title).localizedCaseInsensitiveCompare(normalizedSortKey(rhs.title))
        case .artist:
            return normalizedSortKey(lhs.artist).localizedCaseInsensitiveCompare(normalizedSortKey(rhs.artist))
        case .album:
            return normalizedSortKey(lhs.album).localizedCaseInsensitiveCompare(normalizedSortKey(rhs.album))
        case .genre:
            return normalizedSortKey(lhs.genre).localizedCaseInsensitiveCompare(normalizedSortKey(rhs.genre))
        case .composer:
            return normalizedSortKey(lhs.composer ?? "").localizedCaseInsensitiveCompare(normalizedSortKey(rhs.composer ?? ""))
        case .comment:
            return normalizedSortKey(lhs.comment ?? "").localizedCaseInsensitiveCompare(normalizedSortKey(rhs.comment ?? ""))
        case .year:
            return SongColumn.compareNumeric(Int(lhs.year ?? ""), Int(rhs.year ?? ""))
        case .track:
            return SongColumn.compareNumeric(lhs.trackNumber, rhs.trackNumber)
        case .disc:
            return SongColumn.compareNumeric(lhs.discNumber, rhs.discNumber)
        case .plays:
            return SongColumn.compareNumeric(lhs.playCount, rhs.playCount)
        case .time:
            return SongColumn.compareNumeric(lhs.duration, rhs.duration)
        }
    }

    // Missing values sort last.
    private static func compareNumeric<T: Comparable>(_ lhs: T?, _ rhs: T?) -> ComparisonResult {
        switch (lhs, rhs) {
        case (nil, nil): return .orderedSame
        case (nil, _): return .orderedAscending
        case (_, nil): return .orderedDescending
        case let (l?, r?):
            if l < r { return .orderedAscending }
            if l > r { return .orderedDescending }
            return .orderedSame
        }
    }
}

// MARK: - Sorting

// Table only reports which column the user sorted by and in which direction through its sort order.
// The rows are sorted in SongListView using SongColumn.compare (which handles articles and missing
// values), so this comparator is just the carrier for that choice and never orders anything itself.
nonisolated struct SongSortComparator: SortComparator, Hashable {
    var column: SongColumn
    var order: SortOrder = .forward

    func compare(_ lhs: Song, _ rhs: Song) -> ComparisonResult { .orderedSame }
}

// MARK: - Song list view

struct SongListView: View {
    var isAlbumView: Bool

    var songs: [Song]

    var onSongSelect: (Song) -> Void

    @Binding var selectedSong: Song?

    var onAlbumSelect: (String) -> Void = { _ in }

    var playlistSongs: [Song]?

    var onAddToPlaylist: (Song) -> Void

    var onShowInfo: (Song) -> Void = { _ in }

    @State private var sortOrder = [SongSortComparator(column: .title)]
    @State private var selection: Set<Song.ID> = []
    // Column visibility and widths are kept by Table itself, including its header context menu.
    @SceneStorage("songList.columnCustomization.v2") private var columnCustomization: TableColumnCustomization<Song>

    @AppStorage("songListBackgroundStyle") private var backgroundStyle: String = "default"
    @AppStorage("songListCustomColor") private var customColorHex: String = BackgroundTarget.defaultCustomColorHex
    @AppStorage("songListBackgroundImage") private var backgroundImageName: String = ""
    @Environment(\.colorScheme) private var colorScheme

    private var customBackgroundColor: Color {
        Color(hex: customColorHex) ?? .gray
    }

    private var isBackgroundCustomized: Bool {
        backgroundStyle != "default" || !backgroundImageName.isEmpty
    }

    private var backgroundFillColor: Color {
        switch backgroundStyle {
        case "custom": return customBackgroundColor
        default: return Color(nsColor: .windowBackgroundColor)
        }
    }

    // Forced so text stays readable over the chosen background.
    private var listColorScheme: ColorScheme {
        switch backgroundStyle {
        case "custom": return customBackgroundColor.isDark ? .dark : .light
        default: return colorScheme
        }
    }

    private var sortedSongs: [Song] {
        let songsToSort = playlistSongs ?? songs
        let sort = sortOrder.first ?? SongSortComparator(column: .title)
        return songsToSort.sorted { lhs, rhs in
            let comparison = sort.column.compare(lhs, rhs)
            return sort.order == .forward ? (comparison == .orderedAscending) : (comparison == .orderedDescending)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if isAlbumView {
                AlbumGridView(
                    songs: playlistSongs ?? songs,
                    selectedAlbum: selectedSong?.album,
                    onAlbumSelect: onAlbumSelect,
                    onSongSelect: onSongSelect
                )
            } else {
                listView
            }
            Divider()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ZStack {
                backgroundFillColor
                BackgroundImageLayer(target: .songList)
            }
        }
    }

    private func openYouTubeSearch(for song: Song) {
        let query = "\(song.artist) \(song.title) official music video"
        var components = URLComponents(string: "https://www.youtube.com/results")!
        components.queryItems = [URLQueryItem(name: "search_query", value: query)]
        guard let url = components.url else { return }
        NSWorkspace.shared.open(url)
    }

    private func song(for id: Song.ID) -> Song? {
        (playlistSongs ?? songs).first { $0.id == id }
    }

    private var listView: some View {
        Table(of: Song.self, selection: $selection, sortOrder: $sortOrder, columnCustomization: $columnCustomization) {
            TableColumnForEach(SongColumn.defaultOrder) { column in
                TableColumn(column.localizedTitle, sortUsing: SongSortComparator(column: column)) { song in
                    Text(column.displayValue(for: song)).lineLimit(1)
                }
                .alignment(column.isNumeric ? .numeric : .leading)
                .customizationID(column.rawValue)
                .defaultVisibility(column.isVisibleByDefault ? .automatic : .hidden)
                .disabledCustomizationBehavior(column.canHide ? [] : .visibility)
            }
        } rows: {
            ForEach(sortedSongs) { song in
                TableRow(song).itemProvider {
                    guard let data = try? JSONEncoder().encode(song) else { return NSItemProvider() }
                    return NSItemProvider(item: data as NSData, typeIdentifier: UTType.json.identifier)
                }
            }
        }
        .contextMenu(forSelectionType: Song.ID.self) { ids in
            if let song = ids.first.flatMap(song(for:)) {
                Button("contextMenu.playNext") {
                    NotificationCenter.default.post(name: Notification.Name("AddToUpNextPlayNext"), object: song)
                }
                Button("contextMenu.addToPlaylist") { onAddToPlaylist(song) }
                Button("contextMenu.findMusicVideo") { openYouTubeSearch(for: song) }
                Divider()
                Button("contextMenu.songInfo") { onShowInfo(song) }
            }
        } primaryAction: { ids in
            if let song = ids.first.flatMap(song(for:)) {
                selectedSong = song
                onSongSelect(song)
            }
        }
        .onChange(of: selection) { _, ids in
            if let song = ids.first.flatMap(song(for:)) { selectedSong = song }
        }
        .onAppear {
            if let selectedSong { selection = [selectedSong.id] }
        }
        .scrollContentBackground(isBackgroundCustomized ? .hidden : .automatic)
        .environment(\.colorScheme, listColorScheme)
    }
}
