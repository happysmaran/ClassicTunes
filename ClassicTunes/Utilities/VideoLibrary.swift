import Foundation
import AVFoundation
import AppKit
import Combine

// Videos live in their own folder, separate from the music folder: they are usually kept
// elsewhere (~/Movies), and the sandbox grants access per folder.
@MainActor
final class VideoLibrary: ObservableObject {
    @Published private(set) var items: [VideoItem] = []
    @Published private(set) var isScanning = false
    @Published private(set) var hasFolder = false

    private static let bookmarkKey = "videoFolderBookmark"
    private var access: URL?
    private var edits = VideoMetadataStore.load()

    init() { restore() }

    func items(of kind: VideoKind) -> [VideoItem] { items.filter { $0.kind == kind } }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Choose", defaultValue: "Choose")
        panel.message = String(localized: "Choose the folder that contains your movies and TV shows.", defaultValue: "Choose the folder that contains your movies and TV shows.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        access?.stopAccessingSecurityScopedResource()
        guard url.startAccessingSecurityScopedResource() else { return }
        access = url
        hasFolder = true
        saveBookmark(for: url)
        rescan()
    }

    func rescan() {
        guard let folder = access, !isScanning else { return }
        isScanning = true
        Task {
            let found = await VideoScanner.scan(folderURL: folder)
            items = found.map { item in edits[item.id].map(item.applying) ?? item }
            isScanning = false
        }
    }

    // Edits are layered over the scanned values so a rescan never loses them.
    func update(_ item: VideoItem, with edit: VideoMetadataEdit) {
        var combined = edits[item.id] ?? VideoMetadataEdit()
        if let value = edit.title { combined.title = value }
        if let value = edit.kind { combined.kind = value }
        if let value = edit.showName { combined.showName = value }
        if let value = edit.season { combined.season = value }
        if let value = edit.episode { combined.episode = value }
        if let value = edit.year { combined.year = value }
        edits[item.id] = combined.isEmpty ? nil : combined
        VideoMetadataStore.save(edits)
        rescan()
    }

    func revert(_ item: VideoItem) {
        guard edits[item.id] != nil else { return }
        edits[item.id] = nil
        VideoMetadataStore.save(edits)
        rescan()
    }

    private func restore() {
        guard let data = UserDefaults.standard.data(forKey: Self.bookmarkKey) else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale),
              url.startAccessingSecurityScopedResource() else { return }
        access = url
        hasFolder = true
        if stale { saveBookmark(for: url) }
        rescan()
    }

    private func saveBookmark(for url: URL) {
        guard let data = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) else { return }
        UserDefaults.standard.set(data, forKey: Self.bookmarkKey)
    }
}

