import Foundation
import Combine

// Subscriptions and their cached episode lists, kept in Application Support so the list is
// available offline and refreshes only update it.
final class PodcastStore: ObservableObject {
    @Published private(set) var shows: [PodcastShow] = []
    @Published private(set) var episodes: [UUID: [PodcastEpisode]] = [:]
    @Published private(set) var isRefreshing = false

    enum StoreError: LocalizedError {
        case invalidURL, unreadableFeed

        var errorDescription: String? {
            switch self {
            case .invalidURL:
                return String(localized: "Enter an http or https address.", defaultValue: "Enter an http or https address.")
            case .unreadableFeed:
                return String(localized: "The feed couldn't be loaded.", defaultValue: "The feed couldn't be loaded.")
            }
        }
    }

    private let fileURL: URL
    // Injected so tests don't touch the network.
    private let fetch: @Sendable (URL) async throws -> Data

    init(fileURL: URL? = nil, fetch: @escaping @Sendable (URL) async throws -> Data = { url in
        try await URLSession.shared.data(from: url).0
    }) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
        self.fetch = fetch
        load()
    }

    func isSubscribed(feedURL: String) -> Bool {
        shows.contains { $0.feedURL == feedURL }
    }

    // MARK: Subscribing

    @discardableResult
    func subscribe(feedURLString: String) async throws -> PodcastShow {
        guard let url = RadioStore.validStreamURL(feedURLString) else { throw StoreError.invalidURL }
        if let existing = shows.first(where: { $0.feedURL == url.absoluteString }) { return existing }

        let parsed = try await loadFeed(url)
        var show = PodcastShow(title: parsed.title.isEmpty ? (url.host ?? url.absoluteString) : parsed.title,
                               author: parsed.author, feedURL: url.absoluteString, artworkURL: parsed.artworkURL)
        show.lastRefreshed = Date()
        shows.append(show)
        episodes[show.id] = parsed.episodes
        save()
        return show
    }

    func remove(_ ids: Set<UUID>) {
        shows.removeAll { ids.contains($0.id) }
        for id in ids { episodes[id] = nil }
        save()
    }

    // MARK: Refreshing

    /// Keeps the cached episodes when the feed cannot be reached.
    func refresh(_ id: UUID) async {
        guard let index = shows.firstIndex(where: { $0.id == id }),
              let url = URL(string: shows[index].feedURL),
              let parsed = try? await loadFeed(url),
              let current = shows.firstIndex(where: { $0.id == id }) else { return }
        if !parsed.title.isEmpty { shows[current].title = parsed.title }
        if !parsed.author.isEmpty { shows[current].author = parsed.author }
        if let artwork = parsed.artworkURL { shows[current].artworkURL = artwork }
        shows[current].lastRefreshed = Date()
        episodes[id] = parsed.episodes
        save()
    }

    func refreshAll() async {
        isRefreshing = true
        for show in shows { await refresh(show.id) }
        isRefreshing = false
    }

    /// Used when the view opens, so reopening it repeatedly doesn't hit every feed each time.
    func refreshStale(maxAge: TimeInterval = 3600) async {
        let stale = shows.filter { Date().timeIntervalSince($0.lastRefreshed ?? .distantPast) > maxAge }
        guard !stale.isEmpty else { return }
        isRefreshing = true
        for show in stale { await refresh(show.id) }
        isRefreshing = false
    }

    private func loadFeed(_ url: URL) async throws -> PodcastFeed.Parsed {
        // Plain-http feeds are blocked by App Transport Security, and most hosts serve https as well.
        if url.scheme == "http", var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.scheme = "https"
            if let secure = components.url, let data = try? await fetch(secure), let parsed = PodcastFeed.parse(data) {
                return parsed
            }
        }
        guard let data = try? await fetch(url), let parsed = PodcastFeed.parse(data) else { throw StoreError.unreadableFeed }
        return parsed
    }

    // MARK: Persistence

    private struct Saved: Codable {
        var shows: [PodcastShow]
        var episodes: [String: [PodcastEpisode]]
    }

    private static func defaultFileURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "ClassicTunes", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("Podcasts.json")
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        shows = saved.shows
        episodes = Dictionary(uniqueKeysWithValues: saved.episodes.compactMap { key, value in
            UUID(uuidString: key).map { ($0, value) }
        })
    }

    private func save() {
        let saved = Saved(shows: shows, episodes: Dictionary(uniqueKeysWithValues: episodes.map { ($0.key.uuidString, $0.value) }))
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
