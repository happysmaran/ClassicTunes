import Foundation
import AppKit
import Combine
import PDFKit
import CryptoKit

// Books live in their own folder, like videos: they are usually kept apart from music, and the
// sandbox grants access per folder.
@MainActor
final class BookLibrary: ObservableObject {
    @Published private(set) var items: [BookItem] = []
    @Published private(set) var isScanning = false
    @Published private(set) var hasFolder = false

    static let bookmarkKey = "bookFolderBookmark"
    private var access: URL?
    private var edits = BookMetadataStore.load()

    init() { restore() }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Choose", defaultValue: "Choose")
        panel.message = String(localized: "Choose the folder that contains your books.", defaultValue: "Choose the folder that contains your books.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        access?.stopAccessingSecurityScopedResource()
        guard url.startAccessingSecurityScopedResource() else { return }
        access = url
        hasFolder = true
        saveBookmark(for: url)
        rescan()
    }

    func rescan() {
        guard let folder = access, !isScanning else { return }
        isScanning = true
        Task {
            let found = await BookScanner.scan(folderURL: folder)
            items = found.map { item in edits[item.id].map(item.applying) ?? item }
            isScanning = false
        }
    }

    // Edits are layered over the scanned values so a rescan never loses them.
    func update(_ item: BookItem, with edit: BookMetadataEdit) {
        var combined = edits[item.id] ?? BookMetadataEdit()
        if let value = edit.title { combined.title = value }
        if let value = edit.author { combined.author = value }
        if let value = edit.year { combined.year = value }
        edits[item.id] = combined.isEmpty ? nil : combined
        BookMetadataStore.save(edits)
        rescan()
    }

    func revert(_ item: BookItem) {
        guard edits[item.id] != nil else { return }
        edits[item.id] = nil
        BookMetadataStore.save(edits)
        rescan()
    }

    private func restore() {
        guard let data = UserDefaults.standard.data(forKey: Self.bookmarkKey) else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale),
              url.startAccessingSecurityScopedResource() else { return }
        access = url
        hasFolder = true
        if stale { saveBookmark(for: url) }
        rescan()
    }

    private func saveBookmark(for url: URL) {
        guard let data = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) else { return }
        UserDefaults.standard.set(data, forKey: Self.bookmarkKey)
    }
}

// Reads only container headers and metadata, so a large shelf scans quickly.
nonisolated enum BookScanner {
    static let allowedExtensions: Set<String> = ["epub", "pdf"]

    static func scan(folderURL: URL) async -> [BookItem] {
        let files = await Task.detached(priority: .userInitiated) { enumerate(folderURL) }.value
        var results: [BookItem] = []
        await withTaskGroup(of: BookItem?.self) { group in
            var next = 0
            func launchNext() {
                guard next < files.count else { return }
                let file = files[next]
                next += 1
                group.addTask(priority: .userInitiated) { load(file.url, added: file.added) }
            }
            for _ in 0..<min(8, files.count) { launchNext() }
            while let item = await group.next() {
                if let item { results.append(item) }
                launchNext()
            }
        }
        return results.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private static func enumerate(_ folder: URL) -> [(url: URL, added: Date)] {
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles]
        ) else { return [] }
        var files: [(URL, Date)] = []
        while let url = enumerator.nextObject() as? URL {
            guard allowedExtensions.contains(url.pathExtension.lowercased()) else { continue }
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
            files.append((url, created))
        }
        return files
    }

    // A book whose container cannot be read is skipped instead of listed as something that cannot open.
    static func load(_ url: URL, added: Date) -> BookItem? {
        guard let format = BookFormat(url: url) else { return nil }
        let stem = url.deletingPathExtension().lastPathComponent
        switch format {
        case .epub:
            guard let archive = try? ZipArchive(url: url), let package = EPUBPackage.open(archive), !package.spine.isEmpty else { return nil }
            return BookItem(url: url, title: package.title ?? stem, author: package.author ?? "", year: package.year, format: .epub, dateAdded: added)
        case .pdf:
            guard let document = PDFDocument(url: url), document.pageCount > 0 else { return nil }
            let attributes = document.documentAttributes
            let title = (attributes?[PDFDocumentAttribute.titleAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let author = (attributes?[PDFDocumentAttribute.authorAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return BookItem(url: url, title: (title?.isEmpty == false ? title! : stem), author: author ?? "", year: nil, format: .pdf, dateAdded: added)
        }
    }
}

// Covers are pulled from the books themselves and cached in the system Caches folder, which macOS
// may clear; a missing cover is simply produced again.
@MainActor
final class BookCovers {
    static let shared = BookCovers()

    private let memory = NSCache<NSString, NSImage>()
    private let directory: URL? = {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let folder = caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "ClassicTunes", isDirectory: true)
            .appendingPathComponent("BookCovers", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    func image(for item: BookItem) async -> NSImage? {
        let name = Self.fileName(for: item)
        if let cached = memory.object(forKey: name as NSString) { return cached }
        let file = directory?.appendingPathComponent(name)
        if let file, let data = try? Data(contentsOf: file), let image = NSImage(data: data) {
            memory.setObject(image, forKey: name as NSString)
            return image
        }
        let url = item.url, format = item.format
        guard let data = await Task.detached(priority: .utility, operation: { Self.coverData(url: url, format: format) }).value,
              let image = NSImage(data: data) else { return nil }
        memory.setObject(image, forKey: name as NSString)
        if let file { try? data.write(to: file, options: .atomic) }
        return image
    }

    // Keyed by path and size so a replaced book gets a fresh cover.
    private static func fileName(for item: BookItem) -> String {
        let size = (try? item.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        let digest = SHA256.hash(data: Data("\(item.url.path)|\(size)".utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined() + ".img"
    }

    private nonisolated static func coverData(url: URL, format: BookFormat) -> Data? {
        switch format {
        case .epub:
            guard let archive = try? ZipArchive(url: url), let package = EPUBPackage.open(archive),
                  let path = package.coverPath else { return nil }
            return try? archive.data(for: path)
        case .pdf:
            guard let page = PDFDocument(url: url)?.page(at: 0) else { return nil }
            let image = page.thumbnail(of: CGSize(width: 480, height: 640), for: .mediaBox)
            guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
            return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
        }
    }
}
