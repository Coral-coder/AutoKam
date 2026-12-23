#if os(iOS)
import AVFoundation
import VideoToolbox

/// Writes one take as a QuickTime movie (HEVC/H.264 video + AAC audio) on the phone.
/// The movie is written in fragments every couple of seconds, so if the app is closed or the
/// phone shuts down mid-take, everything up to the last fragment can still be opened and played.
/// The finished file is sent to the Mac the moment the take stops. All calls come from the
/// capture queue.
final class TakeWriter {
    struct Config {
        var hevc: Bool
        /// Clockwise degrees to show the sensor frames upright; stored in the file.
        var rotation: CGFloat
        var fps: Int
        /// Average video bitrate in bits per second.
        var bitrate: Int
        /// 10-bit HDR (HLG, Rec. 2020).
        var hdr = false
    }

    struct Result {
        var bytes: Int64
        var duration: Double
        var ok: Bool
        /// How many audio buffers made it into the file; 0 means a silent take.
        var audioBuffers: Int
        /// Picture frames left out because the encoder wasn't ready for them.
        var droppedFrames = 0
    }

    private let fileURL: URL
    private let config: Config
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    /// The microphone's format, picked up from audio that arrives before the first frame.
    private var audioFormat: CMFormatDescription?
    private var dimensions: CMVideoDimensions?
    private var startPTS = CMTime.invalid
    private var lastPTS = CMTime.invalid
    private var audioBuffers = 0
    private var droppedFrames = 0
    /// A frame couldn't be written (capture queue).
    var onDrop: (() -> Void)?
    private var failed = false
    /// Set by `finish(at:)`: the moment on the camera's clock the take ends. Frames still on
    /// their way in (the capture queue can run behind) keep being written up to it, and
    /// nothing after it is, so the picture and the sound end together.
    private var stopPTS = CMTime.invalid
    private var completion: ((Result) -> Void)?
    /// Frames from before this moment belong to the take before (still being finished).
    var notBefore = CMTime.invalid
    private var closed = false

    init(fileURL: URL, config: Config) {
        self.fileURL = fileURL
        self.config = config
        // AVAssetWriter refuses to write over an existing file.
        try? FileManager.default.removeItem(at: fileURL)
    }

    func appendVideo(_ sampleBuffer: CMSampleBuffer) {
        guard !failed, let format = CMSampleBufferGetFormatDescription(sampleBuffer) else { return }
        let dims = CMVideoFormatDescriptionGetDimensions(format)
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard !closed else { return }
        if stopPTS.isValid && CMTimeCompare(pts, stopPTS) >= 0 {
            // The picture has caught up with the moment the take was stopped.
            close()
            return
        }
        if writer == nil || !startPTS.isValid {
            if notBefore.isValid && CMTimeCompare(pts, notBefore) < 0 { return }
            if let ready = writer, let expected = dimensions, expected.width == dims.width, expected.height == dims.height {
                // Set up ahead of time (prepare): the take starts on this frame, with nothing
                // left to build.
                ready.startSession(atSourceTime: pts)
                startPTS = pts
            } else {
                // Not prepared, or the camera's frame size changed since: build it now.
                if writer != nil {
                    writer?.cancelWriting()
                    writer = nil
                    videoInput = nil
                    audioInput = nil
                    try? FileManager.default.removeItem(at: fileURL)
                }
                guard setUp(dimensions: dims, start: pts) else {
                    failed = true
                    return
                }
            }
        }
        guard let writer, writer.status == .writing, let videoInput, let expected = dimensions,
              expected.width == dims.width, expected.height == dims.height else { return }
        guard videoInput.isReadyForMoreMediaData else {
            droppedFrames += 1
            onDrop?()
            return
        }
        if videoInput.append(sampleBuffer) {
            lastPTS = pts
        } else if writer.status == .failed {
            failed = true
        }
    }

    func appendAudio(_ sampleBuffer: CMSampleBuffer) {
        guard !failed else { return }
        guard let writer, startPTS.isValid else {
            // Not started yet: remember the mic's format so the audio track matches it.
            if self.writer == nil { audioFormat = CMSampleBufferGetFormatDescription(sampleBuffer) }
            return
        }
        guard writer.status == .writing, let audioInput, audioInput.isReadyForMoreMediaData else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let end = CMTimeAdd(pts, CMSampleBufferGetDuration(sampleBuffer))
        guard CMTimeCompare(end, startPTS) > 0 else { return } // entirely before the take
        guard !closed, !stopPTS.isValid || CMTimeCompare(pts, stopPTS) < 0 else { return } // after the stop
        if audioInput.append(sampleBuffer) {
            audioBuffers += 1
        }
    }

    /// Ends the take at `stop` (the camera clock's time when it was stopped). Picture frames up
    /// to that moment that are still queued are written first; if they don't arrive within
    /// `wait` seconds (the camera stopped), it ends with what it has. `completion` runs once.
    /// Must be called on the capture queue; `queue` is that queue, for the time limit.
    /// Called again, the new completion gets a failed result straight away.
    func finish(at stop: CMTime, wait: Double = 3, queue: DispatchQueue, _ completion: @escaping (Result) -> Void) {
        guard !closed, self.completion == nil else {
            completion(Result(bytes: 0, duration: 0, ok: false, audioBuffers: 0, droppedFrames: droppedFrames))
            return
        }
        self.completion = completion
        guard writer != nil, stop.isValid, !failed else { close(); return }
        stopPTS = stop
        if lastPTS.isValid && CMTimeCompare(lastPTS, stop) >= 0 { close(); return }
        queue.asyncAfter(deadline: .now() + wait) { [self] in close() }
    }

