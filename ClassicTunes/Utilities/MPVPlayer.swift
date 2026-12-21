import Foundation
import CoreGraphics
import CoreImage
import CoreVideo

// Formats AVFoundation cannot open (MKV, AVI, WebM, WMV and so on) are played by libmpv instead.
// The whole engine is guarded so the app still builds before the MPVKit package is added.
nonisolated enum VideoFormats {
    static let native: Set<String> = ["mp4", "m4v", "mov"]
    static let mpvOnly: Set<String> = ["mkv", "avi", "webm", "wmv", "flv", "ts", "m2ts", "mpg", "mpeg", "ogv"]

    static var isMPVAvailable: Bool {
        #if canImport(Libmpv)
        true
        #else
        false
        #endif
    }

    static var scannedExtensions: Set<String> { isMPVAvailable ? native.union(mpvOnly) : native }

    static func needsMPV(_ url: URL) -> Bool { mpvOnly.contains(url.pathExtension.lowercased()) }
}

nonisolated struct MPVPlaybackState: Sendable {
    var position = 0.0
    var duration = 0.0
    var isPaused = true
    var volume = 100.0
    var videoSize = CGSize.zero
    var hasEnded = false
}

nonisolated struct MPVMediaInfo: Sendable {
    var title: String?
    var duration: Double
    var width: Int
    var height: Int
}

#if canImport(Libmpv)
import Libmpv
import AVFoundation
import CoreMedia

