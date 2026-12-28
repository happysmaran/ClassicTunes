import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Persists custom playlist cover art as JPEG in Application Support, keyed by playlist UUID.
final class PlaylistArtworkStore {
    static let shared = PlaylistArtworkStore()
    private init() {}

    private let fm = FileManager.default

    private var artworkDir: URL? {
        guard let appSupport = try? fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else { return nil }
        let bundleID = Bundle.main.bundleIdentifier ?? "ClassicTunes"
        let dir = appSupport
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("PlaylistArtwork", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private func fileURL(for playlistID: UUID) -> URL? {
        artworkDir?.appendingPathComponent("\(playlistID.uuidString).jpg")
    }

    func load(for playlistID: UUID) -> NSImage? {
        guard let url = fileURL(for: playlistID),
              fm.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else { return nil }
        return NSImage(data: data)
    }

    func save(_ image: NSImage?, for playlistID: UUID) {
        guard let url = fileURL(for: playlistID) else { return }
        if let image {
            if let tiff = image.tiffRepresentation,
               let bmp = NSBitmapImageRep(data: tiff),
               let jpeg = bmp.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) {
                try? jpeg.write(to: url, options: .atomic)
            }
        } else {
            try? fm.removeItem(at: url)
        }
    }

    func delete(for playlistID: UUID) {
        guard let url = fileURL(for: playlistID) else { return }
        try? fm.removeItem(at: url)
    }
}

// iTunes-style playlist header: artwork (custom photo or mosaic), name, play/shuffle buttons, and a song count and duration line.
struct PlaylistHeaderView: View {
    let playlist: Playlist
    let onPlay: () -> Void
    let onShuffle: () -> Void

    @State private var customImage: NSImage? = nil
    @State private var isHoveringArtwork = false
    @Environment(\.colorScheme) private var colorScheme

    private var durationString: String {
        let total = playlist.songs.reduce(0.0) { acc, song in
            let secs = song.duration ?? 0
            return acc + (secs.isNaN || secs.isInfinite ? 0 : secs)
        }
        let hours = Int(total) / 3600
        let minutes = (Int(total) % 3600) / 60
        if hours > 0 {
            return Self.localizedCount(hours, singular: "playlistHeader.durationHours", plural: "playlistHeader.durationHoursPlural")
                + ", " + Self.localizedCount(minutes, singular: "playlistHeader.durationMinutes", plural: "playlistHeader.durationMinutesPlural")
        } else {
            return Self.localizedCount(minutes, singular: "playlistHeader.durationMinutes", plural: "playlistHeader.durationMinutesPlural")
        }
    }

    private var songCountString: String {
        let count = playlist.songs.count
        return Self.localizedCount(count, singular: "playlistHeader.songCount", plural: "playlistHeader.songCountPlural")
    }

    // Singular and plural wording live in separate keys because several target languages
    // cannot derive one form from the other by appending a suffix.
    private static func localizedCount(_ n: Int, singular: String, plural: String) -> String {
        String(format: NSLocalizedString(n == 1 ? singular : plural, comment: ""), n)
    }

    var body: some View {
        ZStack(alignment: .leading) {

            HStack(spacing: 16) {
                artworkThumbnail()

                VStack(alignment: .leading, spacing: 6) {
                    Text(playlist.displayName)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(colorScheme == .dark ? .white : .black)
                        .lineLimit(1)

                    HStack(spacing: 8) {
                        headerButton(systemImage: "play.fill", accessibilityLabel: "playlistHeader.play") {
                            onPlay()
                        }
                        headerButton(systemImage: "shuffle", accessibilityLabel: "playlistHeader.shuffle") {
                            onShuffle()
                        }
                    }

                    Text("\(songCountString) · \(durationString)")
                        .font(.caption)
                        .foregroundColor(colorScheme == .dark
                                         ? Color.white.opacity(0.65)
                                         : Color.black.opacity(0.55))
                }

                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 110)
        .onAppear {
            customImage = PlaylistArtworkStore.shared.load(for: playlist.id)
        }
        .onChange(of: playlist.id) {
            customImage = nil
            customImage = PlaylistArtworkStore.shared.load(for: playlist.id)
        }
    }


    @ViewBuilder
    private func artworkThumbnail() -> some View {
        ZStack {
            Group {
                if let img = customImage {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    mosaicThumbnail()
                }
            }
            .frame(width: 80, height: 80)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .shadow(radius: 4)

            if isHoveringArtwork {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.black.opacity(0.45))
                    .frame(width: 80, height: 80)
                Image(systemName: "camera.fill")
                    .foregroundColor(.white)
                    .font(.system(size: 22))
            }
        }
        .frame(width: 80, height: 80)
        .onHover { isHoveringArtwork = $0 }
        .accessibilityLabel(Text("artwork.changePhoto"))
        .accessibilityAddTraits(.isButton)
        .onTapGesture { pickArtwork() }
        .contextMenu {
            Button("artwork.changePhoto") { pickArtwork() }
            if customImage != nil {
                Button("artwork.removeCustomPhoto", role: .destructive) {
                    PlaylistArtworkStore.shared.save(nil, for: playlist.id)
                    customImage = nil
                }
            }
        }
        .help("artwork.help")
    }

    // 2x2 mosaic of up to four songs' artwork; a single image or a music-note fallback otherwise.
    @ViewBuilder
    private func mosaicThumbnail() -> some View {
        let artworks: [NSImage] = playlist.songs
            .prefix(4)
            .compactMap { $0.artworkThumbnail(maxPixelSize: 300) }

        if artworks.isEmpty {
            ZStack {
                Color(nsColor: .quaternaryLabelColor)
                Image(systemName: "music.note.list")
                    .font(.system(size: 32))
                    .foregroundColor(.secondary)
            }
        } else if artworks.count == 1 {
            Image(nsImage: artworks[0])
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            let padded: [NSImage] = (0..<4).map { artworks[$0 % artworks.count] }
            GeometryReader { geo in
                let half = geo.size.width / 2
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        Image(nsImage: padded[0])
                            .resizable().aspectRatio(contentMode: .fill)
                            .frame(width: half, height: half).clipped()
                        Image(nsImage: padded[1])
                            .resizable().aspectRatio(contentMode: .fill)
                            .frame(width: half, height: half).clipped()
                    }
                    HStack(spacing: 0) {
                        Image(nsImage: padded[2])
                            .resizable().aspectRatio(contentMode: .fill)
                            .frame(width: half, height: half).clipped()
                        Image(nsImage: padded[3])
                            .resizable().aspectRatio(contentMode: .fill)
                            .frame(width: half, height: half).clipped()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func headerButton(systemImage: String,
                               accessibilityLabel: String,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(colorScheme == .dark ? .white : .black)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(colorScheme == .dark
                              ? Color.white.opacity(0.15)
                              : Color.black.opacity(0.1))
                )
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(accessibilityLabel)
    }

    private func pickArtwork() {
        let panel = NSOpenPanel()
        panel.title = "artwork.changePhoto"
        panel.allowedContentTypes = [.jpeg, .png, .heic, .tiff, .bmp, .gif]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { response in
            guard response == .OK, let url = panel.url,
                  let image = NSImage(contentsOf: url) else { return }
            Task { @MainActor in
                PlaylistArtworkStore.shared.save(image, for: playlist.id)
                customImage = image
            }
        }
    }
}
