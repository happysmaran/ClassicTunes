import SwiftUI
import Combine
import AppKit

// Books in a sortable list or a grid of covers.
struct BookLibraryView: View {
    @ObservedObject var library: BookLibrary
    let isGrid: Bool
    let searchText: String
    let onOpen: (BookItem) -> Void

    @State private var selection: Set<String> = []
    @State private var sortOrder = [KeyPathComparator(\BookItem.title)]
    @State private var infoItem: BookItem?

    private var visible: [BookItem] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let filtered = query.isEmpty ? library.items : library.items.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.author.localizedCaseInsensitiveContains(query)
        }
        return filtered.sorted(using: sortOrder)
    }

    var body: some View {
        VStack(spacing: 0) {
            if !library.hasFolder {
                emptyState(
                    title: String(localized: "books.noBookFolder", defaultValue: "No Book Folder"),
                    detail: String(localized: "books.chooseFolder.hint", defaultValue: "Choose the folder that contains your books."),
                    buttonTitle: String(localized: "common.chooseFolder", defaultValue: "Choose Folder…")
                ) { library.chooseFolder() }
            } else if library.isScanning && library.items.isEmpty {
                ProgressView().controlSize(.large).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visible.isEmpty {
                emptyState(
                    title: String(localized: "books.noBooks", defaultValue: "No Books"),
                    detail: String(localized: "books.classictunesOpensEpubAndPdf", defaultValue: "ClassicTunes opens EPUB and PDF books."),
                    buttonTitle: String(localized: "common.rescan", defaultValue: "Rescan")
                ) { library.rescan() }
            } else if isGrid {
                grid
            } else {
                list
            }
            Divider()
            footer
        }
        .sheet(item: $infoItem) { item in
            BookInfoSheet(
                item: item,
                onSave: { library.update(item, with: $0) },
                onRevert: { library.revert(item) }
            )
        }
    }

    private var list: some View {
        Table(visible, selection: $selection, sortOrder: $sortOrder) {
            TableColumn(String(localized: "common.name", defaultValue: "Name"), value: \.title)
            TableColumn(String(localized: "common.author", defaultValue: "Author"), value: \.author)
            TableColumn(String(localized: "common.year", defaultValue: "Year"), value: \.sortYear) { Text($0.year.map(String.init) ?? "") }
                .width(60)
            TableColumn(String(localized: "common.fileFormat", defaultValue: "File Format")) { Text($0.format.label) }
                .width(70)
            TableColumn(String(localized: "common.dateAdded", defaultValue: "Date Added"), value: \.dateAdded) {
                Text($0.dateAdded.formatted(date: .abbreviated, time: .omitted))
            }
            .width(110)
        }
        .contextMenu(forSelectionType: String.self) { ids in menu(for: ids) } primaryAction: { open($0) }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 180), spacing: 18)], spacing: 22) {
                ForEach(visible) { item in
                    BookCard(item: item, isSelected: selection.contains(item.id))
                        .onTapGesture(count: 2) { onOpen(item) }
                        .onTapGesture { selection = [item.id] }
                        .contextMenu { menu(for: [item.id]) }
                }
            }
            .padding(20)
        }
    }

    @ViewBuilder
    private func menu(for ids: Set<String>) -> some View {
        if let item = library.items.first(where: { ids.contains($0.id) }) {
            Button(String(localized: "common.open", defaultValue: "Open")) { onOpen(item) }
            Button(String(localized: "common.getInfo", defaultValue: "Get Info…")) { infoItem = item }
            Button(String(localized: "common.showInFinder", defaultValue: "Show in Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
        }
    }

    private func open(_ ids: Set<String>) {
        if let item = library.items.first(where: { ids.contains($0.id) }) { onOpen(item) }
    }

    private var footer: some View {
        HStack {
            let count = visible.count
            Text(String(localized: "books.count \(count)"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if library.isScanning { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func emptyState(title: String, detail: String, buttonTitle: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "book")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text(title).font(.title3.weight(.semibold))
            Text(detail).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
            Button(buttonTitle, action: action)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct BookCard: View {
    let item: BookItem
    let isSelected: Bool
    @State private var cover: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Rectangle().fill(Color.secondary.opacity(0.2))
                if let cover {
                    Image(nsImage: cover).resizable().scaledToFill()
                } else {
                    Image(systemName: "book.closed").font(.title).foregroundStyle(.secondary)
                }
            }
            .aspectRatio(2 / 3, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.accentColor, lineWidth: isSelected ? 3 : 0))

            Text(item.title).font(.callout.weight(.medium)).lineLimit(2)
            if !item.author.isEmpty {
                Text(item.author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .task(id: item.id) { cover = await BookCovers.shared.image(for: item) }
    }
}