// libmpv draws with its software renderer into BGRA pixel buffers, so no OpenGL or Metal setup is
// needed and the same engine also produces library thumbnails without a window.
nonisolated final class MPVPlayer: @unchecked Sendable {
    var onState: (@Sendable (MPVPlaybackState) -> Void)?
    var onFrame: (@Sendable (CVPixelBuffer) -> Void)?
    // Radio stations announce the current track as an ICY title inside the stream.
    var onTitle: (@Sendable (String) -> Void)?
    // Called with mpv's own description when a file or stream cannot be opened or breaks off.
    var onError: (@Sendable (String) -> Void)?

    private var handle: OpaquePointer?
    private var renderContext: OpaquePointer?
    private let queue = DispatchQueue(label: "ClassicTunes.mpv")
    private let lock = NSLock()
    private var state = MPVPlaybackState()
    private var targetWidth = 1280
    private var targetHeight = 720
    private var frameCount = 0

    // A headless player decodes without opening an audio device, for probing and thumbnails.
    init?(headless: Bool = false, audioOnly: Bool = false) {
        guard let handle = mpv_create() else { return nil }
        self.handle = handle
        option("vo", "libmpv")
        option("hwdec", "videotoolbox-copy")
        option("keep-open", "yes")
        option("idle", "yes")
        option("osc", "no")
        option("input-default-bindings", "no")
        option("terminal", "no")
        option("load-scripts", "no")
        option("ytdl", "no")
        option("load-stats-overlay", "no")
        option("load-console", "no")
        option("load-auto-profiles", "no")
        option("load-select", "no")
        option("load-positioning", "no")
        option("load-commands", "no")
        option("load-context-menu", "no")
        option("config", "no")
        // Radio streams have no picture, so skip video decoding entirely.
        if audioOnly { option("vid", "no") }
        if headless {
            option("ao", "null")
            option("aid", "no")
        }
        guard mpv_initialize(handle) >= 0 else {
            mpv_terminate_destroy(handle)
            self.handle = nil
            return nil
        }
        guard createRenderContext() else {
            mpv_terminate_destroy(handle)
            self.handle = nil
            return nil
        }
        for name in ["time-pos", "duration", "volume"] {
            mpv_observe_property(handle, 0, name, MPV_FORMAT_DOUBLE)
        }
        mpv_observe_property(handle, 0, "pause", MPV_FORMAT_FLAG)
        mpv_observe_property(handle, 0, "dwidth", MPV_FORMAT_INT64)
        mpv_observe_property(handle, 0, "dheight", MPV_FORMAT_INT64)
        mpv_observe_property(handle, 0, "eof-reached", MPV_FORMAT_FLAG)
        mpv_observe_property(handle, 0, "metadata/by-key/icy-title", MPV_FORMAT_STRING)
        mpv_set_wakeup_callback(handle, { context in
            guard let context else { return }
            Unmanaged<MPVPlayer>.fromOpaque(context).takeUnretainedValue().drainEvents()
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    // Must be called before the last reference is dropped: libmpv holds unretained pointers to self.
    func shutdown() {
        queue.sync {
            guard let handle else { return }
            mpv_set_wakeup_callback(handle, nil, nil)
            if let renderContext {
                mpv_render_context_set_update_callback(renderContext, nil, nil)
                mpv_render_context_free(renderContext)
                self.renderContext = nil
            }
            mpv_terminate_destroy(handle)
            self.handle = nil
            onState = nil
            onFrame = nil
            onTitle = nil
            onError = nil
        }
    }

    // MARK: Commands

    func load(_ url: URL, startAt seconds: Double = 0, paused: Bool = false) {
        queue.async { [self] in
            guard let handle else { return }
            mpv_set_property_string(handle, "start", seconds > 0 ? String(seconds) : "none")
            mpv_set_property_string(handle, "pause", paused ? "yes" : "no")
            run(["loadfile", url.isFileURL ? url.path : url.absoluteString])
        }
    }

    func setPaused(_ paused: Bool) { setProperty("pause", paused ? "yes" : "no") }
    func togglePause() { run(["cycle", "pause"]) }
    func seek(to seconds: Double) { run(["seek", String(max(0, seconds)), "absolute"]) }
    func seek(by seconds: Double) { run(["seek", String(seconds), "relative"]) }
    func setVolume(_ volume: Double) { setProperty("volume", String(min(max(volume, 0), 130))) }
    func cycleSubtitles() { run(["cycle", "sub"]) }
    func cycleAudio() { run(["cycle", "audio"]) }

    // Tells the renderer how many pixels the view has, so mpv scales and letterboxes the picture itself.
    func setRenderSize(width: Int, height: Int) {
        lock.lock()
        targetWidth = max(16, min(width, 3840))
        targetHeight = max(16, min(height, 2160))
        lock.unlock()
        queue.async { [self] in renderFrame(force: true) }
    }

    var snapshot: MPVPlaybackState {
        lock.lock(); defer { lock.unlock() }
        return state
    }

    var framesRendered: Int {
        lock.lock(); defer { lock.unlock() }
        return frameCount
    }

    // MARK: Internals

    private func option(_ name: String, _ value: String) {
        mpv_set_option_string(handle, name, value)
    }

    private func setProperty(_ name: String, _ value: String) {
        queue.async { [self] in
            guard let handle else { return }
            mpv_set_property_string(handle, name, value)
        }
    }

    private func run(_ arguments: [String]) {
        queue.async { [self] in
            guard let handle else { return }
            var owned: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) }
            owned.append(nil)
            defer { owned.forEach { free($0) } }
            var pointers: [UnsafePointer<CChar>?] = owned.map { $0.map { UnsafePointer($0) } }
            mpv_command(handle, &pointers)
        }
    }

    private func createRenderContext() -> Bool {
        var context: OpaquePointer?
        let created = "sw".withCString { api -> Int32 in
            var params = [
                mpv_render_param(type: MPV_RENDER_PARAM_API_TYPE, data: UnsafeMutableRawPointer(mutating: api)),
                mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil)
            ]
            return mpv_render_context_create(&context, handle, &params)
        }
        guard created >= 0, let context else { return false }
        renderContext = context
        mpv_render_context_set_update_callback(context, { raw in
            guard let raw else { return }
            let player = Unmanaged<MPVPlayer>.fromOpaque(raw).takeUnretainedValue()
            player.queue.async { player.renderFrame(force: false) }
        }, Unmanaged.passUnretained(self).toOpaque())
        return true
    }

    private func renderFrame(force: Bool) {
        guard let renderContext else { return }
        let flags = mpv_render_context_update(renderContext)
        guard force || flags & UInt64(MPV_RENDER_UPDATE_FRAME.rawValue) != 0 else { return }

        lock.lock()
        let width = targetWidth, height = targetHeight
        lock.unlock()

        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes, &buffer)
        guard let buffer else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        var size: [Int32] = [Int32(width), Int32(height)]
        var stride = CVPixelBufferGetBytesPerRow(buffer)
        let base = CVPixelBufferGetBaseAddress(buffer)
        size.withUnsafeMutableBufferPointer { sizePointer in
            "bgr0".withCString { format in
                withUnsafeMutablePointer(to: &stride) { stridePointer in
                    var params = [
                        mpv_render_param(type: MPV_RENDER_PARAM_SW_SIZE, data: UnsafeMutableRawPointer(sizePointer.baseAddress)),
                        mpv_render_param(type: MPV_RENDER_PARAM_SW_FORMAT, data: UnsafeMutableRawPointer(mutating: format)),
                        mpv_render_param(type: MPV_RENDER_PARAM_SW_STRIDE, data: UnsafeMutableRawPointer(stridePointer)),
                        mpv_render_param(type: MPV_RENDER_PARAM_SW_POINTER, data: base),
                        mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil)
                    ]
                    mpv_render_context_render(renderContext, &params)
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        lock.lock()
        frameCount += 1
        lock.unlock()
        onFrame?(buffer)
    }

    private func drainEvents() {
        queue.async { [self] in
            while let handle {
                guard let event = mpv_wait_event(handle, 0)?.pointee, event.event_id != MPV_EVENT_NONE else { return }
                if event.event_id == MPV_EVENT_SHUTDOWN { return }
                if event.event_id == MPV_EVENT_END_FILE, let data = event.data {
                    let end = data.assumingMemoryBound(to: mpv_event_end_file.self).pointee
                    if end.reason == MPV_END_FILE_REASON_ERROR {
                        onError?(String(cString: mpv_error_string(end.error)))
                    }
                }
                if event.event_id == MPV_EVENT_PROPERTY_CHANGE, let data = event.data {
                    apply(data.assumingMemoryBound(to: mpv_event_property.self).pointee)
                }
            }
        }
    }

    private func apply(_ property: mpv_event_property) {
        guard let raw = property.data else { return }
        let name = String(cString: property.name)
        lock.lock()
        switch property.format {
        case MPV_FORMAT_DOUBLE:
            let value = raw.assumingMemoryBound(to: Double.self).pointee
            switch name {
            case "time-pos": state.position = value
            case "duration": state.duration = value
            case "volume": state.volume = value
            default: break
            }
        case MPV_FORMAT_FLAG:
            let value = raw.assumingMemoryBound(to: Int32.self).pointee != 0
            if name == "pause" { state.isPaused = value }
            if name == "eof-reached" { state.hasEnded = value }
        case MPV_FORMAT_STRING:
            lock.unlock()
            if name == "metadata/by-key/icy-title",
               let text = raw.assumingMemoryBound(to: UnsafePointer<CChar>?.self).pointee {
                onTitle?(String(cString: text))
            }
            return
        case MPV_FORMAT_INT64:
            let value = CGFloat(raw.assumingMemoryBound(to: Int64.self).pointee)
            if name == "dwidth" { state.videoSize.width = value }
            if name == "dheight" { state.videoSize.height = value }
        default: break
        }
        let current = state
        lock.unlock()
        onState?(current)
    }
}

// MARK: Library support

extension MPVPlayer {
    // Reads the container's duration and picture size without showing anything.
    static func probe(_ url: URL) async -> MPVMediaInfo? {
        guard let player = MPVPlayer(headless: true) else { return nil }
        defer { player.shutdown() }
        player.setRenderSize(width: 64, height: 36)
        player.load(url, paused: true)
        for _ in 0..<100 {
            let state = player.snapshot
            if state.duration > 0, state.videoSize.width > 0 {
                return MPVMediaInfo(title: nil, duration: state.duration,
                                    width: Int(state.videoSize.width), height: Int(state.videoSize.height))
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return nil
    }

    // A frame a tenth of the way in, like the AVFoundation thumbnails.
    static func thumbnail(_ url: URL, duration: Double) async -> CGImage? {
        guard let player = MPVPlayer(headless: true) else { return nil }
        defer { player.shutdown() }
        player.setRenderSize(width: 640, height: 360)
        let seconds = duration > 2 ? min(max(duration * 0.1, 1), 120) : 0
        let box = FrameBox()
        player.onFrame = { buffer in box.store(buffer) }
        player.load(url, startAt: seconds, paused: true)
        for _ in 0..<80 {
            // Frames arrive before the seek lands, so wait for the position to reach the start point.
            if player.snapshot.position >= seconds - 0.5, player.framesRendered > 0, let buffer = box.latest {
                let image = CIImage(cvPixelBuffer: buffer)
                return CIContext().createCGImage(image, from: image.extent)
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return nil
    }
}

private nonisolated final class FrameBox: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: CVPixelBuffer?
    var latest: CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return buffer }
    func store(_ new: CVPixelBuffer) { lock.lock(); buffer = new; lock.unlock() }
}
#endif
