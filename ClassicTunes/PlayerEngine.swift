import Foundation
import AVFoundation
import MediaPlayer
import AppKit
import Combine
import CoreAudio

/// Playback position, kept out of `PlayerEngine` because it changes every second and would re-evaluate
/// every view observing the engine (notably `ContentView`). Only views that draw the position observe it.
final class PlaybackClock: ObservableObject {
    /// Fraction of the song played, 0...1.
    @Published var position: Double = 0.0
}

/// Owns playback state and logic as a process-lifetime singleton.
final class PlayerEngine: ObservableObject {
    static let shared = PlayerEngine()

    // MARK: - Published UI-facing state

    @Published var player: AVPlayer?
    @Published var selectedSong: Song?
    /// Identifies the Tunes Store preview currently loaded (its preview URL), or nil for normal library playback.
    @Published private(set) var previewKey: String?
    /// Observed separately from the engine; see `PlaybackClock`.
    let clock = PlaybackClock()
    var playbackPosition: Double {
        get { clock.position }
        set { clock.position = newValue }
    }
    /// Bumped when playback starts or stops, so views reading `player?.rate` refresh on play/pause.
    @Published private(set) var playStateRevision = 0
    @Published var playbackDuration: Double = 1.0
    @Published var upcomingSongs: [Song] = []
    @Published var currentPlaybackSongs: [Song] = []
    @Published var shuffleQueue: [Song] = []
    @Published var isSeeking = false

