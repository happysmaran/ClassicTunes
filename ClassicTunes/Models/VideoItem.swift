import Foundation

// Movies and TV episodes are listed separately; an episode is identified by show, season and number.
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

// Carries a path rather than a `VideoItem` because window scenes require a Codable value.
nonisolated struct VideoPlayRequest: Codable, Hashable {
    var path: String
    var title: String
}
