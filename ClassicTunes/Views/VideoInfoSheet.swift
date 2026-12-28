import SwiftUI

// Lets a movie or episode be corrected when the file's tags or name were wrong or missing.
struct VideoInfoSheet: View {
    let item: VideoItem
    let onSave: (VideoMetadataEdit) -> Void
    let onRevert: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var kind: VideoKind
    @State private var showName: String
    @State private var season: Int?
    @State private var episode: Int?
    @State private var year: Int?

    init(item: VideoItem, onSave: @escaping (VideoMetadataEdit) -> Void, onRevert: @escaping () -> Void) {
        self.item = item
        self.onSave = onSave
        self.onRevert = onRevert
        _title = State(initialValue: item.title)
        _kind = State(initialValue: item.kind)
        _showName = State(initialValue: item.showName ?? "")
        _season = State(initialValue: item.season)
        _episode = State(initialValue: item.episode)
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
                Picker(String(localized: "common.type", defaultValue: "Type"), selection: $kind) {
                    Text(String(localized: "common.movie", defaultValue: "Movie")).tag(VideoKind.movie)
                    Text(String(localized: "common.tvShow", defaultValue: "TV Show")).tag(VideoKind.tvShow)
                }
                if kind == .tvShow {
                    TextField(String(localized: "common.show", defaultValue: "Show"), text: $showName)
                    TextField(String(localized: "common.season", defaultValue: "Season"), value: $season, format: .number.grouping(.never))
                    TextField(String(localized: "common.episode", defaultValue: "Episode"), value: $episode, format: .number.grouping(.never))
                } else {
                    TextField(String(localized: "common.year", defaultValue: "Year"), value: $year, format: .number.grouping(.never))
                }
            }
            // Edits live beside the library: tagging a video in place is not possible for most
            // containers, and rewriting a large file just to change a title is not worth the risk.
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
    private var edit: VideoMetadataEdit {
        var edit = VideoMetadataEdit()
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        if trimmed != item.title { edit.title = trimmed }
        if kind != item.kind { edit.kind = kind }
        if kind == .tvShow {
            if showName != (item.showName ?? "") { edit.showName = showName }
            if season != item.season { edit.season = season }
            if episode != item.episode { edit.episode = episode }
        } else if year != item.year {
            edit.year = year
        }
        return edit
    }
}
