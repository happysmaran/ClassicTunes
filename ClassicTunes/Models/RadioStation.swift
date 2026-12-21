import Foundation

// One saved internet radio stream. The URL stays a string so a hand-edited or imported address
// that fails to parse is still shown to the user instead of silently vanishing from the list.
nonisolated struct RadioStation: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var url: String

    // Marks a PlayerEngine session as a live stream, so duration, seeking, play counts and
    // crossfade are skipped.
    static let playbackKeyPrefix = "radio:"
    var playbackKey: String { Self.playbackKeyPrefix + id.uuidString }
}
