import AppKit
import CryptoKit
import ImageIO

// Content-addressed on-disk artwork. A song holds only an `artworkKey` (a hash of the image bytes), so
// identical artwork is stored once however many songs, playlists and drag payloads reference it.
nonisolated final class ArtworkStore: @unchecked Sendable {

    static let shared = ArtworkStore()

    private let directory: URL?

    // Cost-limited so memory stays bounded for any library size.
    private let dataCache = NSCache<NSString, NSData>()
    private let imageCache = NSCache<NSString, NSImage>()

    init(directory: URL? = ArtworkStore.defaultDirectory) {
        self.directory = directory
        dataCache.totalCostLimit = 64 * 1024 * 1024
        imageCache.totalCostLimit = 128 * 1024 * 1024
        if let directory {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    static var defaultDirectory: URL? {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let bundleID = Bundle.main.bundleIdentifier ?? "ClassicTunes"
        return appSupport
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("Artwork", isDirectory: true)
    }


    @discardableResult
    func store(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        let key = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        dataCache.setObject(data as NSData, forKey: key as NSString, cost: data.count)
        if let url = fileURL(for: key), !FileManager.default.fileExists(atPath: url.path) {
            try? data.write(to: url, options: .atomic)
        }
        return key
    }

    func contains(_ key: String) -> Bool {
        if dataCache.object(forKey: key as NSString) != nil { return true }
        guard let url = fileURL(for: key) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    func data(for key: String) -> Data? {
        if let cached = dataCache.object(forKey: key as NSString) { return cached as Data }
        guard let url = fileURL(for: key), let data = try? Data(contentsOf: url) else { return nil }
        dataCache.setObject(data as NSData, forKey: key as NSString, cost: data.count)
        return data
    }

    func image(for key: String) -> NSImage? {
        let cacheKey = key as NSString
        if let cached = imageCache.object(forKey: cacheKey) { return cached }
        guard let data = data(for: key), let image = NSImage(data: data) else { return nil }
        imageCache.setObject(image, forKey: cacheKey, cost: data.count)
        return image
    }

    // Downscaled for grids and lists so a screenful of covers isn't a screenful of full-size decodes.
    func thumbnail(for key: String, maxPixelSize: Int) -> NSImage? {
        let cacheKey = "\(key)@\(maxPixelSize)" as NSString
        if let cached = imageCache.object(forKey: cacheKey) { return cached }
        guard let data = data(for: key), let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        imageCache.setObject(image, forKey: cacheKey, cost: cgImage.width * cgImage.height * 4)
        return image
    }


    // Deletes stored images no song references. Files newer than `minimumAge` are kept so artwork just
    // written by a scan or edit that `referenced` doesn't know about yet isn't deleted underneath it.
    // Returns the number of files deleted.
    @discardableResult
    func prune(keeping referenced: Set<String>, minimumAge: TimeInterval = 24 * 60 * 60) -> Int {
        guard let directory,
              let files = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.contentModificationDateKey]
              ) else { return 0 }

        let cutoff = Date().addingTimeInterval(-minimumAge)
        var removed = 0
        for file in files {
            let key = file.lastPathComponent
            guard !referenced.contains(key) else { continue }
            // If the age can't be determined, leave the file alone.
            guard let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                  modified < cutoff else { continue }
            if (try? FileManager.default.removeItem(at: file)) != nil {
                dataCache.removeObject(forKey: key as NSString)
                imageCache.removeObject(forKey: key as NSString)
                removed += 1
            }
        }
        return removed
    }

    private func fileURL(for key: String) -> URL? {
        directory?.appendingPathComponent(key)
    }
}
