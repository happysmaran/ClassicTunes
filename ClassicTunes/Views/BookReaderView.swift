import SwiftUI
import Combine
import AppKit
import PDFKit
import WebKit
import CryptoKit

// The pop-out window for books. Like the video player it is its own scene, so reading never
// touches the music player's queue or state.
struct BookReaderView: View {
    let request: BookReadRequest

    var body: some View {
        let url = URL(fileURLWithPath: request.path)
        Group {
            switch BookFormat(url: url) {
            case .pdf: PDFReaderView(url: url)
            case .epub: EPUBReaderView(url: url)
            case nil: ReaderMessage(text: String(localized: "books.thisBookCanTBe", defaultValue: "This book can't be opened."))
            }
        }
        .navigationTitle(request.title)
    }
}

private struct ReaderMessage: View {
    let text: String
    var body: some View {
        Text(text).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// Last position per book, so closing a book halfway and reopening it resumes.
nonisolated enum BookResume {
    private static let key = "bookResumePositions"

    struct Position: Codable {
        var chapter: Int
        var fraction: Double
    }

    static func position(for path: String) -> Position? {
        guard let data = UserDefaults.standard.data(forKey: key),
              let all = try? JSONDecoder().decode([String: Position].self, from: data) else { return nil }
        return all[path]
    }

    static func save(_ position: Position, for path: String) {
        var all: [String: Position] = [:]
        if let data = UserDefaults.standard.data(forKey: key),
           let existing = try? JSONDecoder().decode([String: Position].self, from: data) { all = existing }
        all[path] = position
        if let data = try? JSONEncoder().encode(all) { UserDefaults.standard.set(data, forKey: key) }
    }
}

// MARK: PDF

private struct PDFReaderView: View {
    let url: URL

    var body: some View {
        PDFSurface(url: url)
    }
}

// The chapter field of the resume position holds the page index for PDFs.
private struct PDFSurface: NSViewRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator(path: url.path) }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.document = PDFDocument(url: url)
        if let saved = BookResume.position(for: url.path), let page = view.document?.page(at: saved.chapter) {
            view.go(to: page)
        }
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.pageChanged(_:)),
                                               name: .PDFViewPageChanged, object: view)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {}

    static func dismantleNSView(_ view: PDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    final class Coordinator: NSObject {
        let path: String
        init(path: String) { self.path = path }

        @objc func pageChanged(_ note: Notification) {
            guard let view = note.object as? PDFView, let page = view.currentPage,
                  let index = view.document?.index(for: page) else { return }
            BookResume.save(.init(chapter: index, fraction: 0), for: path)
        }
    }
}

// MARK: EPUB

nonisolated enum EPUBTheme: String, CaseIterable, Identifiable {
    case light, sepia, dark
    var id: String { rawValue }

    var colors: (background: String, text: String) {
        switch self {
        case .light: ("#ffffff", "#1c1c1e")
        case .sepia: ("#f4ecd8", "#433422")
        case .dark: ("#1c1c1e", "#e5e5e7")
        }
    }

    var title: String {
        switch self {
        case .light: String(localized: "common.light", defaultValue: "Light")
        case .sepia: String(localized: "common.sepia", defaultValue: "Sepia")
        case .dark: String(localized: "common.dark", defaultValue: "Dark")
        }
    }
}

@MainActor
private final class EPUBReaderModel: ObservableObject {
    @Published var package: EPUBPackage?
    @Published var root: URL?
    @Published var chapter = 0
    @Published var failed = false
    @Published var fragment: String?
    var restoreFraction = 0.0
    var currentFraction = 0.0

    let url: URL

    init(url: URL) { self.url = url }

    var chapterURL: URL? {
        guard let root, let package, package.spine.indices.contains(chapter) else { return nil }
        return root.appendingPathComponent(package.spine[chapter])
    }

