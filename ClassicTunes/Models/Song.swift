import Foundation
import AVFoundation
import AppKit
import CryptoKit

nonisolated struct Song: Identifiable, Codable, Hashable {
    
    // Derived from the file path (see `stableID(for:)`) so play counts and playlist membership survive rescans.
    var id: UUID

    let url: URL
    
    // Falls back to the filename when untagged.
    var title: String
    
    var artist: String
    
    var album: String
    
    var genre: String
    
    var trackNumber: Int? = nil
    
    var discNumber: Int? = nil
    
    var year: String? = nil
    
    var composer: String? = nil
    
    var comment: String? = nil
    
    var albumArtist: String? = nil
    
    var grouping: String? = nil
    
    var compilation: Bool = false
    
    var bpm: Int? = nil
    
    var duration: TimeInterval? = nil
    
    var playCount: Int = 0
    
    // Key into `ArtworkStore`; keeps copies of a song (playlists, queues, drag payloads) small.
    var artworkKey: String? = nil

    // File creation date, captured during the scan so "Recently Added" needn't stat every file.
    var dateAdded: Date? = nil

    // `id` defaults to one derived from `url`. `artworkData` goes to `ArtworkStore`; the song keeps only the key.
    init(
        id: UUID? = nil,
        url: URL,
        title: String,
        artist: String,
        album: String,
        year: String? = nil,
        genre: String,
        trackNumber: Int? = nil,
        discNumber: Int? = nil,
        composer: String? = nil,
        comment: String? = nil,
        albumArtist: String? = nil,
        grouping: String? = nil,
        compilation: Bool = false,
        bpm: Int? = nil,
        duration: TimeInterval? = nil,
        playCount: Int = 0,
        artworkData: Data? = nil,
        artworkKey: String? = nil,
        dateAdded: Date? = nil
    ) {
        self.id = id ?? Song.stableID(for: url)
        self.url = url
        self.title = title
        self.artist = artist
        self.album = album
        self.year = year
        self.genre = genre
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.composer = composer
        self.comment = comment
        self.albumArtist = albumArtist
        self.grouping = grouping
        self.compilation = compilation
        self.bpm = bpm
        self.duration = duration
        self.playCount = playCount
        self.artworkKey = artworkData.map { ArtworkStore.shared.store($0) } ?? artworkKey
        self.dateAdded = dateAdded
    }
}

// MARK: - Stable identity