    @Published var isShuffleEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isShuffleEnabled, forKey: "isShuffleEnabled")
            if isShuffleEnabled {
                if let song = selectedSong {
                    rebuildShuffleQueue(startingFrom: song)
                }
            } else {
                shuffleQueue.removeAll()
                playedShuffleSongs.removeAll()
            }
            updateUpcomingSongs()
        }
    }

    @Published var isRepeatEnabled: Bool {
        didSet { UserDefaults.standard.set(isRepeatEnabled, forKey: "isRepeatEnabled") }
    }

    @Published var isRepeatOne: Bool {
        didSet {
            UserDefaults.standard.set(isRepeatOne, forKey: "isRepeatOne")
            updateUpcomingSongs()
        }
    }

    @Published var volume: Double {
        didSet {
            UserDefaults.standard.set(volume, forKey: "playerVolume")
            // During a crossfade the fade timer owns the player volumes.
            if fadeTimer == nil { player?.volume = effectiveVolume }
            #if canImport(Libmpv)
            mpvStream?.setVolume(volume * 100)
            #endif
            updateNowPlayingInfo()
        }
    }

    // MARK: - Internal bookkeeping (no UI binding needed)

    var playerItem: AVPlayerItem?
    private var rateObservation: NSKeyValueObservation?
    var timeObserverToken: Any?
    var playbackEndObserver: NSObjectProtocol?
    var manualQueue: [Song] = []
    var playedShuffleSongs: [Song] = []
    var isNavigatingBackward = false

    // Crossfade bookkeeping: while fading, the previous song's player keeps playing
    // in `fadingOutPlayer` as the new song's player fades in.
    private var crossfadeObserverToken: Any?
    private var crossfadeAttemptedItem: AVPlayerItem?
    private var isCrossfadeArmed = false
    private var fadingOutPlayer: AVPlayer?
    private var fadeTimer: Timer?
    private var fadeStartDate: Date?
    private var fadeLength: Double = 0

    // Stable Volume: per-song gain (<= 1) that evens out loudness between songs.
    private var songGain: Float = 1
    private var fadingOutGain: Float = 1
    private var lastStableVolumeState = false

    private var isStableVolumeEnabled: Bool {
        UserDefaults.standard.bool(forKey: "isStableVolumeEnabled")
    }

    /// Gain applied to the current song on top of the user's volume.
    private var gainFactor: Float { isStableVolumeEnabled ? songGain : 1 }
    private var effectiveVolume: Float { Float(volume) * gainFactor }

    /// Set by ContentView each time it appears; returns the current library, playlist or album context.
    var contextProvider: (Song?) -> [Song] = { _ in [] }

    /// Set by ContentView each time it appears; runs UI side effects (play counts, system playlists, lyrics) when a song starts.
    var onSongChanged: ((Song) -> Void)?

    private init() {
        isShuffleEnabled = UserDefaults.standard.bool(forKey: "isShuffleEnabled")
        isRepeatEnabled = UserDefaults.standard.bool(forKey: "isRepeatEnabled")
        isRepeatOne = UserDefaults.standard.bool(forKey: "isRepeatOne")
        volume = (UserDefaults.standard.object(forKey: "playerVolume") as? Double) ?? 0.5
        setupRemoteCommands()
        observeDefaultOutputDevice()
        lastStableVolumeState = isStableVolumeEnabled
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.isStableVolumeEnabled != self.lastStableVolumeState else { return }
            self.lastStableVolumeState = self.isStableVolumeEnabled
            self.refreshStableVolume()
        }
    }

    // MARK: - Stable Volume

    /// Measures the current song (cached after the first time) and applies its gain.
    private func refreshStableVolume() {
        if fadeTimer == nil { player?.volume = effectiveVolume }
        guard isStableVolumeEnabled, previewKey == nil, let song = selectedSong else { return }
        Task { @MainActor [weak self] in
            let gain = await StableVolumeIndex.shared.gain(for: song.url)
            guard let self, self.selectedSong?.id == song.id else { return }
            self.songGain = gain
            if self.fadeTimer == nil { self.player?.volume = self.effectiveVolume }
        }
    }

    // MARK: - Settings-driven behavior

    private static let lastSongPathKey = "lastPlayedSongPath"
    private static let lastPositionKey = "lastPlayedPositionSeconds"

    /// Pauses playback when the system's default output device changes (headphones
    /// unplugged, Bluetooth disconnected, etc.), if enabled in Settings.
    private func observeDefaultOutputDevice() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main) { [weak self] _, _ in
            guard let self,
                  UserDefaults.standard.bool(forKey: "pauseOnOutputDeviceChange"),
                  let player = self.player, player.rate != 0 else { return }
            player.pause()
            self.updateNowPlayingInfo()
        }
    }

    /// Loads the song that was playing when the app last quit, paused at its saved position,
    /// if "Resume last song on launch" is enabled and nothing is playing yet.
    func restoreLastSong(from library: [Song]) {
        guard UserDefaults.standard.bool(forKey: "resumeLastSongOnLaunch"),
              selectedSong == nil,
              let path = UserDefaults.standard.string(forKey: Self.lastSongPathKey),
              let song = library.first(where: { $0.url.path == path }) else { return }
        let seconds = UserDefaults.standard.double(forKey: Self.lastPositionKey)
        currentPlaybackSongs = contextProvider(song)
        setupNewPlayback(for: song, autoplay: false, startAt: seconds)
        updateUpcomingSongs()
    }

    // MARK: - Playback

    func playSong(_ song: Song) {
        currentPlaybackSongs = contextProvider(song)

        if isShuffleEnabled {
            if !isNavigatingBackward {
                if playedShuffleSongs.isEmpty || playedShuffleSongs.last?.id != song.id {
                    rebuildShuffleQueue(startingFrom: song)
                }
            }
        } else {
            playedShuffleSongs.removeAll()
        }

        isNavigatingBackward = false

        setupNewPlayback(for: song)
        updateUpcomingSongs()
    }

    // MARK: - Store previews

    /// Plays a Tunes Store preview through the main player so it shows in the toolbar,
    /// responds to system media controls, and skips library bookkeeping (play counts, history).
    func playPreview(url: URL, key: String, title: String, artist: String, album: String, genre: String, artworkURL: URL?) {
        let song = Song(url: url, title: title, artist: artist, album: album, genre: genre, duration: 30)
        currentPlaybackSongs = [song]
        setupNewPlayback(for: song, previewKey: key)

        guard let artworkURL else { return }
        Task { @MainActor [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: artworkURL),
                  let self, self.previewKey == key, var current = self.selectedSong else { return }
            current.artworkData = data
            self.selectedSong = current
            self.updateNowPlayingInfo()
        }
    }

    // MARK: - Podcasts

    /// Episodes stream through the main player like store previews: no play counts or history.
    /// A downloaded copy, when there is one, plays from disk instead of the network.
    func playEpisode(_ episode: PodcastEpisode, show: PodcastShow, localURL: URL? = nil) {
        guard let url = localURL ?? URL(string: episode.audioURL) else { return }
        let song = Song(url: url, title: episode.title, artist: show.title, album: show.title,
                        genre: "Podcast", duration: episode.duration)
        currentPlaybackSongs = [song]
        let key = episode.playbackKey
        // Picks up where the listener stopped, unless the episode was finished.
        let resume = PodcastProgressStore.shared.resumePosition(for: episode.id) ?? 0
        setupNewPlayback(for: song, startAt: resume, previewKey: key)

        // A dead link or unsupported file would otherwise leave the player silent with no explanation.
        itemStatusObservation = playerItem?.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            let detail = item.error?.localizedDescription ?? ""
            Task { @MainActor [weak self] in
                guard let self, self.previewKey == key else { return }
                self.stop()
                self.episodeError = detail
            }
        }

        guard let artworkURL = show.artworkURL.flatMap(URL.init(string:)) else { return }
        Task { @MainActor [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: artworkURL),
                  let self, self.previewKey == key, var current = self.selectedSong else { return }
            current.artworkData = data
            self.selectedSong = current
            self.updateNowPlayingInfo()
        }
    }

    // MARK: - Radio

    /// True while a radio stream is playing, which has no duration to seek within.
    var isLiveStream: Bool { previewKey?.hasPrefix(RadioStation.playbackKeyPrefix) == true }

    private var streamTitleObserver: StreamTitleObserver?
    private var itemStatusObservation: NSKeyValueObservation?

    /// Set when a radio stream cannot be played; the radio view shows it as an alert.
    @Published var streamError: String?

    /// Set when a podcast episode cannot be played; the podcasts view shows it as an alert.
    @Published var episodeError: String?

    private func failStream(key: String, detail: String) {
        guard previewKey == key else { return }
        stop()
        streamError = detail
    }
    private var isMPVPaused = false

    // AVPlayer cannot read Ogg Vorbis or Opus, so those streams are played by libmpv.
    #if canImport(Libmpv)
    private var mpvStream: MPVPlayer?
    #endif

    private var hasMPVStream: Bool {
        #if canImport(Libmpv)
        mpvStream != nil
        #else
        false
        #endif
    }

    /// Play state across both backends; views use this instead of reading `player?.rate`.
    var isPlaying: Bool { hasMPVStream ? !isMPVPaused : (player?.rate ?? 0) != 0 }

    private func setMPVPaused(_ paused: Bool) {
        #if canImport(Libmpv)
        guard let mpvStream else { return }
        isMPVPaused = paused
        mpvStream.setPaused(paused)
        playStateRevision += 1
        #endif
    }

    private func stopMPVStream() {
        #if canImport(Libmpv)
        mpvStream?.shutdown()
        mpvStream = nil
        #endif
    }

    private func startMPVStream(for station: RadioStation, song: Song) {
        #if canImport(Libmpv)
        stopCurrentPlayback()
        guard let mpv = MPVPlayer(audioOnly: true) else { return }
        let key = station.playbackKey
        previewKey = key
        selectedSong = song
        playbackDuration = 0
        playbackPosition = 0
        isMPVPaused = false
        mpv.onState = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, self.previewKey == key, self.hasMPVStream, self.isMPVPaused != state.isPaused else { return }
                self.isMPVPaused = state.isPaused
                self.playStateRevision += 1
                self.updateNowPlayingInfo()
            }
        }
        mpv.onError = { [weak self] detail in
            Task { @MainActor [weak self] in self?.failStream(key: key, detail: detail) }
        }
        mpv.onTitle = { [weak self] title in
            Task { @MainActor [weak self] in
                guard let self, self.previewKey == key, var current = self.selectedSong else { return }
                current.title = title
                current.artist = station.name
                self.selectedSong = current
                self.updateNowPlayingInfo()
            }
        }
        mpv.setVolume(volume * 100)
        mpvStream = mpv
        mpv.load(song.url)
        playStateRevision += 1
        updateNowPlayingInfo()
        #endif
    }

    /// Streams play like store previews: through the main player, without play counts or history.
    func playStation(_ station: RadioStation) {
        guard let url = RadioStore.validStreamURL(station.url) else { return }
        let song = Song(url: url, title: station.name, artist: NSLocalizedString("sidebar.radio", comment: ""),
                        album: "", genre: "", duration: 0)
        currentPlaybackSongs = [song]
        if VideoFormats.isMPVAvailable, OggAudio.isOgg(url) {
            startMPVStream(for: station, song: song)
            return
        }
        setupNewPlayback(for: song, previewKey: station.playbackKey)

        // Stations announce the current track in the stream; show it in place of the station name.
        guard let item = playerItem else { return }
        let key = station.playbackKey
        let observer = StreamTitleObserver { [weak self] title in
            Task { @MainActor [weak self] in
                guard let self, self.previewKey == key, var current = self.selectedSong else { return }
                current.title = title
                current.artist = station.name
                self.selectedSong = current
                self.updateNowPlayingInfo()
            }
        }
        item.add(observer.output)
        streamTitleObserver = observer

        // Streams AVFoundation rejects (Ogg behind an address with no file extension, rarer codecs) get a
        // second try in libmpv.
        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            let detail = item.error?.localizedDescription ?? ""
            Task { @MainActor [weak self] in
                guard let self, self.previewKey == key else { return }
                if VideoFormats.isMPVAvailable {
                    self.startMPVStream(for: station, song: song)
                } else {
                    self.failStream(key: key, detail: detail)
                }
            }
        }
    }

    /// Ends the current store preview and clears the player.
    func stopPreview() {
        guard previewKey != nil else { return }
        stopCurrentPlayback()
        previewKey = nil
        selectedSong = nil
        currentPlaybackSongs = []
        playbackPosition = 0
        updateNowPlayingInfo()
    }

    func playSongFromUpNext(_ song: Song) {
        manualQueue.removeAll { $0.id == song.id }
        shuffleQueue.removeAll { $0.id == song.id }
        playedShuffleSongs.append(song)
        setupNewPlayback(for: song)
        updateUpcomingSongs()
    }

    // The Ogg song being decoded for playback; cleared when another song is started.
    private var pendingOggPath: String?

    private func setupNewPlayback(for song: Song, autoplay: Bool = true, startAt seconds: Double = 0, previewKey: String? = nil) {
        stopCurrentPlayback()
        self.previewKey = previewKey
        pendingOggPath = nil

        // AVPlayer can't read Ogg, so the song is decoded first and played from the WAV.
        var playableURL = song.url
        // Streams are endless, so they are never decoded ahead of playback.
        if song.url.isFileURL, OggAudio.isOgg(song.url) {
            if let cached = OggPlaybackCache.cachedURL(for: song.url) {
                playableURL = cached
            } else {
                pendingOggPath = song.url.path
                Task { @MainActor [weak self] in
                    let decoded = try? await OggPlaybackCache.prepare(song.url)
                    // A different song may have been chosen while this one was decoding.
                    guard let self, self.pendingOggPath == song.url.path, decoded != nil else { return }
                    self.setupNewPlayback(for: song, autoplay: autoplay, startAt: seconds, previewKey: previewKey)
                }
                return
            }
        }

        let item = AVPlayerItem(url: playableURL)
        Equalizer.shared.attach(to: item)
        let newPlayer = AVPlayer(playerItem: item)
        let isCrossfading = fadingOutPlayer != nil
        songGain = 1
        newPlayer.volume = isCrossfading ? 0 : Float(volume)
        if seconds > 0 {
            newPlayer.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        }
        if autoplay {
            newPlayer.play()
        }
        if previewKey == nil {
            UserDefaults.standard.set(song.url.path, forKey: Self.lastSongPathKey)
            UserDefaults.standard.set(seconds, forKey: Self.lastPositionKey)
        }

        player = newPlayer
        playerItem = item
        selectedSong = song
        rateObservation = newPlayer.observe(\.rate, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.playStateRevision += 1 }
        }

        if let d = song.duration {
            playbackDuration = d
        } else {
            Task {
                let seconds = (try? await item.asset.load(.duration).seconds) ?? 0
                await MainActor.run { self.playbackDuration = seconds }
            }
        }

        playbackPosition = (seconds > 0 && playbackDuration > 0) ? min(seconds / playbackDuration, 1) : 0.0

        refreshStableVolume()

        setupTimeObserver(for: newPlayer)
        setupCrossfadeObserver(for: newPlayer)
        setupPlaybackCompletionHandler(for: item)
        if isCrossfading { beginFadeTimer() }
        updateNowPlayingInfo()

        // A restored (paused) song isn't a new play, so skip play counts/history.
        if autoplay && previewKey == nil {
            onSongChanged?(song)
        }
    }

    private func stopCurrentPlayback() {
        PodcastProgressStore.shared.flush()
        streamTitleObserver = nil
        itemStatusObservation = nil
        stopMPVStream()
        // An automatic crossfade lets the outgoing song keep playing instead of pausing it.
        let shouldCrossfade = isCrossfadeArmed && player?.rate != 0
        finishCrossfade()

        if let token = timeObserverToken {
            player?.removeTimeObserver(token)
            timeObserverToken = nil
        }
        if let token = crossfadeObserverToken {
            player?.removeTimeObserver(token)
            crossfadeObserverToken = nil
        }
        if let token = playbackEndObserver {
            NotificationCenter.default.removeObserver(token)
            playbackEndObserver = nil
        }
        if shouldCrossfade {
            fadingOutPlayer = player
            fadingOutGain = gainFactor
        } else {
            player?.pause()
        }
        playerItem = nil
        player = nil
    }

    // MARK: - Crossfade

    /// Watches playback and starts the next song early so it overlaps the end of this one.
    private func setupCrossfadeObserver(for player: AVPlayer) {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        crossfadeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            self?.checkCrossfade(at: time.seconds)
        }
    }

    private func checkCrossfade(at position: Double) {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "isCrossfadeEnabled"),
              !isRepeatOne, !isSeeking, fadeTimer == nil,
              let player, player.rate != 0,
              let item = playerItem, item !== crossfadeAttemptedItem else { return }

        let configured = (defaults.object(forKey: "crossfadeDuration") as? Double) ?? 6.0
        let fade = min(max(configured, 1), 12)
        let remaining = playbackDuration - position
        // Skip songs too short to fade (and a duration that hasn't loaded yet).
        guard playbackDuration > fade * 2, remaining <= fade, remaining > 0.3 else { return }

        // Only try once per song; playNext() does nothing at the end of the list.
        crossfadeAttemptedItem = item
        fadeLength = remaining
        isCrossfadeArmed = true
        playNext()
        isCrossfadeArmed = false
    }

    private func beginFadeTimer() {
        fadeStartDate = Date()
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.stepFade()
        }
        RunLoop.main.add(timer, forMode: .common)
        fadeTimer = timer
    }

    /// Equal-power curve so the combined loudness stays steady through the fade.
    private func stepFade() {
        guard let start = fadeStartDate else { return }
        let progress = min(Date().timeIntervalSince(start) / max(fadeLength, 0.1), 1)
        let base = Float(volume)
        fadingOutPlayer?.volume = base * fadingOutGain * Float(cos(progress * .pi / 2))
        player?.volume = base * gainFactor * Float(sin(progress * .pi / 2))
        if progress >= 1 { finishCrossfade() }
    }

    private func finishCrossfade() {
        fadeTimer?.invalidate()
        fadeTimer = nil
        fadeStartDate = nil
        fadingOutPlayer?.pause()
        fadingOutPlayer = nil
        player?.volume = effectiveVolume
    }

    private func setupTimeObserver(for player: AVPlayer) {
        if let token = timeObserverToken {
            player.removeTimeObserver(token)
            timeObserverToken = nil
        }
        let interval = CMTime(seconds: 1.0, preferredTimescale: 1)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self else { return }
            if !self.isSeeking {
                if self.previewKey == nil {
                    UserDefaults.standard.set(time.seconds, forKey: Self.lastPositionKey)
                } else if let key = self.previewKey, let id = PodcastEpisode.episodeID(fromKey: key) {
                    PodcastProgressStore.shared.record(id: id, position: time.seconds, duration: self.playbackDuration)
                }
                self.playbackPosition = self.isLiveStream ? 0 : time.seconds / max(self.playbackDuration, 0.1)
                self.updateNowPlayingPlaybackInfo()
            }
        }
    }

    private func setupPlaybackCompletionHandler(for item: AVPlayerItem) {
        if let token = playbackEndObserver {
            NotificationCenter.default.removeObserver(token)
            playbackEndObserver = nil
        }
        playbackEndObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.previewKey != nil {
                if let key = self.previewKey, let id = PodcastEpisode.episodeID(fromKey: key) {
                    PodcastProgressStore.shared.finish(id: id)
                }
                self.stopPreview()
            } else if self.isRepeatOne {
                self.player?.seek(to: .zero)
                self.player?.play()
                self.playbackPosition = 0.0
                self.updateNowPlayingInfo()
            } else {
                self.playNext()
            }
        }
    }

    func playNext() {
        guard previewKey == nil, let current = selectedSong else { return }

        if !isShuffleEnabled && !manualQueue.isEmpty {
            let next = manualQueue.removeFirst()
            playSong(next)
            return
        }

        if isShuffleEnabled {
            if shuffleQueue.isEmpty {
                if isRepeatEnabled || isRepeatOne {
                    let context = contextProvider(current)
                    let pool = context.filter { song in
                        if song.id == current.id { return false }
                        return !playedShuffleSongs.contains { $0.id == song.id }
                    }
                    if !pool.isEmpty {
                        shuffleQueue = pool.shuffled()
                    } else {
                        rebuildShuffleQueue(startingFrom: current)
                    }
                } else {
                    return
                }
            }

            if let next = shuffleQueue.first {
                shuffleQueue.removeFirst()
                playedShuffleSongs.append(next)
                playSong(next)
                return
            }
        }

        playNextSequentialSong(after: current)
    }

    func playPrevious() {
        guard previewKey == nil, let current = selectedSong else { return }

        isNavigatingBackward = true

        if isShuffleEnabled {
            if playedShuffleSongs.count > 1 {
                let justLeftSong = playedShuffleSongs.removeLast()
                if let previousSong = playedShuffleSongs.last {
                    shuffleQueue.insert(justLeftSong, at: 0)
                    playSong(previousSong)
                    return
                }
            } else if playedShuffleSongs.count == 1 {
                player?.seek(to: .zero)
                playbackPosition = 0.0
                updateNowPlayingPlaybackInfo()
                return
            }
            playRandomSong(excluding: current)
            return
        }

        playPreviousSequentialSong(before: current)
    }

    private func playRandomSong(excluding current: Song) {
        let pool = currentPlaybackSongs.filter { $0.id != current.id }
        if let randomSong = pool.randomElement() {
            playSong(randomSong)
        }
    }

    private func playNextSequentialSong(after current: Song) {
        currentPlaybackSongs = contextProvider(current)
        guard let currentIndex = currentPlaybackSongs.firstIndex(where: { $0.id == current.id }) else { return }

        let nextIndex = currentIndex + 1
        if nextIndex < currentPlaybackSongs.count {
            playSong(currentPlaybackSongs[nextIndex])
        } else if isRepeatEnabled || isRepeatOne {
            playSong(currentPlaybackSongs.first!)
        }
    }

    private func playPreviousSequentialSong(before current: Song) {
        currentPlaybackSongs = contextProvider(current)
        guard let currentIndex = currentPlaybackSongs.firstIndex(where: { $0.id == current.id }) else { return }

        let previousIndex = currentIndex - 1
        if previousIndex >= 0 {
            playSong(currentPlaybackSongs[previousIndex])
        } else if isRepeatEnabled || isRepeatOne {
            playSong(currentPlaybackSongs.last!)
        }
    }

    private func rebuildShuffleQueue(startingFrom current: Song) {
        let context = contextProvider(current)
        let pool = context.filter { $0.id != current.id }
        shuffleQueue = pool.shuffled()
        playedShuffleSongs.removeAll()
        playedShuffleSongs.append(current)
    }

    func addSongsNext(_ newSongs: [Song]) {
        guard !isRepeatOne else { return }

        DispatchQueue.main.async {
            let currentID = self.selectedSong?.id
            var seen = Set<UUID>()
            let filtered = newSongs.filter { s in
                guard s.id != currentID else { return false }
                if seen.contains(s.id) { return false }
                seen.insert(s.id)
                return true
            }
            guard !filtered.isEmpty else { return }

            if self.isShuffleEnabled {
                let ids = Set(filtered.map { $0.id })
                self.shuffleQueue.removeAll { ids.contains($0.id) }
                self.shuffleQueue.insert(contentsOf: filtered, at: 0)
            } else {
                let ids = Set(filtered.map { $0.id })
                self.manualQueue.removeAll { ids.contains($0.id) }
                self.manualQueue.insert(contentsOf: filtered, at: 0)
            }
            self.updateUpcomingSongs()
        }
    }

    func moveUpcomingSongs(from source: IndexSet, to destination: Int) {
        if isShuffleEnabled {
            let tail = shuffleQueue.count > upcomingSongs.count
                ? Array(shuffleQueue[upcomingSongs.count...])
                : []
            shuffleQueue = upcomingSongs + tail
        } else {
            manualQueue = upcomingSongs
        }
    }

    func updateUpcomingSongs() {
        guard let current = selectedSong else {
            upcomingSongs = []
            return
        }

        if isRepeatOne {
            upcomingSongs = []
            return
        }

        if isShuffleEnabled {
            upcomingSongs = Array(shuffleQueue.prefix(25))
            return
        }

        var computed: [Song] = []
        if let currentIndex = currentPlaybackSongs.firstIndex(where: { $0.id == current.id }) {
            let startIndex = currentIndex + 1
            let endIndex = min(startIndex + 25, currentPlaybackSongs.count)
            if startIndex < endIndex {
                computed = Array(currentPlaybackSongs[startIndex..<endIndex])
            }
            if isRepeatEnabled && computed.count < 25 {
                let needed = 25 - computed.count
                computed.append(contentsOf: currentPlaybackSongs.prefix(needed))
            }
        }

        let manualIDs = Set(manualQueue.map { $0.id })
        let filteredComputed = computed.filter { !manualIDs.contains($0.id) }
        upcomingSongs = manualQueue + filteredComputed
    }

    func handleSeek(_ value: Double) {
        if value == -1 {
            player?.volume = effectiveVolume
        } else {
            let seconds = value * playbackDuration
            let time = CMTime(seconds: seconds, preferredTimescale: 600)
            player?.seek(to: time)
            updateNowPlayingPlaybackInfo()
        }
    }

    func togglePlayPause() {
        if hasMPVStream {
            setMPVPaused(!isMPVPaused)
        } else if player?.rate != 0 {
            player?.pause()
            fadingOutPlayer?.pause()
        } else {
            player?.play()
            fadingOutPlayer?.play()
        }
        updateNowPlayingInfo()
    }

    func stop() {
        isCrossfadeArmed = false
        stopCurrentPlayback()
        fadingOutPlayer?.pause()
        previewKey = nil
        selectedSong = nil
        playbackPosition = 0
        playStateRevision += 1
        updateNowPlayingInfo()
    }

    func play() {
        setMPVPaused(false)
        player?.play()
        fadingOutPlayer?.play()
        updateNowPlayingInfo()
    }

    func pause() {
        PodcastProgressStore.shared.flush()
        setMPVPaused(true)
        player?.pause()
        fadingOutPlayer?.pause()
    }

    // MARK: - Remote commands / Now Playing

    private func setupRemoteCommands() {
        let commandCenter = MPRemoteCommandCenter.shared()

        commandCenter.playCommand.addTarget { [weak self] _ in
            guard let self, let player = self.player else { return .commandFailed }
            if player.rate == 0 {
                player.play()
                self.updateNowPlayingInfo()
                return .success
            }
            return .commandFailed
        }

        commandCenter.pauseCommand.addTarget { [weak self] _ in
            guard let self, let player = self.player else { return .commandFailed }
            if player.rate != 0 {
                player.pause()
                self.updateNowPlayingInfo()
                return .success
            }
            return .commandFailed
        }

        commandCenter.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self, let player = self.player else { return .commandFailed }
            if player.rate == 0 {
                player.play()
            } else {
                player.pause()
            }
            self.updateNowPlayingInfo()
            return .success
        }

        commandCenter.nextTrackCommand.addTarget { [weak self] _ in
            self?.playNext()
            return .success
        }

        commandCenter.previousTrackCommand.addTarget { [weak self] _ in
            self?.playPrevious()
            return .success
        }

        commandCenter.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let self, let player = self.player else { return .commandFailed }
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }

            let time = CMTime(seconds: event.positionTime, preferredTimescale: 600)
            player.seek(to: time)
            self.updateNowPlayingPlaybackInfo()
            return .success
        }
    }

    func updateNowPlayingInfo() {
        guard let song = selectedSong else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }

        var nowPlayingInfo = [String: Any]()
        nowPlayingInfo[MPMediaItemPropertyTitle] = song.title
        nowPlayingInfo[MPMediaItemPropertyArtist] = song.artist
        nowPlayingInfo[MPMediaItemPropertyAlbumTitle] = song.album
        nowPlayingInfo[MPMediaItemPropertyPlaybackDuration] = playbackDuration

        if let artworkImage = song.artworkImage {
            let artwork = MPMediaItemArtwork(boundsSize: artworkImage.size) { _ in artworkImage }
            nowPlayingInfo[MPMediaItemPropertyArtwork] = artwork
        }

        if let player = player {
            nowPlayingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] = player.currentTime().seconds
        }
        nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0

        MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo
    }

    func updateNowPlayingPlaybackInfo() {
        guard var nowPlayingInfo = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }

        if let player = player {
            nowPlayingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] = player.currentTime().seconds
        }
        nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0

        MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo
    }
}
