import SwiftUI

// Lets a book be corrected when its embedded title, author or year was wrong or missing.
struct BookInfoSheet: View {
    let item: BookItem
    let onSave: (BookMetadataEdit) -> Void
    let onRevert: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var author: String
    @State private var year: Int?

    init(item: BookItem, onSave: @escaping (BookMetadataEdit) -> Void, onRevert: @escaping () -> Void) {
        self.item = item
        self.onSave = onSave
        self.onRevert = onRevert
        _title = State(initialValue: item.title)
        _author = State(initialValue: item.author)
        _year = State(initialValue: item.year)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(item.url.lastPathComponent)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Form {
                TextField(String(localized: "common.name", defaultValue: "Name"), text: $title)
                TextField(String(localized: "common.author", defaultValue: "Author"), text: $author)
                TextField(String(localized: "common.year", defaultValue: "Year"), value: $year, format: .number.grouping(.never))
            }
            Text(String(localized: "books.editsNotSaved", defaultValue: "Edits are not saved to the file due to file format."))
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Button(String(localized: "common.revert", defaultValue: "Revert")) {
                    onRevert()
                    dismiss()
                }
                Spacer()
                Button(String(localized: "common.cancel", defaultValue: "Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "common.save", defaultValue: "Save")) {
                    onSave(edit)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    // Only fields that differ from the scanned values are stored, so a later rescan of an
    // unchanged field still follows the file.
    private var edit: BookMetadataEdit {
        var edit = BookMetadataEdit()
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        if trimmed != item.title { edit.title = trimmed }
        let trimmedAuthor = author.trimmingCharacters(in: .whitespaces)
        if trimmedAuthor != item.author { edit.author = trimmedAuthor }
        if year != item.year { edit.year = year }
        return edit
    }
}
