import SwiftUI
import AVFoundation

// MARK: - Color Extensions

extension Color {
    static let itunesSidebar = Color(NSColor(calibratedWhite: 0.9, alpha: 1.0))
    
    static let itunesWindowBG = Color(NSColor(calibratedWhite: 0.2, alpha: 1.0))
    
    static let itunesHeaderBG = Color(red: 0.3, green: 0.3, blue: 0.3)
    
    static let itunesSelected = Color(red: 0.32, green: 0.44, blue: 0.76)
}

// MARK: - Song Processing Infrastructure

// Files unchanged since the last scan reuse their saved entry in the library index; only new or
// modified files are parsed, a few at a time on background threads.
func loadSongs(from folderURL: URL) async -> [Song] {
    await LibraryScanner.scan(folderURL: folderURL)
}

// The embedded cover image, if any.
func getArtwork(from url: URL) async -> NSImage? {
    let asset = AVURLAsset(url: url)
    guard let metadata = try? await asset.load(.commonMetadata) else { return nil }
    for item in metadata {
        if item.commonKey == .commonKeyArtwork,
           let data = try? await item.load(.value) as? Data,
           let image = NSImage(data: data) {
            return image
        }
    }
    return nil
}

// MARK: - Playback History & Analytics Storage

let playHistoryKey = "playHistory"

let playCountKey = "playCounts"

func incrementPlayCount(for song: Song) {
    var playCounts = UserDefaults.standard.dictionary(forKey: playCountKey) as? [String: Int] ?? [:]
    let songID = song.id.uuidString
    playCounts[songID, default: 0] += 1
    UserDefaults.standard.set(playCounts, forKey: playCountKey)

    var history = UserDefaults.standard.stringArray(forKey: playHistoryKey) ?? []
    history.insert(songID, at: 0)
    if history.count > 1000 { history = Array(history.prefix(1000)) }
    UserDefaults.standard.set(history, forKey: playHistoryKey)

    recordLastPlayed(for: song)
}

// One read of the whole table. `getPlayCount(for:)` reloads it on every call, so looping over a
// library with it is quadratic.
func getAllPlayCounts() -> [UUID: Int] {
    let stored = UserDefaults.standard.dictionary(forKey: playCountKey) as? [String: Int] ?? [:]
    var counts: [UUID: Int] = [:]
    counts.reserveCapacity(stored.count)
    for (key, value) in stored {
        if let id = UUID(uuidString: key) { counts[id] = value }
    }
    return counts
}

func getPlayCount(for song: Song) -> Int {
    let playCounts = UserDefaults.standard.dictionary(forKey: playCountKey) as? [String: Int] ?? [:]
    return playCounts[song.id.uuidString] ?? 0
}

func getPlayHistory() -> [String] {
    UserDefaults.standard.stringArray(forKey: playHistoryKey) ?? []
}

let lastPlayedKey = "lastPlayed"

func recordLastPlayed(for song: Song, date: Date = Date()) {
    var lastPlayed = UserDefaults.standard.dictionary(forKey: lastPlayedKey) as? [String: Double] ?? [:]
    lastPlayed[song.id.uuidString] = date.timeIntervalSince1970
    UserDefaults.standard.set(lastPlayed, forKey: lastPlayedKey)
}

func getLastPlayed(for song: Song) -> Date? {
    let lastPlayed = UserDefaults.standard.dictionary(forKey: lastPlayedKey) as? [String: Double] ?? [:]
    guard let interval = lastPlayed[song.id.uuidString] else { return nil }
    return Date(timeIntervalSince1970: interval)
}

// MARK: - Smart Playlist Generation Engine

func generateRecentlyPlayedPlaylist(from allSongs: [Song], maxCount: Int = 25) -> Playlist {
    let history = getPlayHistory().compactMap { UUID(uuidString: $0) }

    // One pass over the library instead of a search per history entry.
    let wanted = Set(history)
    var byID: [UUID: Song] = [:]
    for song in allSongs where wanted.contains(song.id) {
        byID[song.id] = song
    }

    var seen = Set<UUID>()
    var recentSongs: [Song] = []
    for songID in history {
        if seen.contains(songID) { continue }
        if let song = byID[songID] {
            recentSongs.append(song)
            seen.insert(songID)
            if recentSongs.count == maxCount { break }
        }
    }
    return Playlist(name: "Recently Played", songs: recentSongs, isSystem: true)
}

func generateTopPlayedPlaylist(from allSongs: [Song], maxCount: Int = 25) -> Playlist {
    let playCounts = getAllPlayCounts()

    // Highest count first, ties by title.
    func ranksBefore(_ a: (song: Song, count: Int), _ b: (song: Song, count: Int)) -> Bool {
        if a.count == b.count { return a.song.title < b.song.title }
        return a.count > b.count
    }

    // Only `maxCount` songs are kept, so track the best few instead of sorting a library that is mostly never-played.
    var best: [(song: Song, count: Int)] = []
    guard maxCount > 0 else { return Playlist(name: "Top 25 Most Played", songs: [], isSystem: true) }
    for song in allSongs {
        let candidate = (song: song, count: playCounts[song.id] ?? 0)
        if best.count == maxCount, let last = best.last, !ranksBefore(candidate, last) { continue }
        let insertAt = best.firstIndex(where: { ranksBefore(candidate, $0) }) ?? best.count
        best.insert(candidate, at: insertAt)
        if best.count > maxCount { best.removeLast() }
    }
    return Playlist(name: "Top 25 Most Played", songs: best.map(\.song), isSystem: true)
}

// MARK: - String Parsing Mechanics

// Sort key that ignores a leading "The", "A" or "An" so "The Beatles" files under "B".
public func normalizedSortKey(_ value: String) -> String {
    var working = value.trimmingCharacters(in: .whitespacesAndNewlines)

    if let firstAlnumIndex = working.firstIndex(where: { $0.isLetter || $0.isNumber }) {
        working = String(working[firstAlnumIndex...])
    } else {
        return working
    }

    let lower = working.lowercased()
    let articles = ["the ", "a ", "an "]
    for article in articles {
        if lower.hasPrefix(article) {
            let dropCount = article.count
            working = String(working.dropFirst(dropCount)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
    }

    return working
}
