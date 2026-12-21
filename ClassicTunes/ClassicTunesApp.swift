import SwiftUI

// MARK: - Focused values used to wire menu commands to the focused window or scene.
// Help taken with Claude (and also in fixing type-check errors)

private struct DeletePlaylistActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct NewPlaylistActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct NewSmartPlaylistActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct ImportMusicActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct ImportPlaylistActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct ExportPlaylistActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct FocusSearchFieldActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct ShowListViewActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct ShowAlbumGridActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct ShowCoverFlowActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct ToggleUpNextActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct ShowUpNextValueKey: FocusedValueKey {
    typealias Value = Bool
}
private struct ToggleLyricsActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct ShowLyricsValueKey: FocusedValueKey {
    typealias Value = Bool
}
private struct ToggleVisualizerActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct ShowVisualizerValueKey: FocusedValueKey {
    typealias Value = Bool
}
private struct ToggleMiniPlayerActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct TogglePlayPauseActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct IsPlayingValueKey: FocusedValueKey {
    typealias Value = Bool
}
private struct PlayNextActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct PlayPreviousActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct IncreaseVolumeActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct DecreaseVolumeActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct ToggleMuteActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct IsMutedValueKey: FocusedValueKey {
    typealias Value = Bool
}
private struct ToggleShuffleActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct IsShuffleValueKey: FocusedValueKey {
    typealias Value = Bool
}
private struct CycleRepeatModeActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct IsRepeatAllValueKey: FocusedValueKey {
    typealias Value = Bool
}
private struct IsRepeatOneValueKey: FocusedValueKey {
    typealias Value = Bool
}
private struct ShowDuplicatesActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct ShowKeyboardShortcutsActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct ShowSongInfoActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    var deletePlaylistAction: (() -> Void)? {
        get { self[DeletePlaylistActionKey.self] }
        set { self[DeletePlaylistActionKey.self] = newValue }
    }
    var newPlaylistAction: (() -> Void)? {
        get { self[NewPlaylistActionKey.self] }
        set { self[NewPlaylistActionKey.self] = newValue }
    }
    var newSmartPlaylistAction: (() -> Void)? {
        get { self[NewSmartPlaylistActionKey.self] }
        set { self[NewSmartPlaylistActionKey.self] = newValue }
    }
    var importMusicAction: (() -> Void)? {
        get { self[ImportMusicActionKey.self] }
        set { self[ImportMusicActionKey.self] = newValue }
    }
    var importPlaylistAction: (() -> Void)? {
        get { self[ImportPlaylistActionKey.self] }
        set { self[ImportPlaylistActionKey.self] = newValue }
    }
    var exportPlaylistAction: (() -> Void)? {
        get { self[ExportPlaylistActionKey.self] }
        set { self[ExportPlaylistActionKey.self] = newValue }
    }
    var focusSearchFieldAction: (() -> Void)? {
        get { self[FocusSearchFieldActionKey.self] }
        set { self[FocusSearchFieldActionKey.self] = newValue }
    }
    var showListViewAction: (() -> Void)? {
        get { self[ShowListViewActionKey.self] }
        set { self[ShowListViewActionKey.self] = newValue }
    }
    var showAlbumGridAction: (() -> Void)? {
        get { self[ShowAlbumGridActionKey.self] }
        set { self[ShowAlbumGridActionKey.self] = newValue }
    }
    var showCoverFlowAction: (() -> Void)? {
        get { self[ShowCoverFlowActionKey.self] }
        set { self[ShowCoverFlowActionKey.self] = newValue }
    }
    var toggleUpNextAction: (() -> Void)? {
        get { self[ToggleUpNextActionKey.self] }
        set { self[ToggleUpNextActionKey.self] = newValue }
    }
    var showUpNextValue: Bool? {
        get { self[ShowUpNextValueKey.self] }
        set { self[ShowUpNextValueKey.self] = newValue }
    }
    var toggleLyricsAction: (() -> Void)? {
        get { self[ToggleLyricsActionKey.self] }
        set { self[ToggleLyricsActionKey.self] = newValue }
    }
    var showLyricsValue: Bool? {
        get { self[ShowLyricsValueKey.self] }
        set { self[ShowLyricsValueKey.self] = newValue }
    }
    var toggleVisualizerAction: (() -> Void)? {
        get { self[ToggleVisualizerActionKey.self] }
        set { self[ToggleVisualizerActionKey.self] = newValue }
    }
    var showVisualizerValue: Bool? {
        get { self[ShowVisualizerValueKey.self] }
        set { self[ShowVisualizerValueKey.self] = newValue }
    }
    var toggleMiniPlayerAction: (() -> Void)? {
        get { self[ToggleMiniPlayerActionKey.self] }
        set { self[ToggleMiniPlayerActionKey.self] = newValue }
    }
    var togglePlayPauseAction: (() -> Void)? {
        get { self[TogglePlayPauseActionKey.self] }
        set { self[TogglePlayPauseActionKey.self] = newValue }
    }
    var isPlayingValue: Bool? {
        get { self[IsPlayingValueKey.self] }
        set { self[IsPlayingValueKey.self] = newValue }
    }
    var playNextAction: (() -> Void)? {
        get { self[PlayNextActionKey.self] }
        set { self[PlayNextActionKey.self] = newValue }
    }
    var playPreviousAction: (() -> Void)? {
        get { self[PlayPreviousActionKey.self] }
        set { self[PlayPreviousActionKey.self] = newValue }
    }
    var increaseVolumeAction: (() -> Void)? {
        get { self[IncreaseVolumeActionKey.self] }
        set { self[IncreaseVolumeActionKey.self] = newValue }
    }
    var decreaseVolumeAction: (() -> Void)? {
        get { self[DecreaseVolumeActionKey.self] }
        set { self[DecreaseVolumeActionKey.self] = newValue }
    }
    var toggleMuteAction: (() -> Void)? {
        get { self[ToggleMuteActionKey.self] }
        set { self[ToggleMuteActionKey.self] = newValue }
    }
    var isMutedValue: Bool? {
        get { self[IsMutedValueKey.self] }
        set { self[IsMutedValueKey.self] = newValue }
    }
    var toggleShuffleAction: (() -> Void)? {
        get { self[ToggleShuffleActionKey.self] }
        set { self[ToggleShuffleActionKey.self] = newValue }
    }
    var isShuffleValue: Bool? {
        get { self[IsShuffleValueKey.self] }
        set { self[IsShuffleValueKey.self] = newValue }
    }
    var cycleRepeatModeAction: (() -> Void)? {
        get { self[CycleRepeatModeActionKey.self] }
        set { self[CycleRepeatModeActionKey.self] = newValue }
    }
    var isRepeatAllValue: Bool? {
        get { self[IsRepeatAllValueKey.self] }
        set { self[IsRepeatAllValueKey.self] = newValue }
    }
    var isRepeatOneValue: Bool? {
        get { self[IsRepeatOneValueKey.self] }
        set { self[IsRepeatOneValueKey.self] = newValue }
    }
    var showDuplicatesAction: (() -> Void)? {
        get { self[ShowDuplicatesActionKey.self] }
        set { self[ShowDuplicatesActionKey.self] = newValue }
    }
    var showKeyboardShortcutsAction: (() -> Void)? {
        get { self[ShowKeyboardShortcutsActionKey.self] }
        set { self[ShowKeyboardShortcutsActionKey.self] = newValue }
    }
    var showSongInfoAction: (() -> Void)? {
        get { self[ShowSongInfoActionKey.self] }
        set { self[ShowSongInfoActionKey.self] = newValue }
    }
}

