import SwiftUI
import Combine
import AppKit

// Folder holding the game collection to install from; the collection is large and shared by every iPod.
@MainActor
final class IPodGamesModel: ObservableObject {
    @Published var installed: [IPodGame] = []
    @Published var hasAuthorization = true
    @Published var available: [IPodGame] = []
    @Published var sourceName: String?
    enum Operation { case installing, removing }
    @Published var operation: Operation?
    @Published var completed = 0
    @Published var total = 0
    var isWorking: Bool { operation != nil }
    @Published var errorMessage: String?
    @Published var collectionPhase: GameCollection.Phase?
    @Published var hasDownloadedCollection = GameCollection.isDownloaded
    @Published var authorizationSourceName: String?

    private var sourceURL: URL?
    private var authorizationSourceURL: URL?
    private var downloadTask: Task<Void, Never>?
    private let bookmarkKey = "gamesSourceBookmark"

    init() {
        restoreSource()
        restoreAuthorizationSource()
        if sourceURL == nil, hasDownloadedCollection {
            useSource(GameCollection.filesFolder, name: String(localized: "device.games.downloadedCollection"))
        }
    }

    func downloadCollection() {
        guard collectionPhase == nil else { return }
        errorMessage = nil
        collectionPhase = .downloading(0)
        downloadTask = Task {
            do {
                let files = try await GameCollection.fetch { phase in
                    Task { @MainActor in
                        // Updates that arrive after the download ended must not bring the progress bar back.
                        if self.collectionPhase != nil { self.collectionPhase = phase }
                    }
                }
                hasDownloadedCollection = true
                useSource(files, name: String(localized: "device.games.downloadedCollection"))
            } catch {
                if !(error is CancellationError), (error as? URLError)?.code != .cancelled {
                    errorMessage = error.localizedDescription
                }
            }
            collectionPhase = nil
            downloadTask = nil
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
    }

    func chooseSource() {
        let panel = NSOpenPanel()
        panel.message = String(localized: "device.games.chooseFolder.hint")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let data = try? url.bookmarkData(options: .withSecurityScope) {
            UserDefaults.standard.set(data, forKey: bookmarkKey)
        }
        useSource(url)
    }

    func chooseAuthorizationSource(installingTo base: URL? = nil, bsdName: String = "") {
        let panel = NSOpenPanel()
        panel.message = String(localized: "device.games.chooseAGameAuthorizationFile")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let picked = panel.urls
        guard let url = picked.first(where: { $0.pathExtension.lowercased() != "json" }) ?? picked.first else { return }
        if let data = try? url.bookmarkData(options: .withSecurityScope) {
            UserDefaults.standard.set(data, forKey: GameAuthorization.sourceBookmarkDefaultsKey)
        }
        // A new file invalidates the GUID that belonged to the previous one.
        let pickedGUID = picked.first(where: { $0.pathExtension.lowercased() == "json" })
            .flatMap(GameAuthorization.readSourceGUID(fromMetadata:))
        UserDefaults.standard.set(pickedGUID, forKey: GameAuthorization.sourceGUIDDefaultsKey)
        useAuthorizationSource(url)
        if let base {
            // A source.json next to the file means it was made for another iPod, so it has to be rebound to this one.
            let sourceGUIDHex = pickedGUID ?? GameAuthorization.readSourceGUID(nextTo: url)
            let destGUID = iPodUSBIdentity.serialNumber(bsdName: bsdName).flatMap(GameAuthorization.parseGUID)
            let destFamily = iPodUSBIdentity.gameAuthorizationFamily(bsdName: bsdName)
            Task {
                do {
                    try await Task.detached {
                        if let sourceGUIDHex, let destGUID, let destFamily {
                            _ = try GameAuthorization.authorizeIPod(
                                from: url, sourceGUIDHex: sourceGUIDHex, to: base,
                                destinationGUID: destGUID, destinationFamily: destFamily)
                        } else {
                            try GameAuthorization.installAuthorization(from: url, to: base)
                        }
                    }.value
                } catch {
                    errorMessage = error.localizedDescription
                }
                hasAuthorization = await Task.detached { GameStore.hasAuthorization(base: base) }.value
            }
        }
    }

    func refreshInstalled(base: URL) {
        Task {
            installed = await Task.detached { GameStore.installed(base: base) }.value
            hasAuthorization = await Task.detached { GameStore.hasAuthorization(base: base) }.value
        }
    }

    func install(_ games: [IPodGame], to base: URL, bsdName: String = "") {
        guard !games.isEmpty, !isWorking else { return }
        operation = .installing
        errorMessage = nil
        completed = 0
        total = games.count
        let authSource = authorizationSourceURL
        let sourceGUIDHex = UserDefaults.standard.string(forKey: GameAuthorization.sourceGUIDDefaultsKey)
            ?? authSource.flatMap(GameAuthorization.readSourceGUID(nextTo:))
        let destGUID = iPodUSBIdentity.serialNumber(bsdName: bsdName).flatMap(GameAuthorization.parseGUID)
        let destFamily = iPodUSBIdentity.gameAuthorizationFamily(bsdName: bsdName)
        Task {
            do {
                try await Task.detached {
                    try GameStore.install(
                        games,
                        to: base,
                        authorizationSource: authSource,
                        sourceGUIDHex: sourceGUIDHex,
                        destinationGUID: destGUID,
                        destinationFamily: destFamily
                    ) { done in
                        Task { @MainActor in self.completed = done }
                    }
                }.value
            } catch {
                errorMessage = error.localizedDescription
            }
            installed = await Task.detached { GameStore.installed(base: base) }.value
            hasAuthorization = await Task.detached { GameStore.hasAuthorization(base: base) }.value
            operation = nil
        }
    }

    func uninstall(_ games: [IPodGame], from base: URL) {
        guard !games.isEmpty, !isWorking else { return }
        operation = .removing
        errorMessage = nil
        completed = 0
        total = games.count
        Task {
            do {
                try await Task.detached {
                    try GameStore.uninstall(games, from: base) { done in
                        Task { @MainActor in self.completed = done }
                    }
                }.value
            } catch {
                errorMessage = error.localizedDescription
            }
            installed = await Task.detached { GameStore.installed(base: base) }.value
            operation = nil
        }
    }

    private func restoreAuthorizationSource() {
        guard let data = UserDefaults.standard.data(forKey: GameAuthorization.sourceBookmarkDefaultsKey) else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) else { return }
        if stale, let fresh = try? url.bookmarkData(options: .withSecurityScope) {
            UserDefaults.standard.set(fresh, forKey: GameAuthorization.sourceBookmarkDefaultsKey)
        }
        useAuthorizationSource(url)
    }

