import SwiftUI
import AppKit

#if canImport(Libmpv)
import AVFoundation
import CoreMedia

// Plays the files AVFoundation cannot open. It owns an MPVPlayer, shows its frames and supplies the
// transport controls that AVPlayerView provides for the other format family.
struct MPVPlayerContainer: View {
    let request: VideoPlayRequest
    @Binding var videoSize: CGSize

    @State private var player: MPVPlayer?
    @State private var state = MPVPlaybackState()
    @State private var scrubPosition: Double?
    @State private var showsControls = true

    var body: some View {
        ZStack(alignment: .bottom) {
            if let player {
                MPVSurface(player: player)
            } else {
                Color.black
            }
            if showsControls { controls }
        }
        .background(Color.black)
        .onHover { showsControls = $0 }
        .task(id: request.path) { start() }
        .onDisappear { stop() }
    }

    private var controls: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Text(timeLabel(scrubPosition ?? state.position)).monospacedDigit()
                Slider(
                    value: Binding(get: { scrubPosition ?? state.position }, set: { scrubPosition = $0 }),
                    in: 0...max(state.duration, 1)
                ) { editing in
                    if !editing, let target = scrubPosition {
                        player?.seek(to: target)
                        scrubPosition = nil
                    }
                }
                .accessibilityLabel(Text("a11y.position"))
                Text(timeLabel(state.duration)).monospacedDigit()
            }
            HStack(spacing: 18) {
                Button { player?.seek(by: -10) } label: { Image(systemName: "gobackward.10") }
                    .accessibilityLabel(Text("a11y.back10"))
                Button { player?.togglePause() } label: {
                    Image(systemName: state.isPaused ? "play.fill" : "pause.fill")
                }
                .help(state.isPaused ? Text("common.play") : Text("common.pause"))
                .accessibilityLabel(state.isPaused ? Text("common.play") : Text("common.pause"))
                Button { player?.seek(by: 10) } label: { Image(systemName: "goforward.10") }
                    .accessibilityLabel(Text("a11y.forward10"))
                Spacer()
                Button { player?.cycleAudio() } label: { Image(systemName: "waveform") }
                    .help(Text("common.audioTrack"))
                    .accessibilityLabel(Text("common.audioTrack"))
                Button { player?.cycleSubtitles() } label: { Image(systemName: "captions.bubble") }
                    .help(Text("common.subtitles"))
                    .accessibilityLabel(Text("common.subtitles"))
                Image(systemName: "speaker.wave.2.fill")
                Slider(value: Binding(get: { state.volume }, set: { player?.setVolume($0) }), in: 0...100)
                    .frame(width: 90)
                    .help(Text("common.volume"))
                    .accessibilityLabel(Text("common.volume"))
            }
            .buttonStyle(.plain)
            .font(.title3)
        }
        .font(.caption)
        .foregroundStyle(.white)
        .padding(12)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
        .padding(12)
    }

    private func start() {
        stop()
        // Music keeps its own player and position; only its audio output must stop.
        PlayerEngine.shared.pause()
        guard let newPlayer = MPVPlayer() else { return }
        let path = request.path
        newPlayer.onState = { new in
            Task { @MainActor in
                state = new
                if new.videoSize != videoSize, new.videoSize.width > 0 { videoSize = new.videoSize }
                if new.position > 0 { VideoResume.save(new.position, for: path) }
            }
        }
        var startAt = 0.0
        if let saved = VideoResume.position(for: path), saved > 10 { startAt = saved }
        newPlayer.load(URL(fileURLWithPath: path), startAt: startAt)
        player = newPlayer
    }

    private func stop() {
        guard let player else { return }
        VideoResume.save(player.snapshot.position, for: request.path)
        player.shutdown()
        self.player = nil
    }

    private func timeLabel(_ seconds: Double) -> String {
        let total = Int(max(seconds, 0))
        let hours = total / 3600, minutes = total % 3600 / 60, secs = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%d:%02d", minutes, secs)
    }
}

// The layer shows each rendered frame as soon as it arrives; mpv paces playback itself, so no
// timebase is attached.
private struct MPVSurface: NSViewRepresentable {
    let player: MPVPlayer

    func makeNSView(context: Context) -> MPVSurfaceView {
        let view = MPVSurfaceView()
        view.attach(player)
        return view
    }

    func updateNSView(_ view: MPVSurfaceView, context: Context) {}
}

private final class MPVSurfaceView: NSView {
    private let displayLayer = AVSampleBufferDisplayLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        displayLayer.videoGravity = .resize
        displayLayer.backgroundColor = NSColor.black.cgColor
        layer = displayLayer
    }

    required init?(coder: NSCoder) { nil }

    func attach(_ player: MPVPlayer) {
        // The layer is only touched on the main queue; the closure itself runs on the render thread.
        nonisolated(unsafe) let layer = displayLayer
        player.onFrame = { buffer in
            guard let built = Self.sampleBuffer(buffer) else { return }
            nonisolated(unsafe) let sample = built
            DispatchQueue.main.async {
                if layer.status == .failed { layer.flush() }
                layer.enqueue(sample)
            }
        }
        sync(player)
        self.player = player
    }

    private weak var player: MPVPlayer?

    override func layout() {
        super.layout()
        if let player { sync(player) }
    }

    private func sync(_ player: MPVPlayer) {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        player.setRenderSize(width: Int(bounds.width * scale), height: Int(bounds.height * scale))
    }

    private nonisolated static func sampleBuffer(_ pixels: CVPixelBuffer) -> CMSampleBuffer? {
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixels, formatDescriptionOut: &format)
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixels, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample)
        if let sample,
           let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] {
            attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        return sample
    }
}
#endif