    func open() async {
        let url = url
        let result = await Task.detached(priority: .userInitiated) { () -> (EPUBPackage, URL)? in
            guard let archive = try? ZipArchive(url: url), let package = EPUBPackage.open(archive),
                  let folder = Self.extractionFolder(for: url) else { return nil }
            // The marker means an earlier open finished extracting, so the archive is not unpacked twice.
            let marker = folder.appendingPathComponent(".complete")
            if !FileManager.default.fileExists(atPath: marker.path) {
                try? FileManager.default.removeItem(at: folder)
                guard (try? archive.extractAll(to: folder)) != nil else { return nil }
                FileManager.default.createFile(atPath: marker.path, contents: Data())
            }
            return (package, folder)
        }.value
        guard let (package, folder) = result else { failed = true; return }
        let saved = BookResume.position(for: url.path)
        self.package = package
        root = folder
        chapter = min(max(saved?.chapter ?? 0, 0), package.spine.count - 1)
        restoreFraction = saved?.fraction ?? 0
    }

    func go(to index: Int, fragment: String? = nil) {
        guard let package, package.spine.indices.contains(index) else { return }
        save()
        chapter = index
        restoreFraction = 0
        self.fragment = fragment
    }

    func go(toPath path: String, fragment: String?) {
        guard let package, let index = package.spine.firstIndex(of: path) else { return }
        go(to: index, fragment: fragment)
    }

    func save() {
        BookResume.save(.init(chapter: chapter, fraction: currentFraction), for: url.path)
    }

    private nonisolated static func extractionFolder(for url: URL) -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        let digest = SHA256.hash(data: Data("\(url.path)|\(size)".utf8))
        let name = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        return caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "ClassicTunes", isDirectory: true)
            .appendingPathComponent("Books", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
    }
}

private struct EPUBReaderView: View {
    @StateObject private var model: EPUBReaderModel
    @AppStorage("epubFontScale") private var fontScale = 1.0
    @AppStorage("epubTheme") private var themeName = EPUBTheme.light.rawValue

    init(url: URL) { _model = StateObject(wrappedValue: EPUBReaderModel(url: url)) }

    private var theme: EPUBTheme { EPUBTheme(rawValue: themeName) ?? .light }

    var body: some View {
        Group {
            if model.failed {
                ReaderMessage(text: String(localized: "books.thisBookCanTBe", defaultValue: "This book can't be opened."))
            } else if let root = model.root, let url = model.chapterURL {
                EPUBWebView(
                    chapterURL: url, root: root, fontScale: fontScale, theme: theme,
                    restoreFraction: model.restoreFraction, fragment: model.fragment,
                    onScroll: { model.currentFraction = $0 },
                    onNavigate: { path, fragment in model.go(toPath: path, fragment: fragment) }
                )
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: NSColor(hex: theme.colors.background)))
        .task { await model.open() }
        .onDisappear { model.save() }
        .toolbar {
            ToolbarItemGroup {
                Button { model.go(to: model.chapter - 1) } label: { Image(systemName: "chevron.left") }
                    .help(Text("books.previousChapter"))
                    .accessibilityLabel(Text("books.previousChapter"))
                    .disabled(model.chapter <= 0)
                Button { model.go(to: model.chapter + 1) } label: { Image(systemName: "chevron.right") }
                    .help(Text("books.nextChapter"))
                    .accessibilityLabel(Text("books.nextChapter"))
                    .disabled(model.package.map { model.chapter >= $0.spine.count - 1 } ?? true)
                if let toc = model.package?.toc, !toc.isEmpty {
                    Menu {
                        ForEach(toc) { entry in
                            Button(entry.title) { model.go(toPath: entry.path, fragment: entry.fragment) }
                        }
                    } label: { Image(systemName: "list.bullet") }
                    .help(Text("books.tableOfContents"))
                    .accessibilityLabel(Text("books.tableOfContents"))
                }
                Button { fontScale = max(0.7, fontScale - 0.1) } label: { Image(systemName: "textformat.size.smaller") }
                    .help(Text("books.smallerText"))
                    .accessibilityLabel(Text("books.smallerText"))
                Button { fontScale = min(2.0, fontScale + 0.1) } label: { Image(systemName: "textformat.size.larger") }
                    .help(Text("books.largerText"))
                    .accessibilityLabel(Text("books.largerText"))
                Picker(selection: $themeName) {
                    ForEach(EPUBTheme.allCases) { Text($0.title).tag($0.rawValue) }
                } label: { Image(systemName: "circle.lefthalf.filled") }
                .help(Text("books.readingTheme"))
                .accessibilityLabel(Text("books.readingTheme"))
            }
        }
    }
}

