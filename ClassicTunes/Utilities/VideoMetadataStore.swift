import Foundation

// Edits to a video's metadata are kept beside the library instead of inside the file: most videos
// are large, many containers (MKV, AVI) cannot be tagged in place, and rewriting a user's movie
// to fix a title is a risk that a small JSON file avoids.
nonisolated struct VideoMetadataEdit: Codable, Equatable {
    var title: String?
    var kind: VideoKind?
    var showName: String?
    var season: Int?
    var episode: Int?
    var year: Int?

    // An edit with every field unset is the same as no edit.
    var isEmpty: Bool {
        title == nil && kind == nil && showName == nil && season == nil && episode == nil && year == nil
    }
}

nonisolated extension VideoItem {
    func applying(_ edit: VideoMetadataEdit) -> VideoItem {
        var item = self
        if let title = edit.title { item.title = title }
        if let kind = edit.kind { item.kind = kind }
        if let showName = edit.showName { item.showName = showName.isEmpty ? nil : showName }
        if let season = edit.season { item.season = season }
        if let episode = edit.episode { item.episode = episode }
        if let year = edit.year { item.year = year }
        return item
    }
}

// Keyed by file path, the same identity the library uses for its items.
nonisolated enum VideoMetadataStore {
    private static var fileURL: URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let folder = support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "ClassicTunes", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("VideoMetadata.json")
    }

    static func load() -> [String: VideoMetadataEdit] {
        guard let fileURL, let data = try? Data(contentsOf: fileURL),
              let edits = try? JSONDecoder().decode([String: VideoMetadataEdit].self, from: data) else { return [:] }
        return edits
    }

    static func save(_ edits: [String: VideoMetadataEdit]) {
        guard let fileURL, let data = try? JSONEncoder().encode(edits) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
