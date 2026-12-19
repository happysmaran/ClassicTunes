import Foundation
import CryptoKit

// The preserved click wheel game collection is one archive on GitHub, so it can't be fetched game by game.
// The size and hash are pinned so a replaced or corrupted release is never unpacked.
nonisolated enum GameCollection {
    enum Phase: Equatable {
        case downloading(Double)
        case verifying
        case extracting
    }

    static let url = URL(string: "https://github.com/Olsro/ipodclickwheelgamespreservationproject/releases/download/version16/iPod.Games.Files.7z")!
    static let size: Int64 = 1_800_542_124
    static let sha256 = "c532208b700e10edf621ec65cf188d546a2a4f043106bad3dd53caf9ed14df06"

    // The archive is about 1.8 GB and unpacks to under 4 GB; both exist at once during extraction.
    static let requiredFreeBytes: Int64 = 6 * 1024 * 1024 * 1024

    // Inside the archive: "iPod Games Files/<group>/iPod_Control/Games_RO/<GUID>".
    private static let archiveRoot = "iPod Games Files"

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("GameCollection", isDirectory: true)
    }
    static var filesFolder: URL { folder.appendingPathComponent("files", isDirectory: true) }
    static var isDownloaded: Bool { FileManager.default.fileExists(atPath: filesFolder.path) }

    static func fetch(progress: @escaping @Sendable (Phase) -> Void) async throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let free = (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
        if let free, free < requiredFreeBytes {
            throw GameFailure(message: String(localized: "The game collection needs about \(ByteCountFormatter.string(fromByteCount: requiredFreeBytes, countStyle: .file)) of free space on this Mac."))
        }

        let archive = folder.appendingPathComponent("iPod.Games.Files.7z")
        if !isVerified(archive) {
            try await GameArchiveDownloader(destination: archive) { progress(.downloading($0)) }.download(from: url)
            progress(.verifying)
            guard isVerified(archive) else {
                try? fm.removeItem(at: archive)
                throw GameFailure(message: String(localized: "The downloaded game archive failed verification."))
            }
        }

        progress(.extracting)
        let work = folder.appendingPathComponent(".extract-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        try await Task.detached { try extract(archive, to: work) }.value

        let prepared = work.appendingPathComponent(archiveRoot, isDirectory: true)
        guard fm.fileExists(atPath: prepared.path) else {
            throw GameFailure(message: String(localized: "The game archive didn't contain the expected folders."))
        }
        if fm.fileExists(atPath: filesFolder.path) { try fm.removeItem(at: filesFolder) }
        try fm.moveItem(at: prepared, to: filesFolder)
        try? fm.removeItem(at: archive)
        return filesFolder
    }

    private static func isVerified(_ archive: URL) -> Bool {
        let attributes = try? FileManager.default.attributesOfItem(atPath: archive.path)
        guard (attributes?[.size] as? NSNumber)?.int64Value == size else { return false }
        return (try? sha256Hex(of: archive)) == sha256
    }

    private static func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let finished: Bool = try autoreleasepool {
                guard let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty else { return true }
                hasher.update(data: chunk)
                return false
            }
            if finished { break }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // The system bsdtar reads 7z and refuses paths that escape the destination folder.
    private static func extract(_ archive: URL, to folder: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
        process.arguments = ["-xf", archive.path, "-C", folder.path]
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let text = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw GameFailure(message: String(localized: "Unpacking the game archive failed. \(String(text.prefix(200)))"))
        }
    }
}

// Redirects are checked because release downloads hop to a CDN host and must not leave GitHub's.
nonisolated final class GameArchiveDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private static let trustedHosts: Set<String> = [
        "github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com",
    ]

    private let destination: URL
    private let onProgress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var session: URLSession?
    private var moveError: Error?

    init(destination: URL, onProgress: @escaping @Sendable (Double) -> Void) {
        self.destination = destination
        self.onProgress = onProgress
    }

    func download(from url: URL) async throws {
        guard Self.isTrusted(url) else { throw GameFailure(message: String(localized: "Untrusted game download address.")) }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
                lock.lock()
                self.continuation = continuation
                self.session = session
                lock.unlock()
                if Task.isCancelled { session.invalidateAndCancel() }
                session.downloadTask(with: url).resume()
            }
        } onCancel: {
            lock.lock()
            let session = self.session
            lock.unlock()
            session?.invalidateAndCancel()
        }
    }

    private static func isTrusted(_ url: URL) -> Bool {
        url.scheme == "https" && url.host.map(trustedHosts.contains) == true
    }

    private func finish(_ error: Error?) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        if let error { continuation?.resume(throwing: error) } else { continuation?.resume() }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        onProgress(min(Double(totalBytesWritten) / Double(GameCollection.size), 1))
    }

    // The temporary file is deleted when this returns, so it has to be moved here.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else {
            moveError = GameFailure(message: String(localized: "The download server returned an error."))
            return
        }
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            moveError = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish(error ?? moveError)
        session.finishTasksAndInvalidate()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map(Self.isTrusted) == true ? request : nil)
    }
}
