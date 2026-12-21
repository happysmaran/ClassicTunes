import Foundation
import Testing
@testable import ClassicTunes

@MainActor
struct PodcastProgressTests {
    private func makeStore() throws -> (PodcastProgressStore, URL) {
        let file = try makeScratchDirectory("Progress").appendingPathComponent("progress.json")
        return (PodcastProgressStore(fileURL: file), file)
    }

    @Test func resumesFromTheLastPosition() throws {
        let (store, _) = try makeStore()
        store.record(id: "a", position: 600, duration: 3600)
        #expect(store.resumePosition(for: "a") == 600)
        #expect(!store.isPlayed("a"))
    }

    @Test func tooEarlyToResume() throws {
        let (store, _) = try makeStore()
        store.record(id: "a", position: 4, duration: 3600)
        #expect(store.resumePosition(for: "a") == nil)
        #expect(store.resumePosition(for: "unknown") == nil)
    }

    @Test func nearTheEndCountsAsPlayed() throws {
        let (store, _) = try makeStore()
        store.record(id: "a", position: 3590, duration: 3600)
        #expect(store.isPlayed("a"))
        #expect(store.resumePosition(for: "a") == nil)
    }

    @Test func placeholderDurationNeverMarksPlayed() throws {
        let (store, _) = try makeStore()
        store.record(id: "a", position: 5, duration: 1)
        #expect(!store.isPlayed("a"))
    }

    @Test func replayingDoesNotClearPlayed() throws {
        let (store, _) = try makeStore()
        store.finish(id: "a")
        store.record(id: "a", position: 120, duration: 3600)
        #expect(store.isPlayed("a"))
    }

    @Test func markingUnplayedStartsOver() throws {
        let (store, _) = try makeStore()
        store.finish(id: "a")
        store.setPlayed("a", false)
        #expect(!store.isPlayed("a"))
        #expect(store.resumePosition(for: "a") == nil)
    }

    @Test func historySurvivesARelaunch() throws {
        let (store, file) = try makeStore()
        store.record(id: "a", position: 900, duration: 3600)
        store.flush()
        let reopened = PodcastProgressStore(fileURL: file)
        #expect(reopened.resumePosition(for: "a") == 900)
    }
}
