import SwiftUI

// The app's Settings window, with two tabs:
//   1. "General" — appearance (light/dark/system) and theme color.
//   2. "Backgrounds" — album grid and song list background color/image.
//   3. "Shortcuts" — a reassignable list of keyboard shortcuts for menu actions,
//      grouped by category (File, Edit, View, Controls), with a reset-to-defaults action.
// All preferences are persisted via @AppStorage (backed by UserDefaults).
struct SettingsView: View {
    @EnvironmentObject private var appearanceManager: AppearanceManager
    @AppStorage("musicFolderBookmark") private var musicFolderBookmarkData: Data = Data()
    @AppStorage("videoFolderBookmark") private var videoFolderBookmarkData: Data = Data()
    @AppStorage("resumeLastSongOnLaunch") private var resumeLastSongOnLaunch: Bool = false
    @AppStorage("pauseOnOutputDeviceChange") private var pauseOnOutputDeviceChange: Bool = false
    // Selected Settings tab; persisted so menu commands can open a specific tab ("general", "backgrounds", "equalizer", "shortcuts").
    @AppStorage("settingsSelectedTab") private var selectedTab: String = "general"
    @ObservedObject private var stableVolumeIndex = StableVolumeIndex.shared
    @State private var showClearHistoryConfirm = false
    @State private var showResetAppearanceConfirm = false

    // Crossfade is wired up in the Playback section; the sound enhancer is declared
    // but not yet wired into a UI section (marked "todo" by the original author).
    @AppStorage("isCrossfadeEnabled") private var isCrossfadeEnabled: Bool = false
    @AppStorage("crossfadeDuration") private var crossfadeDuration: Double = 6.0
    @AppStorage("isStableVolumeEnabled") private var isStableVolumeEnabled: Bool = false
    @AppStorage("isSoundEnhancerEnabled") private var isSoundEnhancerEnabled: Bool = false
    @AppStorage("soundEnhancerIntensity") private var soundEnhancerIntensity: Double = 5.0

    // --- Keyboard shortcut preferences, each persisted individually ---
    // File menu shortcuts
    @AppStorage("shortcut.newPlaylist") private var shortcutNewPlaylist: String = "⌘⇧N"
    @AppStorage("shortcut.newSmartPlaylist") private var shortcutNewSmartPlaylist: String = "⌘⌥N"
    @AppStorage("shortcut.importMusic") private var shortcutImportMusic: String = "⌘O"
    @AppStorage("shortcut.importPlaylist") private var shortcutImportPlaylist: String = "⌘⇧O"
    @AppStorage("shortcut.exportPlaylist") private var shortcutExportPlaylist: String = "⌘⇧E"

    // Edit menu shortcuts
    @AppStorage("shortcut.deletePlaylist") private var shortcutDeletePlaylist: String = "⌫"
    @AppStorage("shortcut.find") private var shortcutFind: String = "⌘F"

    // View menu shortcuts
    @AppStorage("shortcut.showAsList") private var shortcutShowAsList: String = "⌘1"
    @AppStorage("shortcut.showAsAlbums") private var shortcutShowAsAlbums: String = "⌘2"
    @AppStorage("shortcut.showAsCoverFlow") private var shortcutShowAsCoverFlow: String = "⌘3"
    @AppStorage("shortcut.toggleUpNext") private var shortcutToggleUpNext: String = "⌘U"
    @AppStorage("shortcut.toggleLyrics") private var shortcutToggleLyrics: String = "⌘L"
    @AppStorage("shortcut.switchToMiniPlayer") private var shortcutSwitchToMiniPlayer: String = "⌘⇧M"
    @AppStorage("shortcut.toggleVisualizer") private var shortcutToggleVisualizer: String = "⌘T"
    @AppStorage("shortcut.showEqualizer") private var shortcutShowEqualizer: String = "⌘⌥E"

