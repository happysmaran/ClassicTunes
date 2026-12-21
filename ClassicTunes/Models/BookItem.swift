import Foundation

nonisolated enum BookFormat: String, Codable, CaseIterable {
    case epub
    case pdf

    init?(url: URL) {
        self.init(rawValue: url.pathExtension.lowercased())
    }

    var label: String { rawValue.uppercased() }
}

nonisolated struct BookItem: Identifiable, Hashable {
    var id: String { url.path }
    let url: URL
    var title: String
    var author: String
    var year: Int?
    var format: BookFormat
    var dateAdded: Date

    var sortYear: Int { year ?? 0 }
}

// Carries a path rather than a `BookItem` because window scenes require a Codable value.
nonisolated struct BookReadRequest: Codable, Hashable {
    var path: String
    var title: String
}
