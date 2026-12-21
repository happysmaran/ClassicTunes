import Foundation
import Combine

// Where the listener stopped in each episode, and which episodes are finished. Kept apart from
// PodcastStore because a feed refresh replaces episode lists but must not lose listening history.
final class PodcastProgressStore: ObservableObject {
    static let shared = PodcastProgressStore()

    struct Entry: Codable, Equatable {
        var position: Double
        var played: Bool
    }

    // Position changes every second during playback, so only the played flag (which the episode list
    // shows) notifies views.
    private var entries: [String: Entry] = [:]
    private let fileURL: URL
    private var lastSave = Date.distantPast
    private var dirty = false

    // Episodes this close to the end count as finished: outros and ads are rarely worth resuming into.
    static let finishedMargin = 30.0
    // Resuming into the first seconds would only skip the intro.
    static let minimumResume = 10.0

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
        load()
    }

    func isPlayed(_ id: String) -> Bool { entries[id]?.played ?? false }

    func resumePosition(for id: String) -> Double? {
        guard let entry = entries[id], !entry.played, entry.position > Self.minimumResume else { return nil }
        return entry.position
    }

    /// Played is only ever set here, never cleared, so replaying a finished episode doesn't mark it unplayed.
    func record(id: String, position: Double, duration: Double) {
        guard position.isFinite, position >= 0 else { return }
        var entry = entries[id] ?? Entry(position: 0, played: false)
        let wasPlayed = entry.played
        entry.position = position
        // The duration is a placeholder until the audio loads, so tiny values say nothing about the end.
        if duration > 60, position >= duration - Self.finishedMargin { entry.played = true }
        entries[id] = entry
        if entry.played != wasPlayed { objectWillChange.send() }
        dirty = true
        if Date().timeIntervalSince(lastSave) > 5 { flush() }
    }

    func finish(id: String) {
        entries[id] = Entry(position: 0, played: true)
        objectWillChange.send()
        dirty = true
        flush()
    }

    func setPlayed(_ id: String, _ played: Bool) {
        entries[id] = Entry(position: 0, played: played)
        objectWillChange.send()
        dirty = true
        flush()
    }

    func flush() {
        guard dirty, let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
        lastSave = Date()
        dirty = false
    }

    private static func defaultFileURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "ClassicTunes", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("PodcastProgress.json")
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let saved = try? JSONDecoder().decode([String: Entry].self, from: data) else { return }
        entries = saved
    }
}