    // Playback control shortcuts
    @AppStorage("shortcut.playPause") private var shortcutPlayPause: String = "Space"
    @AppStorage("shortcut.nextSong") private var shortcutNextSong: String = "⌘→"
    @AppStorage("shortcut.previousSong") private var shortcutPreviousSong: String = "⌘←"
    @AppStorage("shortcut.increaseVolume") private var shortcutIncreaseVolume: String = "⌘↑"
    @AppStorage("shortcut.decreaseVolume") private var shortcutDecreaseVolume: String = "⌘↓"
    @AppStorage("shortcut.toggleMute") private var shortcutToggleMute: String = "⌘⇧↓"
    @AppStorage("shortcut.shuffle") private var shortcutShuffle: String = "⌘S"
    @AppStorage("shortcut.repeat") private var shortcutRepeat: String = "⌘R"

    var body: some View {
        TabView(selection: $selectedTab) {
            // MARK: - General Tab
            Form {
                Section(header: Text("settings.appearance")) {
                    // Segmented control for choosing app appearance; applying
                    // the new appearance is triggered explicitly via onChange
                    // rather than relying on the AppStorage write alone.
                    Picker("settings.appAppearance", selection: $appearanceManager.appAppearance) {
                        Text("settings.system").tag("system")
                        Text("settings.light").tag("light")
                        Text("settings.dark").tag("dark")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: appearanceManager.appAppearance) {
                        appearanceManager.applyAppearance()
                    }

                    // Explains the currently selected appearance option.
                    Text(helpText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(height: 40, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Section(header: Text("settings.themeColor")) {
                    HStack(spacing: 10) {
                        ForEach(ThemeColorOption.allCases) { option in
                            ThemeColorSwatch(
                                option: option,
                                isSelected: appearanceManager.themeColorName == option.rawValue
                            ) {
                                appearanceManager.themeColorName = option.rawValue
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section(header: Text("settings.library")) {
                    LabeledContent("settings.library.folder") {
                        Text(musicFolderPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Button("settings.library.change") {
                            NotificationCenter.default.post(name: .ChooseMusicFolderRequested, object: nil)
                        }
                        Button("settings.library.rescan") {
                            NotificationCenter.default.post(name: .RescanLibraryRequested, object: nil)
                        }
                        .disabled(musicFolderBookmarkData.isEmpty)
                    }
                    .controlSize(.small)

                    LabeledContent(String(localized: "Video Folder", defaultValue: "Video Folder")) {
                        Text(folderPath(for: videoFolderBookmarkData))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Button(String(localized: "Change…", defaultValue: "Change…")) {
                            NotificationCenter.default.post(name: .ChooseVideoFolderRequested, object: nil)
                        }
                        Button(String(localized: "Rescan Videos Now", defaultValue: "Rescan Videos Now")) {
                            NotificationCenter.default.post(name: .RescanVideosRequested, object: nil)
                        }
                        .disabled(videoFolderBookmarkData.isEmpty)
                    }
                    .controlSize(.small)
                }

                Section(header: Text("settings.playback")) {
                    Toggle("settings.playback.resumeLast", isOn: $resumeLastSongOnLaunch)
                    Toggle("settings.playback.pauseOnOutputChange", isOn: $pauseOnOutputDeviceChange)
                    Toggle("settings.playback.stableVolume", isOn: $isStableVolumeEnabled)
                        .onChange(of: isStableVolumeEnabled) { stableVolumeIndex.resync() }
                    if isStableVolumeEnabled {
                        stableVolumeStatus
                    }
                    Toggle("settings.playback.crossfade", isOn: $isCrossfadeEnabled)
                    HStack {
                        Text("1 s").font(.caption).foregroundStyle(.secondary)
                        Slider(value: $crossfadeDuration, in: 1...12)
                        Text("12 s").font(.caption).foregroundStyle(.secondary)
                    }
                    .disabled(!isCrossfadeEnabled)
                    .opacity(isCrossfadeEnabled ? 1 : 0.5)
                    Text(String(format: NSLocalizedString("settings.playback.crossfadeHelp", comment: ""), Int(crossfadeDuration.rounded())))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section(header: Text("settings.data")) {
                    HStack {
                        Button("settings.data.revealPlaylists") { revealPlaylistsInFinder() }
                        Button("settings.data.clearHistory") { showClearHistoryConfirm = true }
                        Button("settings.data.resetAppearance") { showResetAppearanceConfirm = true }
                    }
                    .controlSize(.small)
                }
            }
            .formStyle(.grouped)
            .frame(width: 480, height: 540)
            .tabItem { Label("settings.tab.general", systemImage: "gearshape") }
            .tag("general")
            .confirmationDialog("settings.data.clearHistoryConfirm", isPresented: $showClearHistoryConfirm, titleVisibility: .visible) {
                Button("settings.data.clear", role: .destructive) { clearPlayHistory() }
            } message: {
                Text("settings.data.clearHistoryMessage")
            }
            .confirmationDialog("settings.data.resetAppearanceConfirm", isPresented: $showResetAppearanceConfirm, titleVisibility: .visible) {
                Button("settings.background.reset", role: .destructive) { resetAllAppearance() }
            } message: {
                Text("settings.data.resetAppearanceMessage")
            }

            // MARK: - Backgrounds Tab
            // Per-view background customization: color style plus optional image.
            Form {
                Section(header: Text("settings.albumGrid")) {
                    BackgroundOptionsSection(target: .albumGrid)
                }

                Section(header: Text("settings.songList")) {
                    BackgroundOptionsSection(target: .songList)
                }
            }
            .formStyle(.grouped)
            .frame(width: 480, height: 540)
            .tabItem { Label("settings.backgrounds", systemImage: "photo") }
            .tag("backgrounds")

            // MARK: - Equalizer Tab
            EqualizerSettingsView()
                .frame(width: 480, height: 540)
                .tabItem { Label("settings.tab.equalizer", systemImage: "slider.vertical.3") }
                .tag("equalizer")

            // MARK: - Shortcuts Tab
            // Scrollable list of shortcut groups, each rendered as a card-like
            // section via the shortcutSection helper, plus a "Reset Defaults" action.
            ScrollView {
                VStack(spacing: 20) {
                    shortcutSection(title: "shortcuts.group.file") {
                        ShortcutAssignerRow(title: "menu.newPlaylist", shortcut: $shortcutNewPlaylist)
                        ShortcutAssignerRow(title: "menu.newSmartPlaylist", shortcut: $shortcutNewSmartPlaylist)
                        ShortcutAssignerRow(title: "menu.importMusic", shortcut: $shortcutImportMusic)
                        ShortcutAssignerRow(title: "menu.importPlaylist", shortcut: $shortcutImportPlaylist)
                        ShortcutAssignerRow(title: "menu.exportPlaylist", shortcut: $shortcutExportPlaylist)
                    }

                    shortcutSection(title: "shortcuts.group.edit") {
                        ShortcutAssignerRow(title: "menu.deletePlaylist", shortcut: $shortcutDeletePlaylist)
                        ShortcutAssignerRow(title: "menu.find", shortcut: $shortcutFind)
                    }

                    shortcutSection(title: "shortcuts.group.view") {
                        ShortcutAssignerRow(title: "menu.showAsList", shortcut: $shortcutShowAsList)
                        ShortcutAssignerRow(title: "menu.showAsAlbums", shortcut: $shortcutShowAsAlbums)
                        ShortcutAssignerRow(title: "menu.showAsCoverFlow", shortcut: $shortcutShowAsCoverFlow)
                        ShortcutAssignerRow(title: "menu.toggleUpNext", shortcut: $shortcutToggleUpNext)
                        ShortcutAssignerRow(title: "menu.toggleLyrics", shortcut: $shortcutToggleLyrics)
                        ShortcutAssignerRow(title: "menu.toggleVisualizer", shortcut: $shortcutToggleVisualizer)
                        ShortcutAssignerRow(title: "menu.switchToMiniPlayer", shortcut: $shortcutSwitchToMiniPlayer)
                        ShortcutAssignerRow(title: "menu.showEqualizer", shortcut: $shortcutShowEqualizer)
                    }

                    shortcutSection(title: "shortcuts.group.controls") {
                        ShortcutAssignerRow(title: "menu.playPause", shortcut: $shortcutPlayPause)
                        ShortcutAssignerRow(title: "menu.nextSong", shortcut: $shortcutNextSong)
                        ShortcutAssignerRow(title: "menu.previousSong", shortcut: $shortcutPreviousSong)
                        ShortcutAssignerRow(title: "menu.increaseVolume", shortcut: $shortcutIncreaseVolume)
                        ShortcutAssignerRow(title: "menu.decreaseVolume", shortcut: $shortcutDecreaseVolume)
                        ShortcutAssignerRow(title: "menu.toggleMute", shortcut: $shortcutToggleMute)
                        ShortcutAssignerRow(title: "menu.shuffle", shortcut: $shortcutShuffle)
                        ShortcutAssignerRow(title: "menu.repeat", shortcut: $shortcutRepeat)
                    }

                    // MARK: - Reset Actions Section
                    // Card with a button to restore every shortcut to its factory default.
                    VStack(spacing: 0) {
                        HStack {
                            Text("shortcuts.resetHint")
                                .font(.footnote)
                                .foregroundColor(.secondary)
                            Spacer()
                            Button("shortcuts.resetDefaults") {
                                resetToDefaultBindings()
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                    }
                    .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
                    .cornerRadius(6)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
                    .padding(.top, 5)
                }
                .padding(.horizontal)
                .padding(.top, 20)
                .padding(.bottom, 20)
            }
            .frame(width: 480, height: 540)
            .tabItem { Label("settings.tab.shortcuts", systemImage: "keyboard") }
            .tag("shortcuts")
        }
        .preferredColorScheme(appearanceManager.currentColorScheme())
        .tint(appearanceManager.themeColor)
        .environment(\.themeColor, appearanceManager.themeColor)
    }

    // Builds a titled, card-styled group of shortcut rows (used for File,
    // Edit, View, and Controls groups in the Shortcuts tab).
    @ViewBuilder
    private func shortcutSection<Content: View>(title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.tint)
                .textCase(.uppercase)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                content()
            }
            .background(Color(nsColor: .controlBackgroundColor))
            .cornerRadius(6)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color(nsColor: .separatorColor), lineWidth: 0.5)
            )
        }
    }

    // Progress of the Stable Volume index while it builds, then a short summary of what it found.
    @ViewBuilder
    private var stableVolumeStatus: some View {
        if stableVolumeIndex.isAnalyzing {
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(stableVolumeIndex.completed), total: Double(max(stableVolumeIndex.total, 1)))
                Text(String(format: NSLocalizedString("settings.playback.stableVolumeProgress", comment: ""), stableVolumeIndex.completed, stableVolumeIndex.total))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } else {
            Text(String(format: NSLocalizedString("settings.playback.stableVolumeSummary", comment: ""), stableVolumeIndex.adjustedCount))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    // Restores every shortcut @AppStorage value to its original factory default.
    private func resetToDefaultBindings() {
        shortcutNewPlaylist = "⌘⇧N"
        shortcutNewSmartPlaylist = "⌘⌥N"
        shortcutImportMusic = "⌘O"
        shortcutImportPlaylist = "⌘⇧O"
        shortcutExportPlaylist = "⌘⇧E"
        shortcutDeletePlaylist = "⌫"
        shortcutFind = "⌘F"
        shortcutShowAsList = "⌘1"
        shortcutShowAsAlbums = "⌘2"
        shortcutShowAsCoverFlow = "⌘3"
        shortcutToggleUpNext = "⌘U"
        shortcutToggleLyrics = "⌘L"
        shortcutSwitchToMiniPlayer = "⌘⇧M"
        shortcutShowEqualizer = "⌘⌥E"
        shortcutPlayPause = "Space"
        shortcutNextSong = "⌘→"
        shortcutPreviousSong = "⌘←"
        shortcutIncreaseVolume = "⌘↑"
        shortcutDecreaseVolume = "⌘↓"
        shortcutToggleMute = "⌘⇧↓"
        shortcutShuffle = "⌘S"
        shortcutRepeat = "⌘R"
    }

    // The music folder's path, resolved from the saved security-scoped bookmark (without opening access).
    private var musicFolderPath: String { folderPath(for: musicFolderBookmarkData) }

    private func folderPath(for bookmark: Data) -> String {
        var isStale = false
        guard !bookmark.isEmpty,
              let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &isStale)
        else { return NSLocalizedString("settings.library.noFolder", comment: "") }
        return url.path
    }

    // Shows the user playlists file (or its folder, if nothing has been saved yet) in Finder.
    private func revealPlaylistsInFinder() {
        let bundleID = Bundle.main.bundleIdentifier ?? "ClassicTunes"
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let directory = appSupport.appendingPathComponent(bundleID, isDirectory: true)
        let file = directory.appendingPathComponent("userPlaylists.v1.json")
        if FileManager.default.fileExists(atPath: file.path) {
            NSWorkspace.shared.activateFileViewerSelecting([file])
        } else {
            NSWorkspace.shared.open(directory)
        }
    }

    // Wipes play counts, Recently Played history and last-played dates, then tells the library to refresh.
    private func clearPlayHistory() {
        for key in ["playCounts", "playHistory", lastPlayedKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        NotificationCenter.default.post(name: .PlayHistoryDidClear, object: nil)
    }

    // Restores appearance mode, theme color and both view backgrounds to their defaults.
    private func resetAllAppearance() {
        appearanceManager.appAppearance = "system"
        appearanceManager.themeColorName = ThemeColorOption.blue.rawValue
        BackgroundTarget.albumGrid.resetStorage()
        BackgroundTarget.songList.resetStorage()
    }

    // Returns the localized help text describing the currently selected
    // appearance mode (system/light/dark), shown beneath the appearance picker.
    private var helpText: String {
        switch appearanceManager.appAppearance {
        case "light": return NSLocalizedString("settings.appearanceHelp.light", comment: "")
        case "dark": return NSLocalizedString("settings.appearanceHelp.dark", comment: "")
        default: return NSLocalizedString("settings.appearanceHelp.system", comment: "")
        }
    }
}

// A single circular swatch button in the Theme Color picker; shows a
// checkmark when it's the currently selected theme color.
struct ThemeColorSwatch: View {
    let option: ThemeColorOption
    let isSelected: Bool
    let onSelect: () -> Void

    // A rainbow swatch fill for the "system" option — the same convention macOS
    // itself uses for the "Multicolor" accent option in System Settings.
    private static let systemSwatchGradient = AngularGradient(
        gradient: Gradient(colors: [.red, .orange, .yellow, .green, .blue, .purple, .red]),
        center: .center
    )

    var body: some View {
        Button(action: onSelect) {
            Circle()
                .fill(option == .system ? AnyShapeStyle(Self.systemSwatchGradient) : AnyShapeStyle(option.color))
                .frame(width: 24, height: 24)
                .overlay(
                    Circle().stroke(Color(nsColor: .separatorColor), lineWidth: 0.5)
                )
                .overlay(
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.white)
                        .opacity(isSelected ? 1 : 0)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.labelKey)
        .help(option.labelKey)
    }
}

// A single row in the Shortcuts tab: a label plus a button that, when
// clicked, starts "listening" mode and captures the next key combo pressed.
struct ShortcutAssignerRow: View {
    let title: LocalizedStringKey
    @Binding var shortcut: String
    // True while waiting for the user to press a new key combination.
    @State private var isListening = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                    .font(.body)
                Spacer()
                Button(action: { isListening.toggle() }) {
                    // Shows "Press keys..." while listening, otherwise the
                    // currently assigned shortcut string.
                    Text(isListening ? NSLocalizedString("shortcuts.pressKeys", comment: "") : shortcut)
                        .font(.system(.body, design: .monospaced))
                        .frame(width: 110)
                }
                .buttonStyle(.bordered)
                .tint(isListening ? nil : Color.secondary)
                // Invisible helper view that installs/removes the actual
                // NSEvent key-down monitor used to capture the new shortcut.
                .background(ShortcutLocalMonitor(isListening: $isListening, shortcut: $shortcut))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            Divider().padding(.leading, 10)
        }
    }
}

// An invisible NSView-backed helper that installs a local NSEvent monitor
// for key-down events while `isListening` is true, translates the captured
// key combo (modifiers + key) into a display string, and writes it into
// `shortcut`. This is the actual mechanism behind ShortcutAssignerRow's
// "click to record a new shortcut" behavior.
struct ShortcutLocalMonitor: NSViewRepresentable {
    @Binding var isListening: Bool
    @Binding var shortcut: String

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                // Ignore key events unless this row is actively listening.
                guard isListening else { return event }

                // Special-case Space and Delete/Backspace, which don't map
                // cleanly to a printable character via charactersIgnoringModifiers.
                if event.keyCode == 49 { // Space
                    shortcut = "Space"
                    isListening = false
                    return nil
                }
                if event.keyCode == 51 { // Delete/Backspace
                    shortcut = "⌫"
                    isListening = false
                    return nil
                }

                // Build the modifier-symbol prefix (⌘⇧⌥) for the recorded combo.
                var modifiers = ""
                if event.modifierFlags.contains(.command) { modifiers += "⌘" }
                if event.modifierFlags.contains(.shift) { modifiers += "⇧" }
                if event.modifierFlags.contains(.option) { modifiers += "⌥" }
                if event.modifierFlags.contains(.control) { modifiers += " Boot" }

                // Translate the pressed key into a display string, mapping
                // arrow-key function-key characters to arrow glyphs.
                var keyStr = event.charactersIgnoringModifiers ?? ""
                if let first = keyStr.first {
                    if first == Character(UnicodeScalar(NSUpArrowFunctionKey)!) { keyStr = "↑" }
                    else if first == Character(UnicodeScalar(NSDownArrowFunctionKey)!) { keyStr = "↓" }
                    else if first == Character(UnicodeScalar(NSLeftArrowFunctionKey)!) { keyStr = "←" }
                    else if first == Character(UnicodeScalar(NSRightArrowFunctionKey)!) { keyStr = "→" }
                }

                if !keyStr.isEmpty {
                    // Commit the new shortcut string and stop listening.
                    shortcut = "\(modifiers)\(keyStr.uppercased())"
                    isListening = false
                    return nil
                }
                // Not listening for a recognizable key — let the event pass through.
                return event
            }
        }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

// Requests sent from Settings to ContentView, which owns the library and playback bookkeeping.
extension Notification.Name {
    static let ChooseMusicFolderRequested = Notification.Name("ChooseMusicFolderRequested")
    static let RescanLibraryRequested = Notification.Name("RescanLibraryRequested")
    static let ChooseVideoFolderRequested = Notification.Name("ChooseVideoFolderRequested")
    static let RescanVideosRequested = Notification.Name("RescanVideosRequested")
    static let PlayHistoryDidClear = Notification.Name("PlayHistoryDidClear")
}
