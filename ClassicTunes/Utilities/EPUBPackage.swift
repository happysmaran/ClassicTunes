import Foundation

// What the reader and the library need from an EPUB: its title and author, its cover, the order
// chapters are read in and the table of contents. Everything is resolved to archive paths.
nonisolated struct EPUBPackage {
    struct TOCEntry: Identifiable, Hashable {
        let id = UUID()
        let title: String
        // Archive path of the chapter, without any #fragment.
        let path: String
        let fragment: String?
    }

    var title: String?
    var author: String?
    var year: Int?
    var coverPath: String?
    var spine: [String] = []
    var toc: [TOCEntry] = []

    static func open(_ archive: ZipArchive) -> EPUBPackage? {
        guard let container = try? archive.data(for: "META-INF/container.xml"),
              let opfPath = ContainerParser.rootFile(in: container),
              let opfData = try? archive.data(for: opfPath) else { return nil }

        let opf = OPFParser()
        let parser = XMLParser(data: opfData)
        parser.delegate = opf
        guard parser.parse() else { return nil }

        let base = (opfPath as NSString).deletingLastPathComponent
        func resolve(_ href: String) -> String {
            let path = href.removingPercentEncoding ?? href
            return normalize(base.isEmpty ? path : base + "/" + path)
        }

        var package = EPUBPackage()
        package.title = opf.title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        package.author = opf.author?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        if let date = opf.date, date.count >= 4 { package.year = Int(date.prefix(4)) }
        package.spine = opf.spine.compactMap { opf.manifest[$0]?.href }.map(resolve)

        let coverItem = opf.manifest.values.first { $0.properties.contains("cover-image") }
            ?? opf.coverID.flatMap { opf.manifest[$0] }
        package.coverPath = coverItem.map { resolve($0.href) }

        // EPUB 3 books carry an HTML nav document; older ones carry an NCX file.
        if let nav = opf.manifest.values.first(where: { $0.properties.contains("nav") }),
           let data = try? archive.data(for: resolve(nav.href)) {
            let navDirectory = (resolve(nav.href) as NSString).deletingLastPathComponent
            package.toc = NavParser.entries(in: data, base: navDirectory)
        }
        if package.toc.isEmpty, let ncxID = opf.tocID, let ncx = opf.manifest[ncxID],
           let data = try? archive.data(for: resolve(ncx.href)) {
            let ncxDirectory = (resolve(ncx.href) as NSString).deletingLastPathComponent
            package.toc = NCXParser.entries(in: data, base: ncxDirectory)
        }
        return package
    }

    // Collapses "a/../b" and "./" so hrefs match archive entry names.
    static func normalize(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/") {
            if part == "." { continue }
            if part == ".." { _ = parts.popLast(); continue }
            parts.append(part)
        }
        return parts.joined(separator: "/")
    }

    static func split(_ href: String, base: String) -> (path: String, fragment: String?) {
        let decoded = href.removingPercentEncoding ?? href
        let pieces = decoded.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let file = String(pieces.first ?? "")
        let fragment = pieces.count > 1 ? String(pieces[1]) : nil
        return (normalize(base.isEmpty ? file : base + "/" + file), fragment)
    }
}

private nonisolated extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

// MARK: Parsers

private nonisolated func localName(_ name: String) -> String {
    name.split(separator: ":").last.map(String.init) ?? name
}

private nonisolated final class ContainerParser: NSObject, XMLParserDelegate {
    private var path: String?

    static func rootFile(in data: Data) -> String? {
        let delegate = ContainerParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.path
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        if localName(elementName) == "rootfile", path == nil { path = attributes["full-path"] }
    }
}

private nonisolated final class OPFParser: NSObject, XMLParserDelegate {
    struct Item {
        let href: String
        let properties: Set<String>
    }

    var title: String?
    var author: String?
    var date: String?
    var coverID: String?
    var tocID: String?
    var manifest: [String: Item] = [:]
    var spine: [String] = []

    private var current: String?
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        let name = localName(elementName)
        text = ""
        current = name
        switch name {
        case "item":
            if let id = attributes["id"], let href = attributes["href"] {
                let properties = Set((attributes["properties"] ?? "").split(separator: " ").map(String.init))
                manifest[id] = Item(href: href, properties: properties)
            }
        case "itemref":
            if let idref = attributes["idref"] { spine.append(idref) }
        case "spine":
            tocID = attributes["toc"]
        case "meta":
            if attributes["name"] == "cover" { coverID = attributes["content"] }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        switch localName(elementName) {
        case "title": if title == nil { title = text }
        case "creator": if author == nil { author = text }
        case "date": if date == nil { date = text }
        default: break
        }
        text = ""
    }
}

private nonisolated final class NCXParser: NSObject, XMLParserDelegate {
    private var entries: [EPUBPackage.TOCEntry] = []
    private var base = ""
    private var label = ""
    private var inLabel = false
    private var pendingTitle: String?

    static func entries(in data: Data, base: String) -> [EPUBPackage.TOCEntry] {
        let delegate = NCXParser()
        delegate.base = base
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.entries
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        switch localName(elementName) {
        case "navPoint": pendingTitle = nil
        case "text": inLabel = true; label = ""
        case "content":
            if let src = attributes["src"], let title = pendingTitle {
                let target = EPUBPackage.split(src, base: base)
                entries.append(.init(title: title, path: target.path, fragment: target.fragment))
                pendingTitle = nil
            }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { if inLabel { label += string } }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        if localName(elementName) == "text" {
            inLabel = false
            pendingTitle = label.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}

// The nav document is XHTML, so a plain XML parse works; a malformed one just yields no entries.
private nonisolated final class NavParser: NSObject, XMLParserDelegate {
    private var entries: [EPUBPackage.TOCEntry] = []
    private var base = ""
    private var inTOC = false
    private var href: String?
    private var label = ""

    static func entries(in data: Data, base: String) -> [EPUBPackage.TOCEntry] {
        let delegate = NavParser()
        delegate.base = base
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.entries
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        let name = localName(elementName)
        if name == "nav" {
            let type = attributes["epub:type"] ?? attributes["type"] ?? ""
            inTOC = type.split(separator: " ").contains("toc")
        } else if inTOC, name == "a", let value = attributes["href"] {
            href = value
            label = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { if href != nil { label += string } }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        let name = localName(elementName)
        if name == "nav" { inTOC = false }
        if inTOC, name == "a", let value = href {
            let title = label.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty {
                let target = EPUBPackage.split(value, base: base)
                entries.append(.init(title: title, path: target.path, fragment: target.fragment))
            }
            href = nil
        }
    }
}