nonisolated extension Song {
    // Same path, same UUID, so everything keyed by song ID survives rescans. The path is normalized so
    // differently-composed Unicode or `..` segments don't create two identities.
    static func stableID(for url: URL) -> UUID {
        let path = url.standardizedFileURL.path.precomposedStringWithCanonicalMapping
        var bytes = Array(SHA256.hash(data: Data(path.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50   // UUID version 5 (name-based)
        bytes[8] = (bytes[8] & 0x3F) | 0x80   // RFC 4122 variant
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    // Recomputes the ID from the path, to migrate songs saved with random IDs.
    func withStableID() -> Song {
        var copy = self
        copy.id = Song.stableID(for: url)
        return copy
    }
}

// MARK: - Artwork

nonisolated extension Song {
    var artworkData: Data? {
        get { artworkKey.flatMap { ArtworkStore.shared.data(for: $0) } }
        set { artworkKey = newValue.map { ArtworkStore.shared.store($0) } }
    }

    var artworkImage: NSImage? {
        artworkKey.flatMap { ArtworkStore.shared.image(for: $0) }
    }

    func artworkThumbnail(maxPixelSize: Int = 300) -> NSImage? {
        artworkKey.flatMap { ArtworkStore.shared.thumbnail(for: $0, maxPixelSize: maxPixelSize) }
    }
}

// MARK: - Codable

nonisolated extension Song {
    private enum CodingKeys: String, CodingKey {
        case id, url, title, artist, album, genre, trackNumber, discNumber, year, composer, comment
        case albumArtist, grouping, compilation, bpm, duration, playCount, artworkKey, dateAdded
        // Read-only: older saves embedded artwork bytes in the song; they move into `ArtworkStore`.
        case legacyArtworkData = "artworkData"
    }

    // Every field added after the first release is optional on disk, so older saved files still load
    // instead of losing the whole playlist file over a missing key.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let url = try c.decode(URL.self, forKey: .url)
        let legacyArtwork = try c.decodeIfPresent(Data.self, forKey: .legacyArtworkData)
        self.init(
            id: try c.decodeIfPresent(UUID.self, forKey: .id),
            url: url,
            title: try c.decode(String.self, forKey: .title),
            artist: try c.decodeIfPresent(String.self, forKey: .artist) ?? "Unknown Artist",
            album: try c.decodeIfPresent(String.self, forKey: .album) ?? "Unknown Album",
            year: try c.decodeIfPresent(String.self, forKey: .year),
            genre: try c.decodeIfPresent(String.self, forKey: .genre) ?? "Unknown Genre",
            trackNumber: try c.decodeIfPresent(Int.self, forKey: .trackNumber),
            discNumber: try c.decodeIfPresent(Int.self, forKey: .discNumber),
            composer: try c.decodeIfPresent(String.self, forKey: .composer),
            comment: try c.decodeIfPresent(String.self, forKey: .comment),
            albumArtist: try c.decodeIfPresent(String.self, forKey: .albumArtist),
            grouping: try c.decodeIfPresent(String.self, forKey: .grouping),
            compilation: try c.decodeIfPresent(Bool.self, forKey: .compilation) ?? false,
            bpm: try c.decodeIfPresent(Int.self, forKey: .bpm),
            duration: try c.decodeIfPresent(TimeInterval.self, forKey: .duration),
            playCount: try c.decodeIfPresent(Int.self, forKey: .playCount) ?? 0,
            artworkData: legacyArtwork,
            artworkKey: try c.decodeIfPresent(String.self, forKey: .artworkKey),
            dateAdded: try c.decodeIfPresent(Date.self, forKey: .dateAdded)
        )
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(url, forKey: .url)
        try c.encode(title, forKey: .title)
        try c.encode(artist, forKey: .artist)
        try c.encode(album, forKey: .album)
        try c.encode(genre, forKey: .genre)
        try c.encodeIfPresent(trackNumber, forKey: .trackNumber)
        try c.encodeIfPresent(discNumber, forKey: .discNumber)
        try c.encodeIfPresent(year, forKey: .year)
        try c.encodeIfPresent(composer, forKey: .composer)
        try c.encodeIfPresent(comment, forKey: .comment)
        try c.encodeIfPresent(albumArtist, forKey: .albumArtist)
        try c.encodeIfPresent(grouping, forKey: .grouping)
        try c.encode(compilation, forKey: .compilation)
        try c.encodeIfPresent(bpm, forKey: .bpm)
        try c.encodeIfPresent(duration, forKey: .duration)
        try c.encode(playCount, forKey: .playCount)
        try c.encodeIfPresent(artworkKey, forKey: .artworkKey)
        try c.encodeIfPresent(dateAdded, forKey: .dateAdded)
    }
}

extension Song {
    // Reads tags and artwork (saved to `ArtworkStore`) from `url`. `dateAdded` is the creation date
    // when the caller already has it from a directory scan. Throws if the metadata can't be read.
    static func load(from url: URL, dateAdded: Date? = nil) async throws -> Song {
        // AVFoundation can't open Ogg Vorbis/Opus; tags and length come from the bundled decoder.
        if OggAudio.isOgg(url) {
            guard let info = OggAudio.scan(url) else { throw OggAudio.DecodeError("\(url.lastPathComponent) is not a readable Ogg Vorbis or Opus file.") }
            let tags = info.tags
            return Song(
                url: url,
                title: tags.title ?? url.deletingPathExtension().lastPathComponent,
                artist: tags.artist ?? "Unknown Artist",
                album: tags.album ?? "Unknown Album",
                year: tags.year,
                genre: tags.genre ?? "Unknown Genre",
                trackNumber: tags.trackNumber,
                discNumber: tags.discNumber,
                composer: tags.composer,
                comment: tags.comment,
                albumArtist: tags.albumArtist,
                grouping: tags.grouping,
                compilation: tags.compilation ?? false,
                bpm: tags.bpm,
                duration: info.duration,
                artworkData: tags.artworkData,
                dateAdded: dateAdded
            )
        }
        let asset = AVURLAsset(url: url)

        let duration     = try await asset.load(.duration).seconds
        let commonItems  = try await asset.load(.commonMetadata)
        let allItems     = try await asset.load(.metadata)

        var title    = url.deletingPathExtension().lastPathComponent
        var artist   = "Unknown Artist"
        var album    = "Unknown Album"
        var genre    = "Unknown Genre"
        var year: String?        = nil
        var composer: String?    = nil
        var comment: String?     = nil
        var artworkData: Data?   = nil

        for item in commonItems {
            guard let value = try? await item.load(.value) else { continue }

            switch item.commonKey {
            case .commonKeyTitle:
                title = value as? String ?? title

            case .commonKeyArtist:
                artist = value as? String ?? artist

            case .commonKeyAlbumName:
                album = value as? String ?? album

            case .commonKeyType:         // maps to genre in common keyspace
                genre = value as? String ?? genre

            case .commonKeyCreationDate:
                year = value as? String

            case .commonKeyAuthor:       // composer sometimes lands here
                composer = value as? String

            case .commonKeyArtwork:
                artworkData = value as? Data

            default:
                break
            }
        }

        var trackNumber: Int? = nil
        var discNumber: Int?  = nil
        var albumArtist: String? = nil
        var grouping: String?    = nil
        var compilation = false
        var bpm: Int? = nil

        for item in allItems {
            guard let value = try? await item.load(.value) else { continue }

            if let key = item.key as? String {
                switch key {

                // Track number: "n" or "n/total"
                case "TRCK":
                    trackNumber = parseLeadingIntPair(value as? String).0

                // Disc number: "n" or "n/total"
                case "TPOS":
                    discNumber = parseLeadingIntPair(value as? String).0

                // Genre: numeric code like "(17)" or plain text
                case "TCON":
                    if let raw = value as? String, !raw.isEmpty {
                        genre = parseID3Genre(raw)
                    }

                case "TDRC", "TYER", "TDAT":
                    year = year ?? (value as? String)

                case "TCOM":
                    composer = composer ?? (value as? String)

                case "COMM":
                    comment = comment ?? (value as? String)

                case "TPE2":
                    albumArtist = albumArtist ?? (value as? String)

                case "TIT1":
                    grouping = grouping ?? (value as? String)

                case "TCMP":
                    compilation = compilation || (value as? String) == "1" || (value as? NSNumber)?.intValue == 1

                case "TBPM":
                    bpm = bpm ?? parseLeadingIntPair(value as? String).0

                case "APIC":
                    artworkData = artworkData ?? (value as? Data)

                default:
                    break
                }
            }

            if let key = item.key as? NSNumber {
                switch key.uint32Value {

                // trkn: (number, total) binary pair, or a plain integer.
                case 0x74726B6E:
                    trackNumber = trackNumber ?? mp4TrackOrDisc(value)

                // disk  — disc number, same layouts as trkn
                case 0x6469736B:
                    discNumber = discNumber ?? mp4TrackOrDisc(value)

                // ©gen — free-text genre
                case 0xA967656E:
                    if let raw = value as? String, !raw.isEmpty {
                        genre = raw
                    }

                // gnre: 1-based ID3 genre index, used only when no ©gen text exists (©gen wins regardless of atom order).
                case 0x676E7265:
                    if let raw = value as? String, !raw.isEmpty {
                        genre = raw
                    } else if genre == "Unknown Genre", let index = mp4Integer(value), index >= 1, index <= id3Genres.count {
                        genre = id3Genres[index - 1]
                    }

                // ©cmt — comment
                case 0xA9636D74:
                    comment = comment ?? (value as? String)

                // ©day — release date / year
                case 0xA9646179:
                    year = year ?? (value as? String)

                // ©wrt — composer
                case 0xA9777274:
                    composer = composer ?? (value as? String)

                // aART — album artist
                case 0x61415254:
                    albumArtist = albumArtist ?? (value as? String)

                // ©grp (Music app) or grup (AVFoundation's grouping identifier).
                case 0xA9677270, 0x67727570:
                    grouping = grouping ?? (value as? String)

                // cpil — compilation flag
                case 0x6370696C:
                    if let num = value as? NSNumber {
                        compilation = compilation || num.intValue != 0
                    } else if let data = value as? Data, let first = data.first {
                        compilation = compilation || first != 0
                    }

                // tmpo — beats per minute
                case 0x746D706F:
                    bpm = bpm ?? mp4Integer(value)

                default:
                    break
                }
            }
        }

        // FLAC and WAV tags aren't mapped above; values found here replace the filename/"Unknown" placeholders.
        if let embedded = EmbeddedTagReader.read(from: url) {
            title = embedded.title ?? title
            artist = embedded.artist ?? artist
            album = embedded.album ?? album
            genre = embedded.genre ?? genre
            year = embedded.year ?? year
            composer = embedded.composer ?? composer
            comment = embedded.comment ?? comment
            albumArtist = embedded.albumArtist ?? albumArtist
            grouping = embedded.grouping ?? grouping
            trackNumber = embedded.trackNumber ?? trackNumber
            discNumber = embedded.discNumber ?? discNumber
            bpm = embedded.bpm ?? bpm
            compilation = embedded.compilation ?? compilation
            artworkData = artworkData ?? embedded.artworkData
        }

        return Song(
            url: url,
            title: title,
            artist: artist,
            album: album,
            year: year,
            genre: genre,
            trackNumber: trackNumber,
            discNumber: discNumber,
            composer: composer,
            comment: comment,
            albumArtist: albumArtist,
            grouping: grouping,
            compilation: compilation,
            bpm: bpm,
            duration: duration,
            artworkData: artworkData,
            dateAdded: dateAdded
        )
    }
}

// "03/12" gives (3, 12); "03" gives (3, nil).
private func parseLeadingIntPair(_ string: String?) -> (Int?, Int?) {
    guard let s = string?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return (nil, nil) }
    let parts = s.components(separatedBy: "/")
    let number = Int(parts[0].trimmingCharacters(in: .whitespaces))
    let total = parts.count > 1 ? Int(parts[1].trimmingCharacters(in: .whitespaces)) : nil
    return (number, total)
}

// MP4 integer atoms arrive as a number or as raw big-endian bytes.
private func mp4Integer(_ value: Any?) -> Int? {
    if let number = value as? NSNumber { return number.intValue }
    if let data = value as? Data, (1...8).contains(data.count) {
        return data.reduce(0) { ($0 << 8) | Int($1) }
    }
    return nil
}

// Apple's apps write a binary (reserved, number, total) record; some taggers write a plain integer.
private func mp4TrackOrDisc(_ value: Any?) -> Int? {
    if let data = value as? Data, data.count >= 4 { return parseMP4Pair(data)?.0 }
    return mp4Integer(value)
}

private func parseMP4Pair(_ data: Data?) -> (Int, Int)? {
    guard let data = data, data.count >= 4 else { return nil }
    // Bytes 0-1 are padding; bytes 2-3 = track/disc number; bytes 4-5 = total (if present)
    let number = Int(data[2]) << 8 | Int(data[3])
    return number > 0 ? (number, data.count >= 6 ? Int(data[4]) << 8 | Int(data[5]) : 0) : nil
}

private func parseID3Genre(_ raw: String) -> String {
    if raw.hasPrefix("("), let close = raw.firstIndex(of: ")") {
        let code = String(raw[raw.index(after: raw.startIndex)..<close])
        if let index = Int(code), index < id3Genres.count {
            return id3Genres[index]
        }
    }
    if let index = Int(raw), index < id3Genres.count {
        return id3Genres[index]
    }
    return raw
}

private let id3Genres: [String] = [
    "Blues","Classic Rock","Country","Dance","Disco","Funk","Grunge","Hip-Hop",
    "Jazz","Metal","New Age","Oldies","Other","Pop","R&B","Rap","Reggae","Rock",
    "Techno","Industrial","Alternative","Ska","Death Metal","Pranks","Soundtrack",
    "Euro-Techno","Ambient","Trip-Hop","Vocal","Jazz+Funk","Fusion","Trance",
    "Classical","Instrumental","Acid","House","Game","Sound Clip","Gospel","Noise",
    "AlternRock","Bass","Soul","Punk","Space","Meditative","Instrumental Pop","K-Pop",
    "Instrumental Rock","Ethnic","Gothic","Darkwave","Techno-Industrial","Electronic",
    "Pop-Folk","Eurodance","Dream","Southern Rock","Comedy","Cult","Gangsta","Top 40",
    "Christian Rap","Pop/Funk","Jungle","Native American","Cabaret","New Wave",
    "Psychedelic","Rave","Showtunes","Trailer","Lo-Fi","Tribal","Acid Punk",
    "Acid Jazz","Polka","Retro","Musical","Rock & Roll","Hard Rock","Video Game"
]