extension Color {
    static let iTunesBlue = Color(red: 0.23, green: 0.51, blue: 0.85)
}

extension NSColor {
    static let iTunesBlue = NSColor(red: 0.23, green: 0.51, blue: 0.85, alpha: 1.0)
}

@main
struct ClassicTunesApp: App {
    @StateObject private var appearanceManager = AppearanceManager()
    @StateObject private var deviceMonitor = iPodDeviceMonitor()
    @StateObject private var syncEngine = iPodSyncEngine()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 1000, minHeight: 600)
                .background(Color.clear)
                .edgesIgnoringSafeArea(.top)
                .environmentObject(appearanceManager)
                .environmentObject(deviceMonitor)
                .environmentObject(syncEngine)
                .preferredColorScheme(appearanceManager.currentColorScheme())
                .id(appearanceManager.appAppearance)
                .tint(appearanceManager.themeColor)
                .environment(\.themeColor, appearanceManager.themeColor)
                .onAppear {
                    NSApp.appearance = NSAppearance(named: .aqua)
                    deviceMonitor.scanMountedVolumes()
                }
        }
        .windowStyle(HiddenTitleBarWindowStyle())
        .commands {
            CommandGroup(replacing: .sidebar) { }
            FileCommands()
            EditCommands()
            ViewCommands()
            ControlsCommands()
            HelpCommands()
        }

        // Videos play in their own window, apart from the music player.
        WindowGroup("Video", id: "video-player", for: VideoPlayRequest.self) { $request in
            if let request {
                VideoPlayerView(request: request)
                    .frame(minWidth: 480, minHeight: 270)
            }
        }
        .defaultSize(width: 960, height: 540)

        // Books open in their own window, apart from the music player.
        WindowGroup("Book", id: "book-reader", for: BookReadRequest.self) { $request in
            if let request {
                BookReaderView(request: request)
                    .frame(minWidth: 420, minHeight: 480)
            }
        }
        .defaultSize(width: 760, height: 900)

        Settings {
            SettingsView()
                .environmentObject(appearanceManager)
        }
    }
}