    private func useAuthorizationSource(_ url: URL) {
        authorizationSourceURL?.stopAccessingSecurityScopedResource()
        _ = url.startAccessingSecurityScopedResource()
        authorizationSourceURL = url
        authorizationSourceName = url.lastPathComponent
    }

    private func restoreSource() {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) else { return }
        if stale, let fresh = try? url.bookmarkData(options: .withSecurityScope) {
            UserDefaults.standard.set(fresh, forKey: bookmarkKey)
        }
        useSource(url)
    }

    private func useSource(_ url: URL, name: String? = nil) {
        sourceURL?.stopAccessingSecurityScopedResource()
        _ = url.startAccessingSecurityScopedResource()
        sourceURL = url
        sourceName = name ?? url.lastPathComponent
        Task {
            available = await Task.detached { GameStore.available(in: url) }.value
        }
    }
}

// The Games tab of the device page, offered only for iPods whose firmware runs click wheel games.
struct iPodGamesTab: View {
    let device: iPodDevice
    @ObservedObject var syncEngine: iPodSyncEngine
    // Reports the space games take and the volume's free space so the capacity bar stays current.
    var onSpaceChanged: (Int64, Int64?) -> Void = { _, _ in }
    @StateObject private var model = IPodGamesModel()
    @State private var base: URL?
    @State private var selectedInstalled: Set<String> = []
    @State private var selectedAvailable: Set<String> = []
    @State private var search = ""
    @State private var showRemoveConfirm = false
    @State private var showDownloadConfirm = false

    private var busy: Bool { model.isWorking || syncEngine.progress.isActive }

    private var installedIdentifiers: Set<String> {
        Set(model.installed.flatMap { [$0.identifier.lowercased(), $0.directory.lowercased()] })
    }