    /// Builds the file, its encoders and starts them before the first frame arrives, so the take
    /// can start on that frame with nothing left to set up. `dimensions` is the camera's frame
    /// size; a first frame of another size is handled as before (set up then).
    func prepare(dimensions dims: CMVideoDimensions, audioFormat format: CMFormatDescription?) {
        guard writer == nil, !failed, !closed else { return }
        if let format { audioFormat = format }
        if !setUp(dimensions: dims, start: nil) {
            writer?.cancelWriting()
            writer = nil
            videoInput = nil
            audioInput = nil
            dimensions = nil
        }
    }

    /// Whether the take has its first frame (before that, a lost frame isn't the take's).
    var hasStarted: Bool { startPTS.isValid }

    /// Whether this writer has finished (or is finishing) and takes no more frames.
    var isClosed: Bool { closed }

    private func close() {
        guard !closed else { return }
        closed = true
        let completion = self.completion ?? { _ in }
        self.completion = nil
        if let writer, !startPTS.isValid {
            // Prepared but no frame ever came: nothing was filmed.
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: fileURL)
            completion(Result(bytes: 0, duration: 0, ok: false, audioBuffers: 0, droppedFrames: droppedFrames))
            return
        }
        guard let writer, writer.status == .writing else {
            // The writer stopped by itself partway (it failed): what it wrote is still in the
            // file. Give its real size, so the take is kept and sent like one cut off by the
            // app closing, instead of being reported as empty (which gets it deleted).
            let written = writer == nil ? 0 : TakeWriter.size(of: fileURL)
            if written == 0 { writer?.cancelWriting() }
            completion(Result(bytes: written, duration: 0, ok: false, audioBuffers: audioBuffers,
                              droppedFrames: droppedFrames))
            return
        }
        var duration = 0.0
        let frame = CMTime(value: 1, timescale: CMTimeScale(max(config.fps, 1)))
        if startPTS.isValid && lastPTS.isValid {
            // End the movie with the last picture frame, so sound that ran on a moment longer
            // doesn't leave a stretch with no picture at the end. Apple: without endSession,
            // the session ends at the last sample appended, whichever track it's in.
            let end = CMTimeAdd(lastPTS, frame)
            writer.endSession(atSourceTime: end)
            duration = CMTimeGetSeconds(CMTimeSubtract(end, startPTS))
        }
        videoInput?.markAsFinished()
        audioInput?.markAsFinished()
        let url = fileURL
        let buffers = audioBuffers
        let dropped = droppedFrames
        writer.finishWriting {
            let ok = writer.status == .completed
            // Not ok: the file still holds what was written before it failed, so its real size
            // goes back either way (0 would get the take deleted as empty).
            completion(Result(bytes: TakeWriter.size(of: url), duration: duration, ok: ok, audioBuffers: buffers,
                              droppedFrames: dropped))
        }
    }

    private static func size(of url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
    }

    // MARK: - Private

    /// `start` nil: everything is built and started, and the session starts at the first frame.
    private func setUp(dimensions dims: CMVideoDimensions, start: CMTime?) -> Bool {
        guard let writer = try? AVAssetWriter(outputURL: fileURL, fileType: .mov) else { return false }
        writer.shouldOptimizeForNetworkUse = false
        // Crash-safe: Apple's docs say a fragmented QuickTime movie can be opened and played even
        // if writing is interrupted. Must be set before writing starts.
        writer.movieFragmentInterval = CMTime(seconds: 2, preferredTimescale: 600)

        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: config.bitrate,
            AVVideoMaxKeyFrameIntervalDurationKey: 1.0,
            AVVideoExpectedSourceFrameRateKey: config.fps,
        ]
        if config.hdr {
            compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String
        } else if !config.hevc {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        var videoSettings: [String: Any] = [
            AVVideoCodecKey: config.hevc || config.hdr ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: Int(dims.width),
            AVVideoHeightKey: Int(dims.height),
            AVVideoCompressionPropertiesKey: compression,
        ]
        if config.hdr {
            videoSettings[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
            ]
        }
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        video.expectsMediaDataInRealTime = true
        video.transform = CGAffineTransform(rotationAngle: config.rotation * .pi / 180)
        guard writer.canAdd(video) else { return false }
        writer.add(video)

        // Match the microphone: its sample rate (AAC tops out at 48 kHz) and mono or stereo.
        var sampleRate = 48_000.0
        var channels = 1
        if let format = audioFormat, let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
            if asbd.mSampleRate >= 22_050 && asbd.mSampleRate <= 48_000 { sampleRate = asbd.mSampleRate }
            channels = asbd.mChannelsPerFrame >= 2 ? 2 : 1
        }
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: channels == 2 ? 192_000 : 128_000,
        ]
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings, sourceFormatHint: audioFormat)
        audio.expectsMediaDataInRealTime = true
        if writer.canAdd(audio) {
            writer.add(audio)
            audioInput = audio
        }

        guard writer.startWriting() else { return false }
        self.writer = writer
        self.videoInput = video
        self.dimensions = dims
        if let start {
            writer.startSession(atSourceTime: start) // the file's timeline starts at 0 here
            self.startPTS = start
        }
        return true
    }
}
#endif