// MARK: - File menu

struct FileCommands: Commands {
    @FocusedValue(\.newPlaylistAction) private var newPlaylistAction: (() -> Void)?
    @FocusedValue(\.newSmartPlaylistAction) private var newSmartPlaylistAction: (() -> Void)?
    @FocusedValue(\.importMusicAction) private var importMusicAction: (() -> Void)?
    @FocusedValue(\.importPlaylistAction) private var importPlaylistAction: (() -> Void)?
    @FocusedValue(\.exportPlaylistAction) private var exportPlaylistAction: (() -> Void)?
    @FocusedValue(\.showSongInfoAction) private var showSongInfoAction: (() -> Void)?
    @FocusedValue(\.showDuplicatesAction) private var showDuplicatesAction: (() -> Void)?

    @AppStorage("shortcut.newPlaylist") private var shortcutNewPlaylist: String = "⌘⇧N"
    @AppStorage("shortcut.newSmartPlaylist") private var shortcutNewSmartPlaylist: String = "⌘⌥N"
    @AppStorage("shortcut.importMusic") private var shortcutImportMusic: String = "⌘O"
    @AppStorage("shortcut.importPlaylist") private var shortcutImportPlaylist: String = "⌘⇧O"
    @AppStorage("shortcut.exportPlaylist") private var shortcutExportPlaylist: String = "⌘⇧E"
    @AppStorage("shortcut.getInfo") private var shortcutGetInfo: String = "⌘I"

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("menu.newPlaylist") {
                newPlaylistAction?()
            }
            .dynamicShortcut(shortcutNewPlaylist)
            .disabled(newPlaylistAction == nil)

            Button("menu.newSmartPlaylist") {
                newSmartPlaylistAction?()
            }
            .dynamicShortcut(shortcutNewSmartPlaylist)
            .disabled(newSmartPlaylistAction == nil)

            Divider()

            Button("menu.importMusic") {
                importMusicAction?()
            }
            .dynamicShortcut(shortcutImportMusic)
            .disabled(importMusicAction == nil)

            Button("menu.importPlaylist") {
                importPlaylistAction?()
            }
            .dynamicShortcut(shortcutImportPlaylist)
            .disabled(importPlaylistAction == nil)

            Button("menu.exportPlaylist") {
                exportPlaylistAction?()
            }
            .dynamicShortcut(shortcutExportPlaylist)
            .disabled(exportPlaylistAction == nil)

