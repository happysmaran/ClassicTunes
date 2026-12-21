import Foundation
import Compression
import Testing
@testable import ClassicTunes

// Builds a ZIP in memory so the reader is tested without binary fixtures. Entries marked deflated
// use the system encoder, which produces the same raw deflate stream real archives hold.
private func makeZip(_ entries: [(name: String, data: Data, deflate: Bool)]) -> Data {
    func le16(_ value: Int) -> [UInt8] { [UInt8(value & 0xff), UInt8((value >> 8) & 0xff)] }
    func le32(_ value: Int) -> [UInt8] { le16(value & 0xffff) + le16((value >> 16) & 0xffff) }

    var body = Data()
    var directory = Data()
    for entry in entries {
        var stored = entry.data
        var method = 0
        if entry.deflate, !entry.data.isEmpty {
            var buffer = [UInt8](repeating: 0, count: entry.data.count + 1024)
            let size = entry.data.withUnsafeBytes { source in
                compression_encode_buffer(&buffer, buffer.count, source.bindMemory(to: UInt8.self).baseAddress!, entry.data.count, nil, COMPRESSION_ZLIB)
            }
            stored = Data(buffer[0..<size])
            method = 8
        }
        let name = Array(entry.name.utf8)
        let offset = body.count
        body.append(contentsOf: le32(0x04034b50) + le16(20) + le16(0) + le16(method) + le16(0) + le16(0) + le32(0)
                    + le32(stored.count) + le32(entry.data.count) + le16(name.count) + le16(0))
        body.append(contentsOf: name)
        body.append(stored)
        directory.append(contentsOf: le32(0x02014b50) + le16(20) + le16(20) + le16(0) + le16(method) + le16(0) + le16(0) + le32(0)
                         + le32(stored.count) + le32(entry.data.count) + le16(name.count) + le16(0) + le16(0)
                         + le16(0) + le16(0) + le32(0) + le32(offset))
        directory.append(contentsOf: name)
    }
    var archive = body
    let directoryOffset = archive.count
    archive.append(directory)
    archive.append(contentsOf: le32(0x06054b50) + le16(0) + le16(0) + le16(entries.count) + le16(entries.count)
                   + le32(directory.count) + le32(directoryOffset) + le16(0))
    return archive
}

private func writeZip(_ entries: [(name: String, data: Data, deflate: Bool)]) throws -> URL {
    let folder = try makeScratchDirectory("Books")
    let url = folder.appendingPathComponent("book.epub")
    try makeZip(entries).write(to: url)
    return url
}

private func text(_ string: String, deflate: Bool = true) -> (Data, Bool) { (Data(string.utf8), deflate) }

private let container = """
<?xml version="1.0"?>
<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>
"""

private let package = """
<?xml version="1.0"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>The Test Book</dc:title>
    <dc:creator>A. Writer</dc:creator>
    <dc:date>2019-05-01</dc:date>
  </metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="c1" href="text/one.xhtml" media-type="application/xhtml+xml"/>
    <item id="c2" href="text/two%20parts.xhtml" media-type="application/xhtml+xml"/>
    <item id="cover" href="images/cover.jpg" media-type="image/jpeg" properties="cover-image"/>
  </manifest>
  <spine><itemref idref="c1"/><itemref idref="c2"/></spine>
</package>
"""

private let nav = """
<?xml version="1.0"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><body>
  <nav epub:type="toc"><ol>
    <li><a href="text/one.xhtml">Chapter One</a></li>
    <li><a href="text/two%20parts.xhtml#middle">Chapter Two</a></li>
  </ol></nav>
</body></html>
"""

private func sampleBook() throws -> URL {
    try writeZip([
        ("mimetype", Data("application/epub+zip".utf8), false),
        ("META-INF/container.xml", Data(container.utf8), true),
        ("OEBPS/content.opf", Data(package.utf8), true),
        ("OEBPS/nav.xhtml", Data(nav.utf8), true),
        ("OEBPS/text/one.xhtml", Data("<html><body>one</body></html>".utf8), true),
        ("OEBPS/text/two parts.xhtml", Data("<html><body>two</body></html>".utf8), false),
        ("OEBPS/images/cover.jpg", Data([0xff, 0xd8, 0xff, 0xd9]), false)
    ])
}

