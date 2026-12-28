import Foundation
import Testing
@testable import ClassicTunes

private let sampleFeed = """
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
  <channel>
    <title>The Show</title>
    <itunes:author>A. Host</itunes:author>
    <itunes:image href="https://example.com/art.jpg"/>
    <item>
      <title>Episode Two</title>
      <guid>ep-2</guid>
      <pubDate>Tue, 02 Jan 2024 10:00:00 +0000</pubDate>
      <itunes:duration>1:02:03</itunes:duration>
      <description><![CDATA[<p>Notes &amp; links</p>]]></description>
      <enclosure url="https://example.com/2.mp3" type="audio/mpeg" length="1"/>
    </item>
    <item>
      <title>Episode One</title>
      <pubDate>Mon, 01 Jan 2024 10:00:00 GMT</pubDate>
      <itunes:duration>754</itunes:duration>
      <enclosure url="https://example.com/1.mp3" type="audio/mpeg"/>
    </item>
    <item>
      <title>No audio here</title>
    </item>
  </channel>
</rss>
"""

struct PodcastTests {
    @Test func feedMetadataAndEpisodesAreRead() throws {
        let feed = try #require(PodcastFeed.parse(Data(sampleFeed.utf8)))
        #expect(feed.title == "The Show")
        #expect(feed.author == "A. Host")
        #expect(feed.artworkURL == "https://example.com/art.jpg")
        #expect(feed.episodes.map(\.title) == ["Episode Two", "Episode One"])
    }

    @Test func episodeFieldsAreParsed() throws {
        let feed = try #require(PodcastFeed.parse(Data(sampleFeed.utf8)))
        let first = feed.episodes[0]
        #expect(first.id == "ep-2")
        #expect(first.duration == 3723)
        #expect(first.summary == "Notes & links")
        #expect(first.published != nil)
        // Without a guid the audio address identifies the episode.
        #expect(feed.episodes[1].id == "https://example.com/1.mp3")
        #expect(feed.episodes[1].duration == 754)
        #expect(feed.episodes[1].published != nil)
    }

    @Test func atomFeedsAreRead() throws {
        let atom = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <title>Atom Show</title>
          <author><name>B. Host</name></author>
          <logo>https://example.com/logo.png</logo>
          <entry>
            <title>First</title>
            <id>tag:example.com,2024:1</id>
            <published>2024-01-02T10:00:00.250Z</published>
            <updated>2024-01-03T10:00:00Z</updated>
            <summary>Short notes</summary>
            <link rel="alternate" href="https://example.com/1"/>
            <link rel="enclosure" type="audio/mpeg" href="https://example.com/1.mp3"/>
          </entry>
          <entry><title>No audio</title><id>2</id></entry>
        </feed>
        """
        let feed = try #require(PodcastFeed.parse(Data(atom.utf8)))
        #expect(feed.title == "Atom Show")
        #expect(feed.author == "B. Host")
        #expect(feed.artworkURL == "https://example.com/logo.png")
        let episode = try #require(feed.episodes.first)
        #expect(feed.episodes.count == 1)
        #expect(episode.id == "tag:example.com,2024:1")
        #expect(episode.audioURL == "https://example.com/1.mp3")
        #expect(episode.summary == "Short notes")
        // The publication date wins over the later update date.
        #expect(episode.published == PodcastFeed.parseDate("2024-01-02T10:00:00.250Z"))
        #expect(episode.published != nil)
    }

    @Test func nonFeedDataIsRejected() {
        #expect(PodcastFeed.parse(Data("<html><body>hi</body></html>".utf8)) == nil)
        #expect(PodcastFeed.parse(Data("not xml".utf8)) == nil)
    }

    @Test func durationFormats() {
        #expect(PodcastFeed.parseDuration("12:30") == 750)
        #expect(PodcastFeed.parseDuration("90") == 90)
        #expect(PodcastFeed.parseDuration("1:00:00") == 3600)
        #expect(PodcastFeed.parseDuration("abc") == nil)
    }

    @Test func searchResultsSkipEntriesWithoutAFeed() {
        let json = """
        {"results":[{"collectionName":"A","artistName":"X","feedUrl":"https://a.example/feed","artworkUrl600":"https://a.example/a.jpg"},
                    {"collectionName":"B","artistName":"Y"}]}
        """
        let results = PodcastSearch.parse(Data(json.utf8))
        #expect(results.map(\.name) == ["A"])
        #expect(results.first?.artworkURL == "https://a.example/a.jpg")
    }

    @MainActor
    @Test func subscribingStoresTheShowAndItsEpisodes() async throws {
        let file = try makeScratchDirectory("Podcasts").appendingPathComponent("p.json")
        let store = PodcastStore(fileURL: file, fetch: { _ in Data(sampleFeed.utf8) })
        let show = try await store.subscribe(feedURLString: "https://example.com/feed.xml")
        #expect(show.title == "The Show")
        #expect(store.episodes[show.id]?.count == 2)

        // Subscribing twice returns the same show, and a relaunch keeps everything.
        let again = try await store.subscribe(feedURLString: "https://example.com/feed.xml")
        #expect(again.id == show.id)
        #expect(store.shows.count == 1)
        let reopened = PodcastStore(fileURL: file, fetch: { _ in Data() })
        #expect(reopened.shows.first?.title == "The Show")
        #expect(reopened.episodes[show.id]?.count == 2)
    }

    @MainActor
    @Test func unreadableFeedsAreNotSubscribed() async throws {
        let file = try makeScratchDirectory("Podcasts").appendingPathComponent("p.json")
        let store = PodcastStore(fileURL: file, fetch: { _ in Data("nope".utf8) })
        await #expect(throws: PodcastStore.StoreError.self) {
            try await store.subscribe(feedURLString: "https://example.com/feed.xml")
        }
        await #expect(throws: PodcastStore.StoreError.self) {
            try await store.subscribe(feedURLString: "ftp://example.com/feed.xml")
        }
        #expect(store.shows.isEmpty)
    }

    @MainActor
    @Test func failedRefreshKeepsCachedEpisodes() async throws {
        let file = try makeScratchDirectory("Podcasts").appendingPathComponent("p.json")
        let source = FeedSource()
        let store = PodcastStore(fileURL: file, fetch: { _ in await source.next() })
        let show = try await store.subscribe(feedURLString: "https://example.com/feed.xml")
        await source.setFailing()
        await store.refresh(show.id)
        #expect(store.episodes[show.id]?.count == 2)
    }
}

private actor FeedSource {
    private var failing = false
    func setFailing() { failing = true }
    func next() -> Data { failing ? Data("down".utf8) : Data(sampleFeed.utf8) }
}