            Button("menu.showDuplicates") {
                showDuplicatesAction?()
            }
            .disabled(showDuplicatesAction == nil)

            Divider()

            Button("menu.getInfo") {
                showSongInfoAction?()
            }
            .dynamicShortcut(shortcutGetInfo)
            .disabled(showSongInfoAction == nil)
        }
    }
}

// MARK: - Edit menu

struct EditCommands: Commands {
    @FocusedValue(\.deletePlaylistAction) private var deleteAction: (() -> Void)?
    @FocusedValue(\.focusSearchFieldAction) private var focusSearchFieldAction: (() -> Void)?

    @AppStorage("shortcut.deletePlaylist") private var shortcutDeletePlaylist: String = "⌫"
    @AppStorage("shortcut.find") private var shortcutFind: String = "⌘F"

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Divider()

            Button("menu.find") {
                focusSearchFieldAction?()
            }
            .dynamicShortcut(shortcutFind)
            .disabled(focusSearchFieldAction == nil)

            Button("menu.deletePlaylist") {
                deleteAction?()
            }
            .dynamicShortcut(shortcutDeletePlaylist)
            .disabled(deleteAction == nil)
        }
    }
}

// MARK: - View menu

struct ViewCommands: Commands {
    @FocusedValue(\.showListViewAction) private var showListViewAction: (() -> Void)?
    @FocusedValue(\.showAlbumGridAction) private var showAlbumGridAction: (() -> Void)?
    @FocusedValue(\.showCoverFlowAction) private var showCoverFlowAction: (() -> Void)?
    @FocusedValue(\.toggleUpNextAction) private var toggleUpNextAction: (() -> Void)?
    @FocusedValue(\.showUpNextValue) private var showUpNextValue: Bool?
    @FocusedValue(\.toggleLyricsAction) private var toggleLyricsAction: (() -> Void)?
    @FocusedValue(\.showLyricsValue) private var showLyricsValue: Bool?
    @FocusedValue(\.toggleVisualizerAction) private var toggleVisualizerAction: (() -> Void)?
    @FocusedValue(\.showVisualizerValue) private var showVisualizerValue: Bool?
    @FocusedValue(\.toggleMiniPlayerAction) private var toggleMiniPlayerAction: (() -> Void)?

    @AppStorage("visualizerStyle") private var visualizerStyle: String = VisualizerStyle.classic.rawValue
    @AppStorage("shortcut.toggleVisualizer") private var shortcutToggleVisualizer: String = "⌘T"
    @AppStorage("shortcut.showAsList") private var shortcutShowAsList: String = "⌘1"
    @AppStorage("shortcut.showAsAlbums") private var shortcutShowAsAlbums: String = "⌘2"
    @AppStorage("shortcut.showAsCoverFlow") private var shortcutShowAsCoverFlow: String = "⌘3"
    @AppStorage("shortcut.toggleUpNext") private var shortcutToggleUpNext: String = "⌘U"
    @AppStorage("shortcut.toggleLyrics") private var shortcutToggleLyrics: String = "⌘L"
    @AppStorage("shortcut.switchToMiniPlayer") private var shortcutSwitchToMiniPlayer: String = "⌘⇧M"
    @AppStorage("shortcut.showEqualizer") private var shortcutShowEqualizer: String = "⌘⌥E"

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Button("menu.showAsList") {
                showListViewAction?()
            }
            .dynamicShortcut(shortcutShowAsList)
            .disabled(showListViewAction == nil)

            Button("menu.showAsAlbums") {
                showAlbumGridAction?()
            }
            .dynamicShortcut(shortcutShowAsAlbums)
            .disabled(showAlbumGridAction == nil)

            Button("menu.showAsCoverFlow") {
                showCoverFlowAction?()
            }
            .dynamicShortcut(shortcutShowAsCoverFlow)
            .disabled(showCoverFlowAction == nil)

            Divider()

