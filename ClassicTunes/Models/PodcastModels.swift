import Foundation

// A subscribed podcast. The feed URL is the whole subscription; everything else is refreshed from it.
nonisolated struct PodcastShow: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var author: String
    var feedURL: String
    var artworkURL: String?
    var lastRefreshed: Date?
}

nonisolated struct PodcastEpisode: Identifiable, Codable, Hashable {
    // The feed's guid, or the audio address for feeds that omit guids; stable across refreshes.
    var id: String
    var title: String
    var summary: String
    var published: Date?
    var duration: Double?
    var audioURL: String

    // Marks a PlayerEngine session as a podcast episode, so play counts and history are skipped.
    static let playbackKeyPrefix = "podcast:"
    var playbackKey: String { Self.playbackKeyPrefix + id }

    static func episodeID(fromKey key: String) -> String? {
        key.hasPrefix(playbackKeyPrefix) ? String(key.dropFirst(playbackKeyPrefix.count)) : nil
    }

    // Optionals are not Comparable, so table sorting goes through these.
    var sortDate: Date { published ?? .distantPast }
    var sortDuration: Double { duration ?? 0 }
}
