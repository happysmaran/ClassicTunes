import Foundation
import Combine
import CryptoKit

// Downloaded episodes live in one flat folder; the file name is derived from the episode id so a
// feed refresh, which replaces episode records, never orphans a download.
final class PodcastDownloads: ObservableObject {
    static let shared = PodcastDownloads()

    enum State: Equatable {
        case downloading
        case failed(String)
    }

    @Published private(set) var states: [String: State] = [:]
    @Published private(set) var files: [String: URL] = [:]

    private let folder: URL
    private var tasks: [String: Task<Void, Never>] = [:]
    // Injected so tests don't touch the network.
    private let fetch: @Sendable (URL) async throws -> (URL, URLResponse)

    init(folder: URL? = nil, fetch: @escaping @Sendable (URL) async throws -> (URL, URLResponse) = { url in
        try await URLSession.shared.download(from: url)
    }) {
        self.folder = folder ?? Self.defaultFolder()
        self.fetch = fetch
        try? FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
        scan()
    }

    func localURL(for episode: PodcastEpisode) -> URL? { files[Self.stem(for: episode.id)] }

    func isDownloaded(_ episode: PodcastEpisode) -> Bool { localURL(for: episode) != nil }

    // MARK: Actions

    func download(_ episode: PodcastEpisode) {
        guard !isDownloaded(episode), tasks[episode.id] == nil, let url = URL(string: episode.audioURL) else { return }
        states[episode.id] = .downloading
        tasks[episode.id] = Task { [weak self, fetch] in
            do {
                let (temporary, response) = try await fetch(url)
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    throw URLError(.badServerResponse)
                }
                try Task.checkCancellation()
                self?.finish(episode, temporary: temporary, source: url, mimeType: response.mimeType)
            } catch is CancellationError {
                self?.clear(episode.id)
            } catch {
                self?.fail(episode.id, error)
            }
        }
    }

    func cancel(_ episode: PodcastEpisode) {
        tasks[episode.id]?.cancel()
        clear(episode.id)
    }

    func remove(_ episodes: [PodcastEpisode]) {
        for episode in episodes {
            cancel(episode)
            if let file = files[Self.stem(for: episode.id)] {
                try? FileManager.default.removeItem(at: file)
                files[Self.stem(for: episode.id)] = nil
            }
        }
    }

    private func finish(_ episode: PodcastEpisode, temporary: URL, source: URL, mimeType: String?) {
        let stem = Self.stem(for: episode.id)
        let destination = folder.appendingPathComponent(stem).appendingPathExtension(Self.fileExtension(for: source, mimeType: mimeType))
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: temporary, to: destination)
            files[stem] = destination
            clear(episode.id)
        } catch {
            fail(episode.id, error)
        }
    }

    private func clear(_ id: String) {
        tasks[id] = nil
        states[id] = nil
    }

    private func fail(_ id: String, _ error: Error) {
        tasks[id] = nil
        states[id] = .failed(error.localizedDescription)
    }

    // MARK: Naming

    nonisolated static func stem(for episodeID: String) -> String {
        SHA256.hash(data: Data(episodeID.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    // The server's content type wins over the address, because download links often end in a tracking
    // redirect with no extension and the player and iPod sync both go by the extension.
    nonisolated static func fileExtension(for url: URL, mimeType: String?) -> String {
        switch mimeType?.lowercased() {
        case "audio/mpeg", "audio/mp3": return "mp3"
        case "audio/mp4", "audio/x-m4a", "audio/m4a", "audio/aac", "audio/x-aac": return "m4a"
        case "audio/ogg", "application/ogg": return "ogg"
        case "audio/opus": return "opus"
        case "audio/wav", "audio/x-wav": return "wav"
        case "audio/flac", "audio/x-flac": return "flac"
        default: break
        }
        let known: Set<String> = ["mp3", "m4a", "aac", "ogg", "opus", "wav", "flac", "mp4"]
        let ext = url.pathExtension.lowercased()
        return known.contains(ext) ? ext : "mp3"
    }

    private static func defaultFolder() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "ClassicTunes", isDirectory: true)
            .appendingPathComponent("PodcastDownloads", isDirectory: true)
    }

    private func scan() {
        let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        files = Dictionary(contents.map { ($0.deletingPathExtension().lastPathComponent, $0) }, uniquingKeysWith: { first, _ in first })
    }
}