            Button((showUpNextValue ?? false) ? "menu.hideUpNext" : "menu.showUpNext") {
                toggleUpNextAction?()
            }
            .dynamicShortcut(shortcutToggleUpNext)
            .disabled(toggleUpNextAction == nil)

            Button((showLyricsValue ?? false) ? "menu.hideLyrics" : "menu.showLyrics") {
                toggleLyricsAction?()
            }
            .dynamicShortcut(shortcutToggleLyrics)
            .disabled(toggleLyricsAction == nil)

            Button((showVisualizerValue ?? false) ? "menu.hideVisualizer" : "menu.showVisualizer") {
                toggleVisualizerAction?()
            }
            .dynamicShortcut(shortcutToggleVisualizer)
            .disabled(toggleVisualizerAction == nil)

            Menu("menu.visualizerStyle") {
                Picker("menu.visualizerStyle", selection: $visualizerStyle) {
                    ForEach(VisualizerStyle.allCases) { style in
                        Text(style.titleKey).tag(style.rawValue)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }

            Divider()

            Button("menu.switchToMiniPlayer") {
                if let toggleMiniPlayerAction {
                    toggleMiniPlayerAction()
                } else {
                    // The main window isn't focused (e.g. the mini player is key), so there's no
                    // focused action; the main view listens for this to switch back.
                    NotificationCenter.default.post(name: .toggleMiniPlayerRequested, object: nil)
                }
            }
            .dynamicShortcut(shortcutSwitchToMiniPlayer)

            // Opens the Settings window directly on its Equalizer tab.
            Button("menu.showEqualizer") {
                UserDefaults.standard.set("equalizer", forKey: "settingsSelectedTab")
                openSettingsWindow()
            }
            .dynamicShortcut(shortcutShowEqualizer)
        }
    }
}

// MARK: - Controls menu

struct ControlsCommands: Commands {
    @FocusedValue(\.togglePlayPauseAction) private var togglePlayPauseAction: (() -> Void)?
    @FocusedValue(\.isPlayingValue) private var isPlayingValue: Bool?
    @FocusedValue(\.playNextAction) private var playNextAction: (() -> Void)?
    @FocusedValue(\.playPreviousAction) private var playPreviousAction: (() -> Void)?
    @FocusedValue(\.increaseVolumeAction) private var increaseVolumeAction: (() -> Void)?
    @FocusedValue(\.decreaseVolumeAction) private var decreaseVolumeAction: (() -> Void)?
    @FocusedValue(\.toggleMuteAction) private var toggleMuteAction: (() -> Void)?
    @FocusedValue(\.isMutedValue) private var isMutedValue: Bool?
    @FocusedValue(\.toggleShuffleAction) private var toggleShuffleAction: (() -> Void)?
    @FocusedValue(\.isShuffleValue) private var isShuffleValue: Bool?
    @FocusedValue(\.cycleRepeatModeAction) private var cycleRepeatModeAction: (() -> Void)?
    @FocusedValue(\.isRepeatAllValue) private var isRepeatAllValue: Bool?
    @FocusedValue(\.isRepeatOneValue) private var isRepeatOneValue: Bool?

    @AppStorage("shortcut.playPause") private var shortcutPlayPause: String = "Space"
    @AppStorage("shortcut.nextSong") private var shortcutNextSong: String = "⌘→"
    @AppStorage("shortcut.previousSong") private var shortcutPreviousSong: String = "⌘←"
    @AppStorage("shortcut.increaseVolume") private var shortcutIncreaseVolume: String = "⌘↑"
    @AppStorage("shortcut.decreaseVolume") private var shortcutDecreaseVolume: String = "⌘↓"
    @AppStorage("shortcut.toggleMute") private var shortcutToggleMute: String = "⌘⇧↓"
    @AppStorage("shortcut.shuffle") private var shortcutShuffle: String = "⌘S"
    @AppStorage("shortcut.repeat") private var shortcutRepeat: String = "⌘R"

    private var repeatLabel: LocalizedStringKey {
        if isRepeatOneValue == true { return "menu.repeatOne" }
        if isRepeatAllValue == true { return "menu.repeatOff" }
        return "menu.repeatAll"
    }

