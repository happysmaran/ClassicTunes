import SwiftUI

// The Videos tab of the device page. Videos are added by hand from the Mac's video library and are
// never synced automatically, because a re-encode takes minutes and a video is far larger than a song.
struct iPodVideosTab: View {
    let device: iPodDevice
    @ObservedObject var syncEngine: iPodSyncEngine
    @ObservedObject var videoLibrary: VideoLibrary
    let videos: [ClassicDeviceTrack]
    let limits: VideoLimits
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
                Button(String(localized: "device.videos.addVideos", defaultValue: "Add Videos…")) { showPicker = true }
                    .disabled(busy)
            }
            Text(String(localized: "device.videos.limitsNote \(limits.maxWidth) \(limits.maxHeight)"))
                .font(.caption)
                .foregroundStyle(.secondary)
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundColor(.red)
            }
            if videos.isEmpty {
                Text(String(localized: "device.videos.noVideosAreOnThis", defaultValue: "No videos are on this iPod."))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                Table(videos, selection: $selection) {
                    TableColumn(String(localized: "common.title", defaultValue: "Title"), value: \.title)
                    TableColumn(String(localized: "common.type", defaultValue: "Type")) { video in
                        Text(Self.kindLabel(video.mediaType))
                    }
                    .width(90)
                    TableColumn(String(localized: "common.time", defaultValue: "Time")) { video in
                        Text(Self.durationLabel(video.durationMS))
                    }
                    .width(70)
                    TableColumn(String(localized: "common.size", defaultValue: "Size")) { video in
                        Text(ByteCountFormatter.string(fromByteCount: Int64(video.sizeBytes), countStyle: .file))
                    }
                    .width(80)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(isPresented: $showPicker) {
            VideoPickerSheet(library: videoLibrary) { chosen in
                errorMessage = nil
                Task {
                    await syncEngine.syncVideos(chosen, to: device)
                    if case .failed(let message) = syncEngine.progress.phase { errorMessage = message }
                    onChanged()
                }
            }
        }
        .confirmationDialog(
            String(localized: "device.videos.removeTheSelectedVideos", defaultValue: "Remove the selected videos?"),
            isPresented: $showRemoveConfirm
        ) {
            Button(String(localized: "common.remove", defaultValue: "Remove"), role: .destructive) { remove(selection) }
        } message: {
            Text(String(localized: "device.videos.theVideosAreDeletedFrom", defaultValue: "The videos are deleted from the iPod. Your copies on this Mac are not touched."))
        }
    }

    private func remove(_ ids: Set<UInt32>) {
        selection = []
        errorMessage = nil
        Task {
            do {
                for id in ids { try await syncEngine.removeVideo(id: id, from: device) }
            } catch {
                errorMessage = error.localizedDescription
            }
            onChanged()
        }
    }

    static func kindLabel(_ mediaType: UInt32) -> String {
        mediaType & 0x40 != 0
            ? String(localized: "common.tvShow", defaultValue: "TV Show")
            : String(localized: "common.movie", defaultValue: "Movie")
    }

    static func durationLabel(_ milliseconds: UInt32) -> String {
        let total = Int(milliseconds / 1000)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }
}

// Lists the Mac's video library; the chosen items are handed back to be copied to the iPod.
private struct VideoPickerSheet: View {
    @ObservedObject var library: VideoLibrary
    let onChoose: ([VideoItem]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selection: Set<VideoItem.ID> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "device.videos.addVideosToIpod", defaultValue: "Add Videos to iPod")).font(.headline)
            if library.items.isEmpty {
                Text(String(localized: "device.videos.yourVideoLibraryIsEmpty", defaultValue: "Your video library is empty. Choose a video folder first."))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(library.items, selection: $selection) {
                    TableColumn(String(localized: "common.title", defaultValue: "Title"), value: \.title)
                    TableColumn(String(localized: "common.type", defaultValue: "Type")) { item in
                        Text(item.kind == .tvShow
                             ? String(localized: "common.tvShow", defaultValue: "TV Show")
                             : String(localized: "common.movie", defaultValue: "Movie"))
                    }
                    .width(90)
                    TableColumn("") { item in Text(item.subtitle).foregroundStyle(.secondary) }
                    TableColumn(String(localized: "common.time", defaultValue: "Time")) { item in
                        Text(iPodVideosTab.durationLabel(UInt32(clamping: Int(item.duration * 1000))))
                    }
                    .width(70)
                }
            }
            HStack {
                Spacer()
                Button(String(localized: "common.cancel", defaultValue: "Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "common.addToIpod", defaultValue: "Add to iPod")) {
                    onChoose(library.items.filter { selection.contains($0.id) })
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