private extension NSColor {
    convenience init(hex: String) {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        self.init(red: CGFloat((value >> 16) & 0xff) / 255, green: CGFloat((value >> 8) & 0xff) / 255,
                  blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }
}

// Chapters are loaded from the extracted folder. The book's own scripts are switched off: a book
// is untrusted content, and the reader only needs its own scroll tracking and styling.
private struct EPUBWebView: NSViewRepresentable {
    let chapterURL: URL
    let root: URL
    let fontScale: Double
    let theme: EPUBTheme
    let restoreFraction: Double
    let fragment: String?
    let onScroll: (Double) -> Void
    let onNavigate: (String, String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let tracker = WKUserScript(source: """
            window.addEventListener('scroll', function () {
              var range = document.documentElement.scrollHeight - window.innerHeight;
              window.webkit.messageHandlers.ctScroll.postMessage(range > 0 ? window.scrollY / range : 0);
            });
            """, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        configuration.userContentController.addUserScript(tracker)
        configuration.userContentController.add(context.coordinator, name: "ctScroll")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        context.coordinator.webView = view
        return view
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: "ctScroll")
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if coordinator.loadedURL != chapterURL {
            coordinator.loadedURL = chapterURL
            coordinator.shownFragment = fragment
            view.loadFileURL(chapterURL, allowingReadAccessTo: root)
        } else {
            coordinator.applyStyle()
            // A contents entry that points into the chapter already open only needs a scroll.
            if fragment != coordinator.shownFragment {
                coordinator.shownFragment = fragment
                coordinator.scroll(to: fragment)
            }
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: EPUBWebView?
        var loadedURL: URL?
        var shownFragment: String?
        weak var webView: WKWebView?

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if let fraction = message.body as? Double { parent?.onScroll(fraction) }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            applyStyle()
            guard let parent else { return }
            if let fragment = parent.fragment, !fragment.isEmpty {
                scroll(to: fragment)
            } else if parent.restoreFraction > 0 {
                webView.evaluateJavaScript("window.scrollTo(0, \(parent.restoreFraction) * (document.documentElement.scrollHeight - window.innerHeight));")
            }
        }

        // Links inside the book change chapter; links to the web open in the browser.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard action.navigationType == .linkActivated, let url = action.request.url, let parent else {
                decisionHandler(.allow)
                return
            }
            if url.isFileURL {
                let rootPath = parent.root.standardizedFileURL.path + "/"
                let path = url.standardizedFileURL.path
                if path.hasPrefix(rootPath) {
                    let relative = String(path.dropFirst(rootPath.count))
                    let current = String(parent.chapterURL.standardizedFileURL.path.dropFirst(rootPath.count))
                    if relative == current, url.fragment != nil {
                        decisionHandler(.allow)
                    } else {
                        parent.onNavigate(relative, url.fragment)
                        decisionHandler(.cancel)
                    }
                    return
                }
                decisionHandler(.cancel)
                return
            }
            if url.scheme == "http" || url.scheme == "https" { NSWorkspace.shared.open(url) }
            decisionHandler(.cancel)
        }

        func scroll(to fragment: String?) {
            guard let fragment, !fragment.isEmpty, let webView else { return }
            let escaped = fragment.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
            webView.evaluateJavaScript("var e = document.getElementById('\(escaped)'); if (e) { e.scrollIntoView(); }")
        }

        func applyStyle() {
            guard let parent, let webView else { return }
            let colors = parent.theme.colors
            let css = """
            html { background: \(colors.background) !important; }
            body { background: \(colors.background) !important; color: \(colors.text) !important;
                   zoom: \(parent.fontScale); max-width: 44em; margin: 0 auto !important; padding: 1.5em !important; }
            a { color: inherit; }
            img, svg, video { max-width: 100% !important; height: auto; }
            """
            let escaped = css.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "`", with: "\\`")
            webView.evaluateJavaScript("""
            var s = document.getElementById('ct-style');
            if (!s) { s = document.createElement('style'); s.id = 'ct-style'; document.head.appendChild(s); }
            s.textContent = `\(escaped)`;
            """)
        }
    }
}