// Reads only container headers, so a large library scans quickly and no frames are decoded.
// AVFoundation reads mp4, m4v and mov; the other containers are listed only when libmpv is built in.
nonisolated enum VideoScanner {
    static let allowedExtensions: Set<String> = VideoFormats.scannedExtensions
    static let maxConcurrentLoads = 8

    static func scan(folderURL: URL) async -> [VideoItem] {
        let files = await Task.detached(priority: .userInitiated) { enumerate(folderURL) }.value
        var results = [VideoItem?](repeating: nil, count: files.count)
        await withTaskGroup(of: (Int, VideoItem?).self) { group in
            var next = 0
            func launchNext() {
                guard next < files.count else { return }
                let position = next
                let file = files[position]
                next += 1
                group.addTask(priority: .userInitiated) { (position, await load(file.url, added: file.added)) }
            }
            for _ in 0..<min(maxConcurrentLoads, files.count) { launchNext() }
            while let (position, item) = await group.next() {
                results[position] = item
                launchNext()
            }
        }
        return results.compactMap { $0 }.sorted {
            $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    private static func enumerate(_ folder: URL) -> [(url: URL, added: Date)] {
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles]
        ) else { return [] }
        var files: [(URL, Date)] = []
        while let url = enumerator.nextObject() as? URL {
            guard allowedExtensions.contains(url.pathExtension.lowercased()) else { continue }
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
            files.append((url, created))
        }
        return files
    }

    // Files with no video track (an .mp4 holding only audio) are skipped so they don't show up
    // as videos that cannot display anything.
    static func load(_ url: URL, added: Date) async -> VideoItem? {
        if VideoFormats.needsMPV(url) { return await loadWithMPV(url, added: added) }
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.loadTracks(withMediaType: .video), let track = tracks.first,
              let duration = try? await asset.load(.duration) else { return await loadWithMPV(url, added: added) }
        let natural = (try? await track.load(.naturalSize)) ?? .zero
        let transform = (try? await track.load(.preferredTransform)) ?? .identity
        let oriented = natural.applying(transform)

        var title: String?
        var year: Int?
        if let common = try? await asset.load(.commonMetadata) {
            for item in common {
                switch item.commonKey {
                case .commonKeyTitle: title = try? await item.load(.stringValue)
                case .commonKeyCreationDate:
                    if let text = try? await item.load(.stringValue), text.count >= 4 { year = Int(text.prefix(4)) }
                default: break
                }
            }
        }

        // iTunes-style tags mark TV episodes; files without them are recognised by "S01E02" in the name.
        var showName: String?, season: Int?, episode: Int?
        if let tags = try? await asset.loadMetadata(for: .iTunesMetadata) {
            for item in tags {
                let identifier = item.identifier?.rawValue ?? ""
                if identifier.hasSuffix("/tvsh") { showName = try? await item.load(.stringValue) }
                else if identifier.hasSuffix("/tvsn") { season = (try? await item.load(.numberValue))?.intValue }
                else if identifier.hasSuffix("/tves") { episode = (try? await item.load(.numberValue))?.intValue }
            }
        }
        let stem = url.deletingPathExtension().lastPathComponent
        if let parsed = parseEpisode(stem) {
            if showName == nil { showName = parsed.show }
            if season == nil { season = parsed.season }
            if episode == nil { episode = parsed.episode }
        }
        let isEpisode = (showName?.isEmpty == false) || (season != nil && episode != nil)

        return VideoItem(
            url: url,
            title: (title?.isEmpty == false ? title! : stem),
            kind: isEpisode ? .tvShow : .movie,
            showName: showName,
            season: season,
            episode: episode,
            year: year,
            duration: duration.seconds.isFinite ? duration.seconds : 0,
            width: Int(abs(oriented.width).rounded()),
            height: Int(abs(oriented.height).rounded()),
            dateAdded: added
        )
    }

    // libmpv carries no iTunes tags, so the title and episode come from the file name.
    private static func loadWithMPV(_ url: URL, added: Date) async -> VideoItem? {
        #if canImport(Libmpv)
        guard let info = await MPVPlayer.probe(url) else { return nil }
        let stem = url.deletingPathExtension().lastPathComponent
        let parsed = parseEpisode(stem)
        return VideoItem(
            url: url, title: stem, kind: parsed == nil ? .movie : .tvShow,
            showName: parsed?.show, season: parsed?.season, episode: parsed?.episode, year: nil,
            duration: info.duration, width: info.width, height: info.height, dateAdded: added
        )
        #else
        return nil
        #endif
    }

    static func parseEpisode(_ name: String) -> (show: String, season: Int, episode: Int)? {
        guard let regex = try? NSRegularExpression(pattern: #"^(.*?)[ ._-]*[Ss](\d{1,2})[Ee](\d{1,3})"#),
              let match = regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
              let showRange = Range(match.range(at: 1), in: name),
              let seasonRange = Range(match.range(at: 2), in: name),
              let episodeRange = Range(match.range(at: 3), in: name),
              let season = Int(name[seasonRange]), let episode = Int(name[episodeRange]) else { return nil }
        let show = name[showRange].replacingOccurrences(of: ".", with: " ").replacingOccurrences(of: "_", with: " ")
        return (show.trimmingCharacters(in: .whitespaces), season, episode)
    }
}
