import Foundation
import AVFoundation
import CoreMedia
import VideoToolbox

// An iPod lists any file it is given but only plays H.264 Baseline video inside its size, bitrate and
// level limits, so a source that exceeds them has to be re-encoded before it is copied over.
nonisolated enum VideoPreparer {

    nonisolated struct Facts: Equatable {
        var isH264Baseline = false
        var levelIDC = 0
        var width = 0
        var height = 0
        var fps = 0.0
        var videoKbps = 0
        // True when there is no audio, or it is AAC with at most two channels.
        var audioIsPlayable = true
        var containerIsMP4 = false
    }

    nonisolated struct Prepared {
        let url: URL
        // True when `url` is a temporary re-encode the caller must delete after copying it.
        let isTemporary: Bool
    }

    nonisolated struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    // Pure so the compatibility rules can be tested without a video file.
    static func isCompatible(_ facts: Facts, limits: VideoLimits) -> Bool {
        facts.isH264Baseline
            && facts.containerIsMP4
            && facts.audioIsPlayable
            && facts.levelIDC > 0 && facts.levelIDC <= limits.maxLevelIDC
            && facts.width > 0 && facts.width <= limits.maxWidth
            && facts.height > 0 && facts.height <= limits.maxHeight
            // A Nano 3G showed a black screen and exited on a 320×180 file, while the same picture
            // letterboxed to 320×240 played. Heights that are not whole macroblocks need cropping
            // in the decoder, which that firmware does not handle.
            && facts.width % 16 == 0 && facts.height % 16 == 0
            && facts.fps > 0 && facts.fps <= limits.maxFPS + 0.01
            && facts.videoKbps > 0 && facts.videoKbps <= limits.maxVideoKbps
    }

    // Filling the model's bitrate limit made a 70 MB video 220 MB with no visible gain, because the
    // small screen needs far fewer bits. The output keeps the source's bitrate so file size stays
    // close to the original, capped at the quality-adequate rate for the frame size and always
    // below the model's limit so rate-control overshoot stays inside it.
    static func targetVideoBitsPerSecond(limits: VideoLimits, sourceBitsPerSecond: Double? = nil) -> Int {
        let hardCap = limits.maxVideoKbps * 900
        let adequate = Int(0.15 * Double(limits.maxWidth * limits.maxHeight) * limits.maxFPS)
        var target = min(hardCap, adequate)
        if let source = sourceBitsPerSecond, source > 0 {
            target = min(target, max(100_000, Int(source)))
        }
        return target
    }

    static func estimatedBytes(durationSeconds: Double, limits: VideoLimits) -> Int64 {
        let bitsPerSecond = Double(targetVideoBitsPerSecond(limits: limits) + VideoLimits.audioKbps * 1000)
        return Int64(durationSeconds * bitsPerSecond / 8)
    }

    // MARK: Probing

    static func inspect(_ url: URL) async throws -> Facts {
        let asset = AVURLAsset(url: url)
        guard let video = try await asset.loadTracks(withMediaType: .video).first else {
            throw Failure(message: "This file has no video track.")
        }
        var facts = Facts()
        facts.containerIsMP4 = ["m4v", "mp4"].contains(url.pathExtension.lowercased())

        let size = try await video.load(.naturalSize)
        let transform = try await video.load(.preferredTransform)
        let shown = CGRect(origin: .zero, size: size).applying(transform)
        facts.width = Int(abs(shown.width).rounded())
        facts.height = Int(abs(shown.height).rounded())
        facts.fps = Double(try await video.load(.nominalFrameRate))
        facts.videoKbps = Int(try await video.load(.estimatedDataRate) / 1000)

        if let description = try await video.load(.formatDescriptions).first,
           CMFormatDescriptionGetMediaSubType(description) == kCMVideoCodecType_H264 {
            let atoms = CMFormatDescriptionGetExtension(
                description, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms
            ) as? [String: Any]
            if let avcC = atoms?["avcC"] as? Data, avcC.count >= 4 {
                // AVCDecoderConfigurationRecord: profile_idc at byte 1, level_idc at byte 3.
                facts.isH264Baseline = avcC[1] == 66
                facts.levelIDC = Int(avcC[3])
            }
        }

        if let audio = try await asset.loadTracks(withMediaType: .audio).first {
            let descriptions = try await audio.load(.formatDescriptions)
            if let description = descriptions.first,
               CMFormatDescriptionGetMediaSubType(description) == kAudioFormatMPEG4AAC,
               let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee {
                // Mono is converted too: only stereo AAC has been seen to play on the Nano 3G.
                facts.audioIsPlayable = basic.mChannelsPerFrame == 2 && basic.mSampleRate <= 48_000
            } else {
                facts.audioIsPlayable = false
            }
        }
        return facts
    }

    // MARK: Preparing

    // `progress` reports 0...1 for a re-encode and is not called when the file is copied as it is.
    static func prepare(_ url: URL, limits: VideoLimits, progress: @escaping @Sendable (Double) -> Void) async throws -> Prepared {
        let facts = try await inspect(url)
        if isCompatible(facts, limits: limits) { return Prepared(url: url, isTemporary: false) }
        let output = try await transcode(url, limits: limits, progress: progress)
        // AVFoundation may ignore the requested profile level; a file above the model's level
        // copies without error and then fails to play, so it is caught here instead.
        let result = try await inspect(output)
        guard result.isH264Baseline, result.levelIDC > 0, result.levelIDC <= limits.maxLevelIDC,
              result.width % 16 == 0, result.height % 16 == 0 else {
            try? FileManager.default.removeItem(at: output)
            throw Failure(message: "The converted video does not meet this iPod's playback limits (H.264 Baseline level \(limits.maxLevelIDC), size \(limits.maxWidth)×\(limits.maxHeight)).")
        }
        return Prepared(url: output, isTemporary: true)
    }

    static func transcode(_ url: URL, limits: VideoLimits, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let asset = AVURLAsset(url: url)
        guard let video = try await asset.loadTracks(withMediaType: .video).first else {
            throw Failure(message: "This file has no video track.")
        }
        let natural = try await video.load(.naturalSize)
        let transform = try await video.load(.preferredTransform)
        let sourceFPS = Double(try await video.load(.nominalFrameRate))
        let sourceRate = Double(try await video.load(.estimatedDataRate))
        let duration = try await asset.load(.duration)

        let shown = CGRect(origin: .zero, size: natural).applying(transform)
        let target = limits.fit(width: Int(abs(shown.width)), height: Int(abs(shown.height)))
        let fps = max(1, min(sourceFPS > 0 ? sourceFPS : 30, limits.maxFPS).rounded())

        // The composition applies rotation, scaling and the frame-rate cap in one step, ahead of the encoder.
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
        let placed = transform.concatenating(CGAffineTransform(translationX: -shown.minX, y: -shown.minY))
        let fitted = placed.concatenating(CGAffineTransform(
            scaleX: CGFloat(target.width) / abs(shown.width),
            y: CGFloat(target.height) / abs(shown.height)
        ))
        // Letterbox onto the full canvas the model allows: the screen is 4:3 either way, and the
        // canvas size is always a whole number of macroblocks.
        let canvas = CGSize(width: limits.maxWidth, height: limits.maxHeight)
        let centred = fitted.concatenating(CGAffineTransform(
            translationX: (canvas.width - CGFloat(target.width)) / 2,
            y: (canvas.height - CGFloat(target.height)) / 2
        ))
        layer.setTransform(centred, at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        instruction.layerInstructions = [layer]
        let composition = AVMutableVideoComposition()
        composition.renderSize = canvas
        composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
        composition.instructions = [instruction]

        let reader = try AVAssetReader(asset: asset)
        let videoOutput = AVAssetReaderVideoCompositionOutput(videoTracks: [video], videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        videoOutput.videoComposition = composition
        guard reader.canAdd(videoOutput) else { throw Failure(message: "The video could not be read.") }
        reader.add(videoOutput)

        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClassicTunesVideo-\(UUID().uuidString).m4v")
        let writer = try AVAssetWriter(outputURL: destination, fileType: .m4v)

        // Level 1.3 has no AVFoundation constant; VideoToolbox's name for it is accepted in the same slot.
        let profileLevel = limits.maxLevelIDC <= 13
            ? kVTProfileLevel_H264_Baseline_1_3 as String
            : AVVideoProfileLevelH264Baseline30
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(canvas.width),
            AVVideoHeightKey: Int(canvas.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoProfileLevelKey: profileLevel,
                AVVideoAverageBitRateKey: targetVideoBitsPerSecond(limits: limits, sourceBitsPerSecond: sourceRate),
                AVVideoAllowFrameReorderingKey: false,
                AVVideoMaxKeyFrameIntervalKey: Int(fps) * 2,
                AVVideoExpectedSourceFrameRateKey: Int(fps),
            ] as [String: Any],
        ])
        videoInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(videoInput) else { throw Failure(message: "The video could not be encoded.") }
        writer.add(videoInput)

        var lanes = [TranscodeJob.Lane(input: videoInput, output: videoOutput, reportsProgress: true)]
        if let audio = try await asset.loadTracks(withMediaType: .audio).first {
            let audioOutput = AVAssetReaderAudioMixOutput(audioTracks: [audio], audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 2,
            ])
            let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: VideoLimits.audioKbps * 1000,
            ])
            audioInput.expectsMediaDataInRealTime = false
            if reader.canAdd(audioOutput), writer.canAdd(audioInput) {
                reader.add(audioOutput)
                writer.add(audioInput)
                lanes.append(TranscodeJob.Lane(input: audioInput, output: audioOutput, reportsProgress: false))
            }
        }

        let job = TranscodeJob(reader: reader, writer: writer, lanes: lanes, duration: duration.seconds, progress: progress)
        do {
            try await withTaskCancellationHandler { try await job.run() } onCancel: { job.cancel() }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        return destination
    }
}

