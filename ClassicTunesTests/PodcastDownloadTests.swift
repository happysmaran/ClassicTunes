import Foundation
import Testing
@testable import ClassicTunes

@MainActor
struct PodcastDownloadTests {
    private func episode(_ id: String = "ep-1") -> PodcastEpisode {
        PodcastEpisode(id: id, title: "T", summary: "", published: nil, duration: nil, audioURL: "https://example.com/audio")
    }

    private func makeDownloads(status: Int = 200, mime: String = "audio/mpeg") throws -> (PodcastDownloads, URL) {
        let folder = try makeScratchDirectory("Downloads")
        let scratch = try makeScratchDirectory("DownloadTemp")
        let downloads = PodcastDownloads(folder: folder.appendingPathComponent("files"), fetch: { url in
            let temp = scratch.appendingPathComponent(UUID().uuidString)
            try Data("audio".utf8).write(to: temp)
            return (temp, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": mime])!)
        })
        return (downloads, folder.appendingPathComponent("files"))
    }

    private func waitUntilSettled(_ downloads: PodcastDownloads, _ episode: PodcastEpisode) async {
        for _ in 0..<200 where downloads.states[episode.id] == .downloading {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func downloadedEpisodeIsStoredAndFound() async throws {
        let (downloads, folder) = try makeDownloads()
        let ep = episode()
        downloads.download(ep)
        await waitUntilSettled(downloads, ep)
        let file = try #require(downloads.localURL(for: ep))
        #expect(file.pathExtension == "mp3")
        #expect(file.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL)
        #expect(try Data(contentsOf: file) == Data("audio".utf8))
    }

    @Test func downloadsSurviveARelaunch() async throws {
        let (downloads, folder) = try makeDownloads()
        let ep = episode()
        downloads.download(ep)
        await waitUntilSettled(downloads, ep)
        let reopened = PodcastDownloads(folder: folder, fetch: { _ in throw URLError(.cancelled) })
        #expect(reopened.isDownloaded(ep))
    }

    @Test func serverErrorsAreReportedNotStored() async throws {
        let (downloads, _) = try makeDownloads(status: 404)
        let ep = episode()
        downloads.download(ep)
        await waitUntilSettled(downloads, ep)
        #expect(!downloads.isDownloaded(ep))
        if case .failed = downloads.states[ep.id] {} else { Issue.record("expected a failed state") }
    }

    @Test func removingDeletesTheFile() async throws {
        let (downloads, _) = try makeDownloads()
        let ep = episode()
        downloads.download(ep)
        await waitUntilSettled(downloads, ep)
        let file = try #require(downloads.localURL(for: ep))
        downloads.remove([ep])
        #expect(!downloads.isDownloaded(ep))
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func extensionFollowsContentTypeThenAddress() {
        let plain = URL(string: "https://example.com/redirect?id=1")!
        #expect(PodcastDownloads.fileExtension(for: plain, mimeType: "audio/x-m4a") == "m4a")
        #expect(PodcastDownloads.fileExtension(for: plain, mimeType: "audio/ogg") == "ogg")
        #expect(PodcastDownloads.fileExtension(for: URL(string: "https://example.com/a.opus")!, mimeType: "application/octet-stream") == "opus")
        #expect(PodcastDownloads.fileExtension(for: plain, mimeType: nil) == "mp3")
    }
}
