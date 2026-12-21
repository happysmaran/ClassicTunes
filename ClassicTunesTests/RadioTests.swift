import Foundation
import Testing
@testable import ClassicTunes

@MainActor
struct RadioTests {
    private func makeStore() throws -> RadioStore {
        RadioStore(fileURL: try makeScratchDirectory("Radio").appendingPathComponent("stations.json"))
    }

    @Test func plainListKeepsOnlyHTTPLines() {
        let text = "\u{FEFF}http://a.example/live\r\n\r\nnot a url\nftp://b.example/x\nhttps://c.example/stream?x=1\n"
        let parsed = RadioStore.parse(text)
        #expect(parsed.map(\.url.absoluteString) == ["http://a.example/live", "https://c.example/stream?x=1"])
        #expect(parsed.allSatisfy { $0.name == nil })
    }

    @Test func m3uTitlesAttachToTheFollowingURL() {
        let text = "#EXTM3U\n#EXTINF:-1,Jazz FM\nhttp://j.example/a\nhttp://k.example/b\n"
        let parsed = RadioStore.parse(text)
        #expect(parsed.map(\.name) == ["Jazz FM", nil])
    }

    @Test func plsEntriesAreRead() {
        let text = "[playlist]\nFile1=http://p.example/one\nTitle1=One\nNumberOfEntries=1\n"
        #expect(RadioStore.parse(text).map(\.url.absoluteString) == ["http://p.example/one"])
    }

    @Test func duplicateLinesAreCollapsed() {
        #expect(RadioStore.parse("http://a.example/x\nhttp://a.example/x\n").count == 1)
    }

    @Test func importSkipsStationsAlreadySaved() throws {
        let store = try makeStore()
        #expect(store.add(name: "Mine", urlString: "http://a.example/x"))
        #expect(store.importText("http://a.example/x\nhttp://b.example/y\n") == 1)
        #expect(store.stations.map(\.name) == ["Mine", "b.example"])
    }

    @Test func invalidAndDuplicateAddressesAreRejected() throws {
        let store = try makeStore()
        #expect(!store.add(name: "x", urlString: "not a url"))
        #expect(!store.add(name: "x", urlString: "file:///tmp/a.mp3"))
        #expect(store.add(name: "", urlString: " https://a.example/s "))
        #expect(!store.add(name: "again", urlString: "https://a.example/s"))
        #expect(store.stations.first?.name == "a.example")
    }

    @Test func stationsSurviveARelaunch() throws {
        let folder = try makeScratchDirectory("Radio")
        let file = folder.appendingPathComponent("stations.json")
        let first = RadioStore(fileURL: file)
        first.add(name: "One", urlString: "http://a.example/x")
        let second = RadioStore(fileURL: file)
        #expect(second.stations.map(\.name) == ["One"])
    }

    @Test func editingCannotCollideWithAnotherStation() throws {
        let store = try makeStore()
        store.add(name: "A", urlString: "http://a.example/x")
        store.add(name: "B", urlString: "http://b.example/y")
        let b = try #require(store.stations.last)
        #expect(!store.update(b.id, name: "B", urlString: "http://a.example/x"))
        #expect(store.update(b.id, name: "B2", urlString: "http://b.example/z"))
        #expect(store.stations.last?.name == "B2")
    }
}