// Drives the reader and writer on background queues; AVFoundation requires that, and the objects are
// only touched from those queues once `run` starts.
private nonisolated final class TranscodeJob: @unchecked Sendable {
    nonisolated final class Lane: @unchecked Sendable {
        let input: AVAssetWriterInput
        let output: AVAssetReaderOutput
        let reportsProgress: Bool
        var finished = false
        init(input: AVAssetWriterInput, output: AVAssetReaderOutput, reportsProgress: Bool) {
            self.input = input
            self.output = output
            self.reportsProgress = reportsProgress
        }
    }

    private let reader: AVAssetReader
    private let writer: AVAssetWriter
    private let lanes: [Lane]
    private let duration: Double
    private let progress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var cancelled = false

    init(reader: AVAssetReader, writer: AVAssetWriter, lanes: [Lane], duration: Double, progress: @escaping @Sendable (Double) -> Void) {
        self.reader = reader
        self.writer = writer
        self.lanes = lanes
        self.duration = duration
        self.progress = progress
    }

    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }

    private var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    func run() async throws {
        guard reader.startReading() else {
            throw reader.error ?? VideoPreparer.Failure(message: "The video could not be read.")
        }
        guard writer.startWriting() else {
            throw writer.error ?? VideoPreparer.Failure(message: "The video could not be written.")
        }
        writer.startSession(atSourceTime: .zero)

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let group = DispatchGroup()
            for (index, lane) in lanes.enumerated() {
                group.enter()
                let queue = DispatchQueue(label: "ClassicTunes.video.transcode.\(index)")
                lane.input.requestMediaDataWhenReady(on: queue) { [self] in
                    while lane.input.isReadyForMoreMediaData, !lane.finished {
                        guard !isCancelled, let sample = lane.output.copyNextSampleBuffer(), lane.input.append(sample) else {
                            lane.finished = true
                            lane.input.markAsFinished()
                            group.leave()
                            return
                        }
                        if lane.reportsProgress, duration > 0 {
                            progress(min(1, CMSampleBufferGetPresentationTimeStamp(sample).seconds / duration))
                        }
                    }
                }
            }
            group.notify(queue: .global()) { continuation.resume() }
        }

        if isCancelled {
            reader.cancelReading()
            writer.cancelWriting()
            throw CancellationError()
        }
        if reader.status == .failed {
            writer.cancelWriting()
            throw reader.error ?? VideoPreparer.Failure(message: "The video could not be read.")
        }
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw writer.error ?? VideoPreparer.Failure(message: "The video could not be written.")
        }
    }
}