    private var candidates: [IPodGame] {
        // Only the iPod Video (design .clickWheel among game-capable models) runs the Video-only games.
        let runnable = model.available.filter { !$0.isVideoOnly || device.design == .clickWheel }
        let notInstalled = runnable.filter { !installedIdentifiers.contains($0.identifier.lowercased()) }
        let query = search.trimmingCharacters(in: .whitespaces)
        return query.isEmpty ? notInstalled : notInstalled.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if base == nil {
                    accessPrompt
                } else {
                    installedSection
                    availableSection
                }
                if let message = model.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundColor(.red)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            base = syncEngine.grantedVolumeURL ?? syncEngine.loadPersistedAccess(for: device.bsdName)
            if let base { model.refreshInstalled(base: base) }
        }
        .onChange(of: model.installed) { _, _ in
            guard let base else { return }
            Task {
                let space = await Task.detached { (GameStore.totalBytes(base: base), GameStore.freeBytes(base: base)) }.value
                onSpaceChanged(space.0, space.1)
            }
        }
        .confirmationDialog("device.games.removeTheSelectedGames", isPresented: $showRemoveConfirm) {
            Button("common.remove", role: .destructive) {
                guard let base else { return }
                model.uninstall(model.installed.filter { selectedInstalled.contains($0.id) }, from: base)
                selectedInstalled = []
            }
        } message: {
            Text("device.games.savedProgressAndHighScores")
        }
        .confirmationDialog("device.games.downloadTheGameCollection", isPresented: $showDownloadConfirm) {
            Button("common.download") { model.downloadCollection() }
        } message: {
            Text("device.games.about18GbIs")
        }
    }

    private var accessPrompt: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("device.games.classictunesNeedsAccessToThe")
            Button("device.games.grantAccess") {
                base = syncEngine.resolveAccess(for: device)
                if let base { model.refreshInstalled(base: base) }
            }
        }
    }

    // MARK: On the iPod

    private var installedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("common.onThisIpod").font(.headline)
                Spacer()
                Button("common.removeEllipsis") { showRemoveConfirm = true }
                    .disabled(selectedInstalled.isEmpty || busy)
            }
            if !model.hasAuthorization {
                HStack(spacing: 8) {
                    Label("device.games.thisIpodHasNoGame",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundColor(.orange)
                    Button("device.games.chooseAuthorizationFile") {
                        model.chooseAuthorizationSource(installingTo: base, bsdName: device.bsdName)
                    }
                    .controlSize(.small)
                }
            }
            if model.operation == .removing {
                ProgressView(value: Double(model.completed), total: Double(max(model.total, 1)))
            }
            if model.installed.isEmpty {
                Text("device.games.noGamesAreInstalled").foregroundStyle(.secondary)
            } else {
                grid(model.installed, selection: $selectedInstalled)
            }
        }
    }

    // MARK: Available

    private var availableSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("device.games.availableGames").font(.headline)
                Spacer()
                if model.sourceName != nil {
                    TextField("common.search", text: $search)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 160)
                }
                if !model.hasDownloadedCollection {
                    Button("device.games.downloadCollection") { showDownloadConfirm = true }
                        .disabled(busy || model.collectionPhase != nil)
                }
                Button("common.chooseFolder") { model.chooseSource() }
                    .disabled(busy || model.collectionPhase != nil)
            }
            collectionStatus
            if let name = model.sourceName {
                HStack {
                    Text("device.games.fromSource \(name)").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if !candidates.isEmpty {
                        Button(selectedAvailable.count == candidates.count ? "common.selectNone" : "common.selectAll") {
                            selectedAvailable = selectedAvailable.count == candidates.count ? [] : Set(candidates.map(\.id))
                        }
                        .buttonStyle(.link)
                    }
                    Button("common.addToIpod") {
                        guard let base else { return }
                        model.install(candidates.filter { selectedAvailable.contains($0.id) }, to: base, bsdName: device.bsdName)
                        selectedAvailable = []
                    }
                    .disabled(selectedAvailable.isEmpty || busy)
                }
                if model.operation == .installing {
                    ProgressView(value: Double(model.completed), total: Double(max(model.total, 1)))
                }
                if candidates.isEmpty {
                    Text("device.games.noGamesToAddFrom").foregroundStyle(.secondary)
                } else {
                    grid(candidates, selection: $selectedAvailable)
                }
            } else {
                Text("device.games.downloadTheGameCollectionOr")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var collectionStatus: some View {
        if let phase = model.collectionPhase {
            HStack(spacing: 10) {
                switch phase {
                case .downloading(let fraction):
                    ProgressView(value: fraction)
                    Text("device.games.downloading \(Int(fraction * 100))").font(.caption)
                    Button("common.cancel") { model.cancelDownload() }
                case .verifying:
                    ProgressView().controlSize(.small)
                    Text("device.games.verifying").font(.caption)
                case .extracting:
                    ProgressView().controlSize(.small)
                    Text("device.games.unpacking").font(.caption)
                }
            }
        }
    }

    private func grid(_ games: [IPodGame], selection: Binding<Set<String>>) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
            ForEach(games) { game in
                let selected = selection.wrappedValue.contains(game.id)
                Button {
                    if selected { selection.wrappedValue.remove(game.id) } else { selection.wrappedValue.insert(game.id) }
                } label: {
                    VStack(spacing: 6) {
                        GameCover(url: game.artworkURL)
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.accentColor, lineWidth: selected ? 3 : 0))
                        Text(game.title)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                        Text("v\(game.version)")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 110)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct GameCover: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(.quaternary)
                    .overlay(Image(systemName: "gamecontroller").foregroundStyle(.secondary))
            }
        }
        .frame(width: 96, height: 96)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .task(id: url) {
            let data = await Task.detached { () -> Data? in
                guard let data = try? Data(contentsOf: url), data.count <= 4_194_304 else { return nil }
                return data
            }.value
            image = data.flatMap { NSImage(data: $0) }
        }
    }
}
