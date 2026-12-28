import Foundation

// Corrections to a book's title, author or year, kept beside the library because EPUB and PDF
// metadata is not rewritten in place; rewriting a whole book to fix a title risks damaging it.
nonisolated struct BookMetadataEdit: Codable, Equatable {
    var title: String?
    var author: String?
    var year: Int?

    var isEmpty: Bool { title == nil && author == nil && year == nil }
}

extension BookItem {
    nonisolated func applying(_ edit: BookMetadataEdit) -> BookItem {
        var copy = self
        if let title = edit.title { copy.title = title }
        if let author = edit.author { copy.author = author }
        if let year = edit.year { copy.year = year }
        return copy
    }
}

nonisolated enum BookMetadataStore {
    private static var fileURL: URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let folder = support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "ClassicTunes", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("BookMetadata.json")
    }

    static func load() -> [String: BookMetadataEdit] {
        guard let fileURL, let data = try? Data(contentsOf: fileURL),
              let edits = try? JSONDecoder().decode([String: BookMetadataEdit].self, from: data) else { return [:] }
        return edits
    }

    static func save(_ edits: [String: BookMetadataEdit]) {
        guard let fileURL, let data = try? JSONEncoder().encode(edits) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
