import SwiftUI
import AppKit

// Sort keys for Table columns, which need non-optional values.
nonisolated extension VideoItem {
    var sortShow: String { showName ?? "" }
    var sortSeason: Int { season ?? 0 }
    var sortEpisode: Int { episode ?? 0 }
    var sortYear: Int { year ?? 0 }
    var sortPixels: Int { width * height }

    var durationLabel: String {
        let total = Int(duration.rounded())
        let (h, m, s) = (total / 3600, (total % 3600) / 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

// Movies or TV shows in iTunes' two layouts: a sortable list and a grid of thumbnails. There is
// no Cover Flow because a video has no album art to flip through.
struct VideoLibraryView: View {
    let kind: VideoKind
    @ObservedObject var library: VideoLibrary
    let isGrid: Bool
    let searchText: String
    let onPlay: (VideoItem) -> Void

    @State private var selection: Set<String> = []
    @State private var infoItem: VideoItem?
    @State private var sortOrder = [KeyPathComparator(\VideoItem.title)]

    private var visible: [VideoItem] {
        let all = library.items(of: kind)
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let filtered = query.isEmpty ? all : all.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.sortShow.localizedCaseInsensitiveContains(query)
        }
        return filtered.sorted(using: sortOrder)
    }

    var body: some View {
        VStack(spacing: 0) {
            if !library.hasFolder {
                emptyState(
                    title: String(localized: "videos.noVideoFolder", defaultValue: "No Video Folder"),
                    detail: String(localized: "videos.chooseFolder.hint", defaultValue: "Choose the folder that contains your movies and TV shows."),
                    buttonTitle: String(localized: "common.chooseFolder", defaultValue: "Choose Folder…")
                ) { library.chooseFolder() }
            } else if library.isScanning && library.items.isEmpty {
                ProgressView().controlSize(.large).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visible.isEmpty {
                emptyState(
                    title: kind == .movie
                        ? String(localized: "videos.noMovies", defaultValue: "No Movies")
                        : String(localized: "videos.noTvShows", defaultValue: "No TV Shows"),
                    detail: String(localized: "videos.formatsNote", defaultValue: "ClassicTunes plays MP4, M4V, MOV, MKV, AVI, WebM and other common video formats."),
                    buttonTitle: String(localized: "common.rescan", defaultValue: "Rescan")
                ) { library.rescan() }
            } else if isGrid {
                grid
            } else {
                list
            }
            Divider()
            footer
        }
        .sheet(item: $infoItem) { item in
            VideoInfoSheet(
                item: item,
                onSave: { library.update(item, with: $0) },
                onRevert: { library.revert(item) }
            )
        }
    }

    // MARK: List

    @ViewBuilder
    private var list: some View {
        if kind == .tvShow {
            Table(visible, selection: $selection, sortOrder: $sortOrder) {
                TableColumn(String(localized: "common.name", defaultValue: "Name"), value: \.title)
                TableColumn(String(localized: "common.show", defaultValue: "Show"), value: \.sortShow) { Text($0.sortShow) }
                TableColumn(String(localized: "common.season", defaultValue: "Season"), value: \.sortSeason) { Text($0.season.map(String.init) ?? "") }
                    .width(60)
                TableColumn(String(localized: "common.episode", defaultValue: "Episode"), value: \.sortEpisode) { Text($0.episode.map(String.init) ?? "") }
                    .width(60)
                TableColumn(String(localized: "common.time", defaultValue: "Time"), value: \.duration) { Text($0.durationLabel) }
                    .width(70)
                TableColumn(String(localized: "common.size", defaultValue: "Size"), value: \.sortPixels) { Text($0.resolutionLabel) }
                    .width(90)
            }
            .contextMenu(forSelectionType: String.self) { ids in menu(for: ids) } primaryAction: { play($0) }
        } else {
            Table(visible, selection: $selection, sortOrder: $sortOrder) {
                TableColumn(String(localized: "common.name", defaultValue: "Name"), value: \.title)
                TableColumn(String(localized: "common.time", defaultValue: "Time"), value: \.duration) { Text($0.durationLabel) }
                    .width(70)
                TableColumn(String(localized: "common.year", defaultValue: "Year"), value: \.sortYear) { Text($0.year.map(String.init) ?? "") }
                    .width(60)
                TableColumn(String(localized: "common.size", defaultValue: "Size"), value: \.sortPixels) { Text($0.resolutionLabel) }
                    .width(90)
                TableColumn(String(localized: "common.dateAdded", defaultValue: "Date Added"), value: \.dateAdded) {
                    Text($0.dateAdded.formatted(date: .abbreviated, time: .omitted))
                }
                .width(110)
            }
            .contextMenu(forSelectionType: String.self) { ids in menu(for: ids) } primaryAction: { play($0) }
        }
    }

    // MARK: Grid

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 280), spacing: 18)], spacing: 22) {
                ForEach(visible) { item in
                    VideoCard(item: item, isSelected: selection.contains(item.id))
                        .onTapGesture(count: 2) { onPlay(item) }
                        .onTapGesture { selection = [item.id] }
                        .contextMenu { menu(for: [item.id]) }
                }
            }
            .padding(20)
        }
    }

    // MARK: Shared pieces

    @ViewBuilder
    private func menu(for ids: Set<String>) -> some View {
        if let item = library.items.first(where: { ids.contains($0.id) }) {
            Button(String(localized: "common.play", defaultValue: "Play")) { onPlay(item) }
            Button(String(localized: "common.getInfo", defaultValue: "Get Info…")) { infoItem = item }
            Button(String(localized: "common.showInFinder", defaultValue: "Show in Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
        }
    }

    private func play(_ ids: Set<String>) {
        if let item = library.items.first(where: { ids.contains($0.id) }) { onPlay(item) }
    }

    private var footer: some View {
        HStack {
            let count = visible.count
            Text(kind == .movie
                 ? String(localized: "videos.movieCount \(count)")
                 : String(localized: "videos.episodeCount \(count)"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if library.isScanning { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func emptyState(title: String, detail: String, buttonTitle: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 10) {
            Image(systemName: kind == .movie ? "film" : "tv")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text(title).font(.title3.weight(.semibold))
            Text(detail).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
            Button(buttonTitle, action: action)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct VideoCard: View {
    let item: VideoItem
    let isSelected: Bool
    @State private var thumbnail: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                Rectangle().fill(Color.black.opacity(0.85))
                if let thumbnail {
                    Image(nsImage: thumbnail).resizable().scaledToFill()
                } else {
                    Image(systemName: "film").font(.title).foregroundStyle(.white.opacity(0.4))
                }
                Text(item.durationLabel)
                    .font(.caption2.monospacedDigit())
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(.white)
                    .padding(6)
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: isSelected ? 3 : 0))

            Text(item.title).font(.callout.weight(.medium)).lineLimit(1)
            if !item.subtitle.isEmpty {
                Text(item.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .task(id: item.id) { thumbnail = await VideoThumbnails.shared.image(for: item) }
    }
}
