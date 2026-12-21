import AVFoundation
import AppKit
import CryptoKit

// Thumbnails are frames pulled from the video itself, cached on disk so scrolling a grid after the
// first visit never reopens the files. Held in the system Caches folder, which macOS may clear;
// a missing thumbnail is simply generated again.
@MainActor
final class VideoThumbnails {
    static let shared = VideoThumbnails()

    private let memory = NSCache<NSString, NSImage>()
    private let directory: URL? = {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let bundleID = Bundle.main.bundleIdentifier ?? "ClassicTunes"
        let folder = caches.appendingPathComponent(bundleID, isDirectory: true).appendingPathComponent("VideoThumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    func image(for item: VideoItem) async -> NSImage? {
        let name = Self.fileName(for: item)
        if let cached = memory.object(forKey: name as NSString) { return cached }

        let file = directory?.appendingPathComponent(name)
        if let file, let data = try? Data(contentsOf: file), let image = NSImage(data: data) {
            memory.setObject(image, forKey: name as NSString)
            return image
        }

        guard let cgImage = await Self.renderFrame(url: item.url, duration: item.duration) else { return nil }
        let image = NSImage(cgImage: cgImage, size: .zero)
        memory.setObject(image, forKey: name as NSString)
        if let file,
           let jpeg = NSBitmapImageRep(cgImage: cgImage).representation(using: .jpeg, properties: [.compressionFactor: 0.8]) {
            try? jpeg.write(to: file, options: .atomic)
        }
        return image
    }

    // Keyed by path and duration so a replaced file with different content gets a fresh frame.
    private static func fileName(for item: VideoItem) -> String {
        let digest = SHA256.hash(data: Data("\(item.url.path)|\(Int(item.duration))".utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined() + ".jpg"
    }

    // A frame a tenth of the way in, because the first seconds are often a black title card.
    private nonisolated static func renderFrame(url: URL, duration: Double) async -> CGImage? {
        #if canImport(Libmpv)
        if VideoFormats.needsMPV(url) { return await MPVPlayer.thumbnail(url, duration: duration) }
        #endif
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        let seconds = min(max(duration * 0.1, 1), 120)
        let time = CMTime(seconds: duration > 2 ? seconds : 0, preferredTimescale: 600)
        return try? await generator.image(at: time).image
    }
}
