import SwiftUI
import Combine
import AppKit

// Subscribed shows on the left, the selected show's episodes on the right.
struct PodcastsView: View {
    @ObservedObject var store: PodcastStore
    @ObservedObject private var engine = PlayerEngine.shared
    @ObservedObject private var progress = PodcastProgressStore.shared
    @ObservedObject private var downloads = PodcastDownloads.shared
    let searchText: String

    @State private var selectedShowID: UUID?
    @State private var episodeSelection: Set<String> = []
    @State private var sortOrder = [KeyPathComparator(\PodcastEpisode.sortDate, order: .reverse)]
    @State private var showAddSheet = false

    private var selectedShow: PodcastShow? {
        store.shows.first { $0.id == selectedShowID }
    }

    private var visibleEpisodes: [PodcastEpisode] {
        guard let show = selectedShow else { return [] }
        let all = store.episodes[show.id] ?? []
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let filtered = query.isEmpty ? all : all.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.summary.localizedCaseInsensitiveContains(query)
        }
        return filtered.sorted(using: sortOrder)
    }

    var body: some View {
        VStack(spacing: 0) {
            if store.shows.isEmpty {
                emptyState
            } else {
                HSplitView {
                    showList.frame(minWidth: 200, idealWidth: 260, maxWidth: 380)
                    episodePane.frame(minWidth: 320)
                }
            }
            Divider()
            footer
        }
        .sheet(isPresented: $showAddSheet) { AddPodcastSheet(store: store) { selectedShowID = $0 } }
        .alert(String(localized: "podcasts.episodeFailed", defaultValue: "The episode was unable to play"),
               isPresented: Binding(get: { engine.episodeError != nil }, set: { if !$0 { engine.episodeError = nil } })) {
            Button(String(localized: "common.ok", defaultValue: "OK")) { engine.episodeError = nil }
        } message: {
            Text(engine.episodeError ?? "")
        }
        .task {
            await store.refreshStale()
            if selectedShowID == nil { selectedShowID = store.shows.first?.id }
        }
    }

    private var showList: some View {
        List(store.shows, selection: $selectedShowID) { show in
            HStack(spacing: 10) {
                AsyncImage(url: show.artworkURL.flatMap(URL.init(string:))) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: "mic").foregroundStyle(.secondary)
                }
                .frame(width: 36, height: 36)
                .background(.quaternary)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                VStack(alignment: .leading, spacing: 2) {
                    Text(show.title).lineLimit(1)
                    if !show.author.isEmpty {
                        Text(show.author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .tag(show.id)
            .contextMenu {
                Button(String(localized: "common.refresh", defaultValue: "Refresh")) { Task { await store.refresh(show.id) } }
                Button(String(localized: "podcasts.copyFeedUrl", defaultValue: "Copy Feed URL")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(show.feedURL, forType: .string)
                }
                Divider()
                Button(String(localized: "common.unsubscribe", defaultValue: "Unsubscribe"), role: .destructive) { unsubscribe(show) }
            }
        }
        .onDeleteCommand { if let show = selectedShow { unsubscribe(show) } }
    }

    @ViewBuilder
    private var episodePane: some View {
        if let show = selectedShow {
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading) {
                        Text(show.title).font(.headline).lineLimit(1)
                        Text(String(localized: "videos.episodeCount \((store.episodes[show.id] ?? []).count)"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(10)
                Divider()
                if (store.episodes[show.id] ?? []).isEmpty {
                    centered(String(localized: "podcasts.noEpisodes", defaultValue: "No Episodes"))
                } else {
                    episodeTable(show)
                }
            }
        } else {
            centered(String(localized: "podcasts.selectAPodcastToSee", defaultValue: "Select a podcast to see its episodes."))
        }
    }

    private func episodeTable(_ show: PodcastShow) -> some View {
        Table(visibleEpisodes, selection: $episodeSelection, sortOrder: $sortOrder) {
            TableColumn(Text(Image(systemName: "play.fill"))) { episode in
                if engine.previewKey == episode.playbackKey {
                    Image(systemName: "speaker.wave.2.fill").foregroundStyle(.tint)
                        .accessibilityLabel(Text("a11y.nowPlaying"))
                } else if !progress.isPlayed(episode.id) {
                    Circle().fill(.tint).frame(width: 8, height: 8)
                        .accessibilityLabel(Text("a11y.unplayed"))
                }
            }
            .width(24)
            TableColumn(Text(Image(systemName: "arrow.down.circle"))) { episode in downloadIcon(episode) }
                .width(24)
            TableColumn(String(localized: "common.title", defaultValue: "Title"), value: \.title)
            TableColumn(String(localized: "common.date", defaultValue: "Date"), value: \.sortDate) { episode in
                Text(episode.published?.formatted(date: .abbreviated, time: .omitted) ?? "")
            }
            .width(min: 90, ideal: 110)
            TableColumn(String(localized: "common.time", defaultValue: "Time"), value: \.sortDuration) { episode in
                Text(Self.durationText(episode.duration))
            }
            .width(min: 60, ideal: 70)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            let chosen = visibleEpisodes.filter { ids.contains($0.id) }
            let downloaded = chosen.filter { downloads.isDownloaded($0) }
            if let first = chosen.first {
                Button(String(localized: "common.play", defaultValue: "Play")) { play(first, in: show) }
                Divider()
                if downloaded.count < chosen.count {
                    Button(String(localized: "common.download", defaultValue: "Download")) {
                        chosen.forEach { downloads.download($0) }
                    }
                }
                if !downloaded.isEmpty {
                    Button(String(localized: "podcasts.removeDownload", defaultValue: "Remove Download")) { downloads.remove(downloaded) }
                }
                Divider()
                if progress.isPlayed(first.id) {
                    Button(String(localized: "podcasts.markAsUnplayed", defaultValue: "Mark as Unplayed")) { progress.setPlayed(first.id, false) }
                } else {
                    Button(String(localized: "podcasts.markAsPlayed", defaultValue: "Mark as Played")) { progress.setPlayed(first.id, true) }
                }
                Button(String(localized: "common.copyUrl", defaultValue: "Copy URL")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(first.audioURL, forType: .string)
                }
            }
        } primaryAction: { ids in
            if let id = ids.first, let episode = visibleEpisodes.first(where: { $0.id == id }) {
                play(episode, in: show)
            }
        }
    }

    private func play(_ episode: PodcastEpisode, in show: PodcastShow) {
        engine.playEpisode(episode, show: show, localURL: downloads.localURL(for: episode))
    }

    @ViewBuilder
    private func downloadIcon(_ episode: PodcastEpisode) -> some View {
        switch downloads.states[episode.id] {
        case .downloading:
            ProgressView().controlSize(.mini)
                .accessibilityLabel(Text("a11y.downloading"))
        case .failed(let reason):
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .help(Text(String(localized: "podcasts.downloadFailed", defaultValue: "The download failed") + ": " + reason))
                .accessibilityLabel(Text(String(localized: "podcasts.downloadFailed", defaultValue: "The download failed") + ": " + reason))
        case nil:
            if downloads.isDownloaded(episode) {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.secondary)
                    .accessibilityLabel(Text("a11y.downloaded"))
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "mic").font(.system(size: 40)).foregroundStyle(.secondary)
            Text(String(localized: "podcasts.noPodcasts", defaultValue: "No Podcasts")).font(.title3)
            Text(String(localized: "podcasts.searchForAPodcastOr", defaultValue: "Search for a podcast, or paste its feed URL."))
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func centered(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack {
            Button(String(localized: "podcasts.addPodcast", defaultValue: "Add Podcast…")) { showAddSheet = true }
            Button(String(localized: "common.refresh", defaultValue: "Refresh")) { Task { await store.refreshAll() } }
                .disabled(store.isRefreshing || store.shows.isEmpty)
            if store.isRefreshing { ProgressView().controlSize(.small) }
            Spacer()
            Text(String(localized: "podcasts.count \(store.shows.count)")).foregroundStyle(.secondary)
        }
        .padding(8)
    }

    private func unsubscribe(_ show: PodcastShow) {
        if let playing = engine.previewKey, playing.hasPrefix(PodcastEpisode.playbackKeyPrefix),
           (store.episodes[show.id] ?? []).contains(where: { $0.playbackKey == playing }) {
            engine.stopPreview()
        }
        downloads.remove(store.episodes[show.id] ?? [])
        store.remove([show.id])
        if selectedShowID == show.id { selectedShowID = store.shows.first?.id }
    }

    static func durationText(_ seconds: Double?) -> String {
        guard let seconds, seconds > 0 else { return "" }
        let total = Int(seconds)
        let hours = total / 3600, minutes = (total % 3600) / 60, secs = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%d:%02d", minutes, secs)
    }
}

// Typing a feed address subscribes to it; anything else searches Apple's podcast directory.
private struct AddPodcastSheet: View {
    @ObservedObject var store: PodcastStore
    let onSubscribed: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [PodcastSearch.Result] = []
    @State private var isWorking = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "podcasts.addPodcast2", defaultValue: "Add Podcast")).font(.headline)
            HStack {
                TextField(String(localized: "podcasts.searchOrFeedUrl", defaultValue: "Search or Feed URL"), text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { submit() }
                Button(String(localized: "common.search", defaultValue: "Search")) { submit() }
                    .disabled(isWorking || query.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let message {
                Text(message).font(.callout).foregroundStyle(.red)
            }
            List(results) { result in
                HStack(spacing: 10) {
                    AsyncImage(url: result.artworkURL.flatMap(URL.init(string:))) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Color.secondary.opacity(0.2)
                    }
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    VStack(alignment: .leading) {
                        Text(result.name).lineLimit(1)
                        Text(result.author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    if store.isSubscribed(feedURL: result.feedURL) {
                        Text(String(localized: "common.subscribed", defaultValue: "Subscribed")).foregroundStyle(.secondary)
                    } else {
                        Button(String(localized: "common.subscribe", defaultValue: "Subscribe")) { subscribe(result.feedURL) }
                            .disabled(isWorking)
                    }
                }
            }
            .frame(minHeight: 220)
            HStack {
                if isWorking { ProgressView().controlSize(.small) }
                Spacer()
                Button(String(localized: "common.done", defaultValue: "Done")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func submit() {
        let text = query.trimmingCharacters(in: .whitespaces)
        if RadioStore.validStreamURL(text) != nil {
            subscribe(text)
        } else {
            search(text)
        }
    }

    private func subscribe(_ feedURL: String) {
        isWorking = true
        message = nil
        Task {
            do {
                let show = try await store.subscribe(feedURLString: feedURL)
                onSubscribed(show.id)
                if results.isEmpty { dismiss() }
            } catch {
                message = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func search(_ term: String) {
        guard let url = PodcastSearch.searchURL(for: term) else { return }
        isWorking = true
        message = nil
        Task {
            let data = try? await URLSession.shared.data(from: url).0
            results = data.map(PodcastSearch.parse) ?? []
            if results.isEmpty {
                message = String(localized: "podcasts.noPodcastsWereFound", defaultValue: "No podcasts were found.")
            }
            isWorking = false
        }
    }
}
