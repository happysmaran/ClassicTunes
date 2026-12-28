import Foundation

// Reads podcast RSS and Atom feeds. Feeds in the wild are inconsistent, so every field is optional
// except the audio address, without which an item is not an episode.
nonisolated enum PodcastFeed {
    struct Parsed {
        var title = ""
        var author = ""
        var artworkURL: String?
        var episodes: [PodcastEpisode] = []
    }

    /// Returns nil when the data is not a feed with a title or any episodes.
    static func parse(_ data: Data) -> Parsed? {
        let delegate = FeedParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        let result = delegate.result
        return result.title.isEmpty && result.episodes.isEmpty ? nil : result
    }

    /// Accepts "1:02:03", "12:30" and plain seconds, the three forms feeds use.
    static func parseDuration(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        var total = 0.0
        for part in parts {
            guard let value = Double(part.trimmingCharacters(in: .whitespaces)), value >= 0 else { return nil }
            total = total * 60 + value
        }
        return total
    }

    static func parseDate(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz", "dd MMM yyyy HH:mm:ss Z",
                       "EEE, dd MMM yyyy HH:mm Z", "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mm:ssZZZZZ"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) { return date }
        }
        // Atom dates are ISO 8601, and many carry fractional seconds the fixed formats above reject.
        let iso = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [[.withInternetDateTime, .withFractionalSeconds], [.withInternetDateTime]] {
            iso.formatOptions = options
            if let date = iso.date(from: trimmed) { return date }
        }
        return nil
    }

    // Show notes are often HTML; the episode list only needs readable text.
    static func plainText(_ html: String) -> String {
        var text = html.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        for (entity, character) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'")] {
            text = text.replacingOccurrences(of: entity, with: character)
        }
        return text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private nonisolated final class FeedParserDelegate: NSObject, XMLParserDelegate {
    private(set) var result = PodcastFeed.Parsed()

    private struct Item {
        var title = ""
        var guid = ""
        var audio = ""
        var description = ""
        var summary = ""
        var date = ""
        var duration = ""
    }

    private var path: [String] = []
    private var text = ""
    private var item: Item?

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        path.append(elementName)
        text = ""
        switch elementName {
        case "item", "entry":
            item = Item()
        case "enclosure":
            if item != nil, let url = attributeDict["url"] { item?.audio = url }
        case "link":
            // Atom carries the audio as a link, where RSS uses an enclosure element.
            if item != nil, attributeDict["rel"] == "enclosure", let href = attributeDict["href"], item?.audio.isEmpty == true {
                item?.audio = href
            }
        case "itunes:image":
            if item == nil, let href = attributeDict["href"], !href.isEmpty { result.artworkURL = href }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        text += String(decoding: CDATABlock, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { path.removeLast(); text = "" }

        if elementName == "item" || elementName == "entry" {
            if let finished = item, !finished.audio.isEmpty {
                let notes = finished.summary.isEmpty ? finished.description : finished.summary
                result.episodes.append(PodcastEpisode(
                    id: finished.guid.isEmpty ? finished.audio : finished.guid,
                    title: finished.title.isEmpty ? finished.audio : finished.title,
                    summary: PodcastFeed.plainText(notes),
                    published: PodcastFeed.parseDate(finished.date),
                    duration: PodcastFeed.parseDuration(finished.duration),
                    audioURL: finished.audio
                ))
            }
            item = nil
            return
        }

        if item != nil {
            switch elementName {
            case "title": if item?.title.isEmpty == true { item?.title = value }
            case "guid", "id": item?.guid = value
            case "description": item?.description = value
            case "itunes:summary": item?.summary = value
            // Atom's summary and content play the part of RSS's description.
            case "summary", "content": if item?.description.isEmpty == true { item?.description = value }
            case "pubDate", "published": item?.date = value
            case "updated": if item?.date.isEmpty == true { item?.date = value }
            case "itunes:duration": item?.duration = value
            default: break
            }
            return
        }

        switch path {
        case ["rss", "channel", "title"]: result.title = value
        case ["rss", "channel", "itunes:author"]: result.author = value
        case ["rss", "channel", "image", "url"]: if result.artworkURL == nil, !value.isEmpty { result.artworkURL = value }
        case ["feed", "title"]: result.title = value
        case ["feed", "author", "name"]: result.author = value
        case ["feed", "logo"], ["feed", "icon"]: if result.artworkURL == nil, !value.isEmpty { result.artworkURL = value }
        default: break
        }
    }
}

// Apple's podcast directory; it is public and needs no key.
nonisolated enum PodcastSearch {
    struct Result: Identifiable, Equatable {
        var id: String { feedURL }
        var name: String
        var author: String
        var feedURL: String
        var artworkURL: String?
    }

    static func searchURL(for term: String) -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "media", value: "podcast"),
            URLQueryItem(name: "entity", value: "podcast"),
            URLQueryItem(name: "limit", value: "25"),
            URLQueryItem(name: "term", value: term)
        ]
        return components?.url
    }

    static func parse(_ data: Data) -> [Result] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["results"] as? [[String: Any]] else { return [] }
        return items.compactMap { entry in
            // A result without a feed cannot be subscribed to.
            guard let feed = entry["feedUrl"] as? String, !feed.isEmpty else { return nil }
            return Result(
                name: entry["collectionName"] as? String ?? feed,
                author: entry["artistName"] as? String ?? "",
                feedURL: feed,
                artworkURL: (entry["artworkUrl600"] as? String) ?? (entry["artworkUrl100"] as? String)
            )
        }
    }
}