struct BookTests {
    @Test func zipReadsStoredAndDeflatedEntries() throws {
        let long = String(repeating: "chapter text ", count: 400)
        let url = try writeZip([("a.txt", Data("stored".utf8), false), ("b/c.txt", Data(long.utf8), true)])
        let archive = try ZipArchive(url: url)
        #expect(archive.orderedNames == ["a.txt", "b/c.txt"])
        #expect(String(decoding: try archive.data(for: "a.txt"), as: UTF8.self) == "stored")
        #expect(String(decoding: try archive.data(for: "b/c.txt"), as: UTF8.self) == long)
    }

    @Test func zipRejectsFilesThatAreNotArchives() throws {
        let folder = try makeScratchDirectory("Books")
        let url = folder.appendingPathComponent("junk.epub")
        try Data("not a zip file at all, just text".utf8).write(to: url)
        #expect(throws: ZipArchive.ZipError.self) { try ZipArchive(url: url) }
    }

    // Archive names are untrusted, so an entry aimed outside the target folder must never be written.
    @Test func zipExtractionSkipsPathsThatEscapeTheFolder() throws {
        let url = try writeZip([("../escape.txt", Data("bad".utf8), false), ("ok/inside.txt", Data("good".utf8), false)])
        let target = try makeScratchDirectory("Extracted")
        try ZipArchive(url: url).extractAll(to: target)
        #expect(FileManager.default.fileExists(atPath: target.appendingPathComponent("ok/inside.txt").path))
        #expect(!FileManager.default.fileExists(atPath: target.deletingLastPathComponent().appendingPathComponent("escape.txt").path))
    }

    @Test func epubMetadataComesFromThePackageFile() throws {
        let archive = try ZipArchive(url: try sampleBook())
        let book = try #require(EPUBPackage.open(archive))
        #expect(book.title == "The Test Book")
        #expect(book.author == "A. Writer")
        #expect(book.year == 2019)
        #expect(book.coverPath == "OEBPS/images/cover.jpg")
    }

    // Hrefs are percent-encoded in the package but archive entries are not.
    @Test func epubSpineResolvesToArchivePaths() throws {
        let archive = try ZipArchive(url: try sampleBook())
        let book = try #require(EPUBPackage.open(archive))
        #expect(book.spine == ["OEBPS/text/one.xhtml", "OEBPS/text/two parts.xhtml"])
        for path in book.spine { #expect(archive.contains(path)) }
    }

    @Test func epubTableOfContentsKeepsFragments() throws {
        let archive = try ZipArchive(url: try sampleBook())
        let book = try #require(EPUBPackage.open(archive))
        #expect(book.toc.map(\.title) == ["Chapter One", "Chapter Two"])
        #expect(book.toc[1].path == "OEBPS/text/two parts.xhtml")
        #expect(book.toc[1].fragment == "middle")
    }

    @Test func epubWithoutAContainerFileIsRejected() throws {
        let url = try writeZip([("readme.txt", Data("hi".utf8), false)])
        #expect(EPUBPackage.open(try ZipArchive(url: url)) == nil)
    }

    @Test func pathNormalizationCollapsesDotSegments() {
        #expect(EPUBPackage.normalize("OEBPS/text/../images/./a.png") == "OEBPS/images/a.png")
    }

    @Test func scannerListsReadableBooksAndSkipsBrokenOnes() async throws {
        let folder = try makeScratchDirectory("Shelf")
        let good = try sampleBook()
        try FileManager.default.copyItem(at: good, to: folder.appendingPathComponent("good.epub"))
        try Data("broken".utf8).write(to: folder.appendingPathComponent("broken.epub"))
        try Data("ignored".utf8).write(to: folder.appendingPathComponent("notes.txt"))

        let books = await BookScanner.scan(folderURL: folder)
        #expect(books.map(\.title) == ["The Test Book"])
        #expect(books.first?.format == .epub)
    }
}
