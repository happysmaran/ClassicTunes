import SwiftUI
import Combine
import AppKit
import UniformTypeIdentifiers

// Saved internet radio stations; double-click plays one through the main player.
struct RadioView: View {
    @ObservedObject var store: RadioStore
    @ObservedObject private var engine = PlayerEngine.shared
    let searchText: String

    @State private var selection: Set<UUID> = []
    @State private var sortOrder = [KeyPathComparator(\RadioStation.name)]
    @State private var showAddSheet = false
    @State private var stationToEdit: RadioStation?
    @State private var importMessage: String?

    private var visible: [RadioStation] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let filtered = query.isEmpty ? store.stations : store.stations.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.url.localizedCaseInsensitiveContains(query)
        }
        return filtered.sorted(using: sortOrder)
    }

    var body: some View {
        VStack(spacing: 0) {
            if store.stations.isEmpty {
                emptyState
            } else {
                table
            }
            Divider()
            footer
        }
        .sheet(isPresented: $showAddSheet) {
            RadioStationSheet(station: nil) { name, url in store.add(name: name, urlString: url) }
        }
        .sheet(item: $stationToEdit) { station in
            RadioStationSheet(station: station) { name, url in store.update(station.id, name: name, urlString: url) }
        }
        .alert(String(localized: "radio.streamFailed", defaultValue: "The stream was unable to play"),
               isPresented: Binding(get: { engine.streamError != nil }, set: { if !$0 { engine.streamError = nil } })) {
            Button(String(localized: "common.ok", defaultValue: "OK")) { engine.streamError = nil }
        } message: {
            Text(engine.streamError ?? "")
        }
        .alert(importMessage ?? "", isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })) {
            Button(String(localized: "common.ok", defaultValue: "OK")) { importMessage = nil }
        }
    }

    private var table: some View {
        Table(visible, selection: $selection, sortOrder: $sortOrder) {
            TableColumn(Text(Image(systemName: "play.fill"))) { station in
                if engine.previewKey == station.playbackKey {
                    Image(systemName: "speaker.wave.2.fill").foregroundStyle(.tint)
                        .accessibilityLabel(Text("a11y.nowPlaying"))
                }
            }
            .width(24)
            TableColumn(String(localized: "common.name", defaultValue: "Name"), value: \.name)
            TableColumn(String(localized: "common.streamUrl", defaultValue: "Stream URL"), value: \.url)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if let id = ids.first, let station = store.stations.first(where: { $0.id == id }) {
                Button(String(localized: "common.play", defaultValue: "Play")) { engine.playStation(station) }
                Button(String(localized: "common.edit", defaultValue: "Edit…")) { stationToEdit = station }
                Button(String(localized: "common.copyUrl", defaultValue: "Copy URL")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(station.url, forType: .string)
                }
                Divider()
            }
            if !ids.isEmpty {
                Button(String(localized: "common.remove", defaultValue: "Remove"), role: .destructive) { remove(ids) }
            }
        } primaryAction: { ids in
            if let id = ids.first, let station = store.stations.first(where: { $0.id == id }) {
                engine.playStation(station)
            }
        }
        .onDeleteCommand { remove(selection) }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "radio").font(.system(size: 40)).foregroundStyle(.secondary)
            Text(String(localized: "radio.noRadioStations", defaultValue: "No Radio Stations")).font(.title3)
            Text(String(localized: "radio.addAStreamUrlOr",
                        defaultValue: "Add a stream URL, or import a text file with one URL per line."))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack {
            Button(String(localized: "radio.addStation", defaultValue: "Add Station…")) { showAddSheet = true }
            Button(String(localized: "radio.importFromFile", defaultValue: "Import from File…")) { importFromFile() }
            Spacer()
            Text(String(localized: "radio.count \(store.stations.count)"))
                .foregroundStyle(.secondary)
        }
        .padding(8)
    }

    private func remove(_ ids: Set<UUID>) {
        if store.stations.contains(where: { ids.contains($0.id) && engine.previewKey == $0.playbackKey }) {
            engine.stopPreview()
        }
        store.remove(ids)
        selection.subtract(ids)
    }

    private func importFromFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.plainText, .text]
        types.append(contentsOf: ["m3u", "m3u8", "pls"].compactMap { UTType(filenameExtension: $0) })
        panel.allowedContentTypes = types
        guard panel.runModal() == .OK, let file = panel.url else { return }

        if let added = store.importFile(file) {
            importMessage = added > 0
                ? String(localized: "radio.imported \(added)")
                : String(localized: "radio.noNewStationsWereFound", defaultValue: "No new stations were found in that file.")
        } else {
            importMessage = String(localized: "radio.thatFileCanTBe", defaultValue: "That file can't be read.")
        }
    }
}

// Add and edit share one form; `onSave` returns false when the address is invalid or already saved.
private struct RadioStationSheet: View {
    let station: RadioStation?
    let onSave: (String, String) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = ""
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(station == nil
                 ? String(localized: "radio.addStation2", defaultValue: "Add Station")
                 : String(localized: "radio.editStation", defaultValue: "Edit Station"))
                .font(.headline)
            TextField(String(localized: "radio.stationName", defaultValue: "Station Name"), text: $name)
            TextField(String(localized: "common.streamUrl", defaultValue: "Stream URL"), text: $url)
                .onChange(of: url) { _, _ in failed = false }
            if failed {
                Text(String(localized: "radio.enterAnHttpOrHttps",
                            defaultValue: "Enter an http or https address that isn't already saved."))
                    .font(.callout)
                    .foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button(String(localized: "common.cancel", defaultValue: "Cancel"), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "common.save", defaultValue: "Save")) {
                    if onSave(name, url) { dismiss() } else { failed = true }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20)
        .frame(width: 420)
        .onAppear {
            name = station?.name ?? ""
            url = station?.url ?? ""
        }
    }
}