    var body: some Commands {
        CommandMenu("menu.controls") {
            Button((isPlayingValue ?? false) ? "menu.pause" : "menu.play") {
                togglePlayPauseAction?()
            }
            .dynamicShortcut(shortcutPlayPause)
            .disabled(togglePlayPauseAction == nil)

            Divider()

            Button("menu.nextSong") {
                playNextAction?()
            }
            .dynamicShortcut(shortcutNextSong)
            .disabled(playNextAction == nil)

            Button("menu.previousSong") {
                playPreviousAction?()
            }
            .dynamicShortcut(shortcutPreviousSong)
            .disabled(playPreviousAction == nil)

            Divider()

            Button("menu.increaseVolume") {
                increaseVolumeAction?()
            }
            .dynamicShortcut(shortcutIncreaseVolume)
            .disabled(increaseVolumeAction == nil)

            Button("menu.decreaseVolume") {
                decreaseVolumeAction?()
            }
            .dynamicShortcut(shortcutDecreaseVolume)
            .disabled(decreaseVolumeAction == nil)

            Button((isMutedValue ?? false) ? "menu.unmute" : "menu.mute") {
                toggleMuteAction?()
            }
            .dynamicShortcut(shortcutToggleMute)
            .disabled(toggleMuteAction == nil)

            Divider()

            Button("menu.shuffle") {
                toggleShuffleAction?()
            }
            .dynamicShortcut(shortcutShuffle)
            .disabled(toggleShuffleAction == nil)

            Button(repeatLabel) {
                cycleRepeatModeAction?()
            }
            .dynamicShortcut(shortcutRepeat)
            .disabled(cycleRepeatModeAction == nil)
        }
    }
}

// MARK: - Help menu

struct HelpCommands: Commands {
    @FocusedValue(\.showKeyboardShortcutsAction) private var showKeyboardShortcutsAction: (() -> Void)?

    var body: some Commands {
        CommandGroup(after: .help) {
            Divider()
            Button("menu.keyboardShortcuts") {
                showKeyboardShortcutsAction?()
            }
            .keyboardShortcut("/", modifiers: [.command, .shift])
            .disabled(showKeyboardShortcutsAction == nil)
        }
    }
}

// MARK: - Settings window helper

/// Invokes the app menu's "Settings…" item, which works on every supported macOS version; falls back to responder-chain selectors.
func openSettingsWindow() {
    NSApp.activate(ignoringOtherApps: true)
    if let appMenu = NSApp.mainMenu?.items.first?.submenu,
       let item = appMenu.items.first(where: { $0.keyEquivalent == "," }),
       let action = item.action {
        NSApp.sendAction(action, to: item.target, from: item)
        return
    }
    let selector = Selector(("showSettingsWindow:"))
    if !NSApp.sendAction(selector, to: nil, from: nil) {
        NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
    }
}

// MARK: - Dynamic Conversion Helper
extension View {
    func dynamicShortcut(_ shortcutString: String) -> some View {
        var modifiers: EventModifiers = []
        if shortcutString.contains("⌘") { modifiers.insert(.command) }
        if shortcutString.contains("⇧") { modifiers.insert(.shift) }
        if shortcutString.contains("⌥") { modifiers.insert(.option) }
        if shortcutString.contains("⌃") { modifiers.insert(.control) }
        
        var key: KeyEquivalent = " "
        if shortcutString.contains("Space") { key = .space }
        else if shortcutString.contains("⌫") { key = .delete }
        else if shortcutString.contains("↑") { key = .upArrow }
        else if shortcutString.contains("↓") { key = .downArrow }
        else if shortcutString.contains("←") { key = .leftArrow }
        else if shortcutString.contains("→") { key = .rightArrow }
        else if let lastChar = shortcutString.last {
            key = KeyEquivalent(lastChar.lowercased().first ?? lastChar)
        }
        
        return self.keyboardShortcut(key, modifiers: modifiers)
    }
}

extension Notification.Name {
    static let toggleMiniPlayerRequested = Notification.Name("ToggleMiniPlayerRequested")
}
