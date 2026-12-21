import Foundation
import Combine
import AVFoundation

// The user's saved radio stations, kept in a JSON file in Application Support.
final class RadioStore: ObservableObject {
    @Published private(set) var stations: [RadioStation] = []

    private let fileURL: URL

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
        load()
    }

    // MARK: Editing

    /// Returns false when the address is not a usable http(s) URL or is already saved.
    @discardableResult
    func add(name: String, urlString: String) -> Bool {
        guard let url = Self.validStreamURL(urlString), !contains(url) else { return false }
        stations.append(RadioStation(name: Self.displayName(name, for: url), url: url.absoluteString))
        save()
        return true
    }

    /// Returns false when the new address is invalid or belongs to a different station.
    @discardableResult
    func update(_ id: UUID, name: String, urlString: String) -> Bool {
        guard let index = stations.firstIndex(where: { $0.id == id }),
              let url = Self.validStreamURL(urlString) else { return false }
        if let other = stations.first(where: { $0.url == url.absoluteString }), other.id != id { return false }
        stations[index].name = Self.displayName(name, for: url)
        stations[index].url = url.absoluteString
        save()
        return true
    }

    func remove(_ ids: Set<UUID>) {
        stations.removeAll { ids.contains($0.id) }
        save()
    }

    /// Adds every new stream found in the text and returns how many were added.
    @discardableResult
    func importText(_ text: String) -> Int {
        var added = 0
        for entry in Self.parse(text) where !contains(entry.url) {
            stations.append(RadioStation(name: Self.displayName(entry.name ?? "", for: entry.url), url: entry.url.absoluteString))
            added += 1
        }
        if added > 0 { save() }
        return added
    }

    /// Returns nil when the file cannot be read as text.
    func importFile(_ fileURL: URL) -> Int? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        // Playlists exported by older tools are often Latin-1 rather than UTF-8.
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return nil }
        return importText(text)
    }

    private func contains(_ url: URL) -> Bool {
        stations.contains { $0.url == url.absoluteString }
    }

    private static func displayName(_ name: String, for url: URL) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? (url.host ?? url.absoluteString) : trimmed
    }

    // MARK: Parsing

    nonisolated struct ParsedStream: Equatable {
        var name: String?
        var url: URL
    }

    /// Plain lists have one URL per line. M3U `#EXTINF` titles and PLS `FileN=` entries are understood
    /// too, since radio directories hand out those formats. Lines that are not http(s) URLs are skipped.
    nonisolated static func parse(_ text: String) -> [ParsedStream] {
        var result: [ParsedStream] = []
        var seen = Set<String>()
        var pendingName: String?

        for raw in text.replacingOccurrences(of: "\u{FEFF}", with: "").components(separatedBy: .newlines) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            if line.hasPrefix("#") {
                if line.uppercased().hasPrefix("#EXTINF:"), let comma = line.firstIndex(of: ",") {
                    let title = line[line.index(after: comma)...].trimmingCharacters(in: .whitespaces)
                    pendingName = title.isEmpty ? nil : title
                }
                continue
            }

            if line.lowercased().hasPrefix("file"), let equals = line.firstIndex(of: "=") {
                line = String(line[line.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
            }

            guard let url = validStreamURL(line) else { pendingName = nil; continue }
            if seen.insert(url.absoluteString).inserted {
                result.append(ParsedStream(name: pendingName, url: url))
            }
            pendingName = nil
        }
        return result
    }

    nonisolated static func validStreamURL(_ string: String) -> URL? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    // MARK: Persistence

    private static func defaultFileURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "ClassicTunes", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("RadioStations.json")
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let saved = try? JSONDecoder().decode([RadioStation].self, from: data) else { return }
        stations = saved
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(stations) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

// Shoutcast/Icecast stations announce the current track inside the stream. AVPlayer surfaces it as
// timed metadata, which is how the player can show a song title instead of only the station name.
nonisolated final class StreamTitleObserver: NSObject, AVPlayerItemMetadataOutputPushDelegate {
    private let onTitle: @Sendable (String) -> Void
    let output = AVPlayerItemMetadataOutput(identifiers: nil)

    init(onTitle: @escaping @Sendable (String) -> Void) {
        self.onTitle = onTitle
        super.init()
        output.setDelegate(self, queue: .main)
    }

    func metadataOutput(_ output: AVPlayerItemMetadataOutput,
                        didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup],
                        from track: AVPlayerItemTrack?) {
        let items = groups.flatMap(\.items).filter {
            $0.identifier == .icyMetadataStreamTitle || $0.commonKey == .commonKeyTitle
        }
        Task { @MainActor [onTitle] in
            for item in items {
                if let title = try? await item.load(.stringValue)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                    onTitle(title)
                    return
                }
            }
        }
    }
}
