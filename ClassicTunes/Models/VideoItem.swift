import Foundation

// Movies and TV episodes are kept apart because the sidebar lists them separately and an
// episode is identified by show, season and number rather than by title alone.
nonisolated enum VideoKind: String, CaseIterable, Codable {
    case movie
    case tvShow
}

nonisolated struct VideoItem: Identifiable, Hashable {
    var id: String { url.path }
    let url: URL
    var title: String
    var kind: VideoKind
    var showName: String?
    var season: Int?
    var episode: Int?
    var year: Int?
    var duration: Double
    var width: Int
    var height: Int
    var dateAdded: Date

    var resolutionLabel: String { width > 0 && height > 0 ? "\(width)×\(height)" : "" }

    // Episodes read as "Show · S1E3" under the title so a grid of thumbnails stays identifiable.
    var subtitle: String {
        if kind == .tvShow {
            var parts: [String] = []
            if let showName, !showName.isEmpty { parts.append(showName) }
            if let season, let episode { parts.append("S\(season)E\(episode)") }
            return parts.joined(separator: " · ")
        }
        return year.map(String.init) ?? ""
    }
}

// What the pop-out player window is opened with. It carries the path rather than the item so
// the value stays Codable, which window scenes require.
nonisolated struct VideoPlayRequest: Codable, Hashable {
    var path: String
    var title: String
}
