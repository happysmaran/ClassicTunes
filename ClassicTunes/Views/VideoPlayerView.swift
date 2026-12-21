import SwiftUI
import AVKit
import AppKit

// The pop-out window for movies and episodes. It is its own scene with a normal title bar, and
// it never touches the music player's capsule, queue or Now Playing state, which belong to
// songs. Starting a video only pauses the music so the two don't play over each other.
struct VideoPlayerView: View {
    let request: VideoPlayRequest

    @State private var player: AVPlayer?
    @State private var timeObserver: Any?
    @State private var videoSize: CGSize = .zero
    @State private var window: NSWindow?
    // Files AVFoundation cannot open, and mp4s whose codecs it rejects, go to libmpv.
    @State private var usesMPV = false

    var body: some View {
        Group {
            if usesMPV {
                #if canImport(Libmpv)
                MPVPlayerContainer(request: request, videoSize: $videoSize)
                #endif
            } else if let player {
                VideoSurface(player: player)
            } else {
                Color.black
            }
        }
        .background(Color.black)
        .background(WindowReader { window = $0 })
        .navigationTitle(request.title)
        .task(id: request.path) { await start() }
        .onChange(of: videoSize) { _, size in fit(window, to: size) }
        .onChange(of: window) { _, window in fit(window, to: videoSize) }
        .onDisappear { stop() }
    }

    private func start() async {
        stop()
        let url = URL(fileURLWithPath: request.path)
        if VideoFormats.isMPVAvailable, VideoFormats.needsMPV(url) {
            usesMPV = true
            return
        }
        // Music keeps its own player and position; only its audio output must stop.
        PlayerEngine.shared.pause()

        let asset = AVURLAsset(url: url)
        if VideoFormats.isMPVAvailable, (try? await asset.load(.isPlayable)) == false {
            usesMPV = true
            return
        }
        let item = AVPlayerItem(asset: asset)
        let newPlayer = AVPlayer(playerItem: item)

        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let natural = try? await track.load(.naturalSize),
           let transform = try? await track.load(.preferredTransform) {
            let oriented = natural.applying(transform)
            videoSize = CGSize(width: abs(oriented.width), height: abs(oriented.height))
        }

        // Pick up where the last viewing stopped, unless that was in the credits.
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        if let saved = VideoResume.position(for: request.path), saved > 10, duration == 0 || saved < duration - 30 {
            await newPlayer.seek(to: CMTime(seconds: saved, preferredTimescale: 600))
        }

        let path = request.path
        timeObserver = newPlayer.addPeriodicTimeObserver(forInterval: CMTime(seconds: 5, preferredTimescale: 1), queue: .main) { time in
            VideoResume.save(time.seconds, for: path)
        }
        player = newPlayer
        newPlayer.play()
    }

    private func stop() {
        guard let player else { return }
        VideoResume.save(player.currentTime().seconds, for: request.path)
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player.pause()
        self.player = nil
    }

    // Keeping the window's shape equal to the picture avoids black bars around the video.
    private func fit(_ window: NSWindow?, to size: CGSize) {
        guard let window, size.width > 0, size.height > 0 else { return }
        window.contentAspectRatio = size
        let screen = window.screen?.visibleFrame.size ?? CGSize(width: 1280, height: 800)
        let scale = min(1, min(screen.width * 0.8 / size.width, screen.height * 0.8 / size.height))
        window.setContentSize(CGSize(width: size.width * scale, height: size.height * scale))
        window.center()
    }
}

// AVPlayerView supplies the standard transport bar, scrubbing, full screen and AirPlay.
private struct VideoSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        view.allowsPictureInPicturePlayback = true
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}

// Hands the hosting NSWindow back to SwiftUI, which has no API for window sizing.
private struct WindowReader: NSViewRepresentable {
    let onChange: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onChange(view.window) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { onChange(view.window) }
    }
}

// Last position per file, so closing a movie halfway and reopening it resumes.
nonisolated enum VideoResume {
    private static let key = "videoResumePositions"

    static func position(for path: String) -> Double? {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: Double])?[path]
    }

    static func save(_ seconds: Double, for path: String) {
        guard seconds.isFinite, seconds >= 0 else { return }
        var all = (UserDefaults.standard.dictionary(forKey: key) as? [String: Double]) ?? [:]
        all[path] = seconds
        UserDefaults.standard.set(all, forKey: key)
    }
}
