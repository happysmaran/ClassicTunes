import SwiftUI

// The Podcasts tab of the device page. Episodes are added by hand from the ones already downloaded
// on the Mac and are never synced automatically: a feed can hold hundreds of hours, far more than
// an iPod's disk should be filled with unasked.
struct iPodPodcastsTab: View {
    let device: iPodDevice
    @ObservedObject var syncEngine: iPodSyncEngine
    @ObservedObject var store: PodcastStore
    let episodes: [ClassicDeviceTrack]
    // Re-reads the iPod after a change so the list shows what it holds.
    let onChanged: () -> Void

    @State private var selection: Set<UInt32> = []
    @State private var showPicker = false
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
                Button(String(localized: "device.podcasts.addEpisodes", defaultValue: "Add Episodes…")) { showPicker = true }
                    .disabled(busy)
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundColor(.red)
            }
            if episodes.isEmpty {
                Text(String(localized: "device.podcasts.noPodcastEpisodesAreOn", defaultValue: "No podcast episodes are on this iPod."))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                Table(episodes, selection: $selection) {
                    TableColumn(String(localized: "common.title", defaultValue: "Title"), value: \.title)
                    TableColumn(String(localized: "common.show", defaultValue: "Show"), value: \.album)
                    TableColumn(String(localized: "common.time", defaultValue: "Time")) { episode in
                        Text(iPodVideosTab.durationLabel(episode.durationMS))
                    }
                    .width(70)
                    TableColumn(String(localized: "common.size", defaultValue: "Size")) { episode in
                        Text(ByteCountFormatter.string(fromByteCount: Int64(episode.sizeBytes), countStyle: .file))
                    }
                    .width(80)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(isPresented: $showPicker) {
            EpisodePickerSheet(store: store, onDevice: Set(episodes.map(\.podcastGUID))) { chosen in
                errorMessage = nil
                Task {
                    await syncEngine.syncPodcasts(chosen, to: device)
                    if case .failed(let message) = syncEngine.progress.phase { errorMessage = message }
                    onChanged()
                }
            }
        }
        .confirmationDialog(
            String(localized: "device.podcasts.removeTheSelectedEpisodes", defaultValue: "Remove the selected episodes?"),
            isPresented: $showRemoveConfirm
        ) {
            Button(String(localized: "common.remove", defaultValue: "Remove"), role: .destructive) { remove(selection) }
        } message: {
            Text(String(localized: "device.podcasts.theEpisodesAreDeletedFrom",
                        defaultValue: "The episodes will be deleted from the iPod."))
        }
    }

    private func remove(_ ids: Set<UInt32>) {
        selection = []
        errorMessage = nil
        Task {
            do {
                for id in ids { try await syncEngine.removePodcast(id: id, from: device) }
            } catch {
                errorMessage = error.localizedDescription
            }
            onChanged()
        }
    }
}

// Lists the Mac's downloaded episodes that the iPod does not have yet.
private struct EpisodePickerSheet: View {
    @ObservedObject var store: PodcastStore
    @ObservedObject private var downloads = PodcastDownloads.shared
    let onDevice: Set<String>
    let onChoose: ([PodcastSyncItem]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selection: Set<String> = []

    private var available: [PodcastSyncItem] {
        store.shows.flatMap { show in
            (store.episodes[show.id] ?? []).compactMap { episode -> PodcastSyncItem? in
                guard !onDevice.contains(episode.id), let file = downloads.localURL(for: episode) else { return nil }
                return PodcastSyncItem(episode: episode, show: show, file: file)
            }
        }
    }

    var body: some View {
        let items = available
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "device.podcasts.addEpisodesToIpod", defaultValue: "Add Episodes to iPod")).font(.headline)
            if items.isEmpty {
                Text(String(localized: "device.podcasts.noDownloadedEpisodesAreWaiting",
                            defaultValue: "No downloaded episodes exist. Download episodes in Podcasts first."))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(items, selection: $selection) {
                    TableColumn(String(localized: "common.title", defaultValue: "Title")) { Text($0.episode.title) }
                    TableColumn(String(localized: "common.show", defaultValue: "Show")) { Text($0.show.title) }
                    TableColumn(String(localized: "common.time", defaultValue: "Time")) { item in
                        Text(PodcastsView.durationText(item.episode.duration))
                    }
                    .width(70)
                }
            }
            HStack {
                Spacer()
                Button(String(localized: "common.cancel", defaultValue: "Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "common.addToIpod", defaultValue: "Add to iPod")) {
                    onChoose(items.filter { selection.contains($0.id) })
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selection.isEmpty)
            }
        }
        .padding(18)
        .frame(minWidth: 620, minHeight: 420)
    }
}

extension PodcastSyncItem: Identifiable {
    var id: String { episode.id }
}
