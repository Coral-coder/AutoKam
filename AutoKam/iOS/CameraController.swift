#if os(iOS)
import AVFoundation
import ImageIO
import CallKit
import QuartzCore

/// Owns the capture session. Video frames come out upright (rotation is applied on the
/// connection) so recording, gesture detection and the Mac preview all see the same image.
final class CameraController: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate, CXCallObserverDelegate, AVCaptureMetadataOutputObjectsDelegate {
    let session = AVCaptureSession()
    /// Called on the capture queue for every video frame.
    /// Frames come straight off the sensor (not rotated, which is too costly at 4K60);
    /// the orientation says how to turn them upright.
    var frameHandler: ((CMSampleBuffer, CGImagePropertyOrientation) -> Void)?
    /// Called on the capture queue for every buffer of sound from the microphone.
    var audioHandler: ((CMSampleBuffer) -> Void)?

    /// The mode the camera is actually running (it may not reach what was asked for).
    struct ActiveMode: Equatable {
        var width: Int
        var height: Int
        var fps: Int
        /// Recording 10-bit HDR (HLG).
        var hdr = false
        var label: String {
            let name = width >= 3840 ? "4K" : height >= 1080 || width >= 1920 ? "1080p" : "\(min(width, height))p"
            return "\(name) \(fps)" + (hdr ? " HDR" : "")
        }
    }

    private let sessionQueue = DispatchQueue(label: "autokam.session")
    private let captureQueue = DispatchQueue(label: "autokam.capture", qos: .userInitiated)
    private let metadataQueue = DispatchQueue(label: "autokam.metadata", qos: .utility)
    /// When faces were last passed on (metadata queue only).
    private var lastFacesAt = 0.0
    /// Off during a take: the face box on the phone's screen isn't drawn then, so faces aren't
    /// passed on at all. The camera's own face finding stays on (the output and its face type
    /// are left alone), so face-following focus works as it does between takes.
    private let facesWanted = Guarded(true)
    func setFaceReports(_ on: Bool) { facesWanted.value = on }
    /// Guards `rotation` and `frameSize`, which the capture queue and the main thread share.
    private let stateLock = NSLock()
    private let videoOutput = AVCaptureVideoDataOutput()

    /// The stabilization the camera chose for the recorded frames (activeVideoStabilizationMode).
    var activeStabilization: String {
        guard let connection = videoOutput.connection(with: .video) else { return "none" }
        switch connection.activeVideoStabilizationMode {
        case .off: return "off"
        case .standard: return "standard"
        case .cinematic: return "cinematic"
        case .cinematicExtended: return "cinematic extended"
        case .auto: return "auto"
        default: return "mode \(connection.activeVideoStabilizationMode.rawValue)"
        }
    }
    private let audioOutput = AVCaptureAudioDataOutput()
    private var videoInput: AVCaptureDeviceInput?
    private var configured = false
    private var micInput: AVCaptureDeviceInput?
    private let metadataOutput = AVCaptureMetadataOutput()
    private var focusObservation: NSKeyValueObservation?
    /// Faces the camera sees (for the focus target), at most 4 times a second. Main queue.
    var onFaces: (([AVMetadataObject]) -> Void)?
    /// Whether autofocus is moving right now. Main queue.
    var onFocusAdjusting: ((Bool) -> Void)?
    private var micRemovedForCall = false // session queue
    private let callObserver = CXCallObserver()
    private var observers: [NSObjectProtocol] = []

    /// A short message about why the camera (or its sound) is paused; nil when all is well.
    /// Called on the main queue.
    var onNotice: ((String?) -> Void)?
    /// How hard the camera system is working (heat, power): 0 nominal, 1 fair, 2 serious,
    /// 3 critical, 4 about to shut down. Main queue.
    var onPressure: ((Int) -> Void)?
    private var pressureObservation: NSKeyValueObservation?
    /// The frame rate the chosen mode runs at, and a lower cap while the phone is hot.
    private var modeFPS = 0      // session queue
    private var fpsCap: Int?     // session queue

    override init() {
        super.init()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .AVCaptureSessionWasInterrupted, object: session, queue: .main) { [weak self] note in
            self?.handleInterruption(note)
        })
        observers.append(center.addObserver(forName: .AVCaptureSessionInterruptionEnded, object: session, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.sessionQueue.async {
                let callNotice = self.micRemovedForCall
                DispatchQueue.main.async { self.onNotice?(callNotice ? Self.callNotice : nil) }
            }
        })
        observers.append(center.addObserver(forName: .AVCaptureSessionRuntimeError, object: session, queue: .main) { [weak self] _ in
            self?.restartSoon()
        })
        callObserver.setDelegate(self, queue: .main)
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    private static let callNotice = "On a call — recording video without sound"
    private var writer: TakeWriter? // capture queue only
    /// The take that was just stopped, still taking the frames from before the stop that were
    /// queued behind it. Capture queue only.
    private var finishing: [TakeWriter] = []
    /// When the last take was stopped, on the camera's clock. Capture queue only.
    private var lastStop = CMTime.invalid

    private(set) var currentDevice: AVCaptureDevice?

    func configure(front: Bool, uhd: Bool, fps: Int, hdr: Bool = false, completion: @escaping (AVCaptureDevice?, ActiveMode?) -> Void) {
        sessionQueue.async { [self] in
            session.beginConfiguration()
            if !configured {
                configured = true
                // Our own audio session so beeps come out of the speaker (not the earpiece),
                // play with the ringer on silent, and don't interrupt recording.
                session.automaticallyConfiguresApplicationAudioSession = false
                // The app chooses the colour space itself (standard, or HLG for HDR).
                session.automaticallyConfiguresCaptureDeviceForWideColor = false
                let audio = AVAudioSession.sharedInstance()
                try? audio.setCategory(.playAndRecord, mode: .videoRecording,
                                       options: [.defaultToSpeaker, .allowBluetoothA2DP])
                try? audio.setAllowHapticsAndSystemSoundsDuringRecording(true)
                try? audio.setActive(true)
                if let mic = AVCaptureDevice.default(for: .audio),
                   let micInput = try? AVCaptureDeviceInput(device: mic), session.canAddInput(micInput) {
                    session.addInput(micInput)
                    self.micInput = micInput
                }
                videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
                videoOutput.alwaysDiscardsLateVideoFrames = false
                videoOutput.setSampleBufferDelegate(self, queue: captureQueue)
                if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
                audioOutput.setSampleBufferDelegate(self, queue: captureQueue)
                if session.canAddOutput(audioOutput) { session.addOutput(audioOutput) }
                if session.canAddOutput(metadataOutput) {
                    session.addOutput(metadataOutput)
                    // Faces arrive with every frame; they're thinned out on this queue before
                    // anything reaches the main thread.
                    metadataOutput.setMetadataObjectsDelegate(self, queue: metadataQueue)
                }
            }

            if let old = videoInput {
                session.removeInput(old)
                videoInput = nil
            }
            let position: AVCaptureDevice.Position = front ? .front : .back
            let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
                ?? AVCaptureDevice.default(for: .video)
            if let device, let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
                session.addInput(input)
                videoInput = input
            }
            currentDevice = videoInput?.device
            if metadataOutput.availableMetadataObjectTypes.contains(.face) {
                metadataOutput.metadataObjectTypes = [.face]
            }
            if let device = currentDevice {
                // Apple's advice: watch the device's system pressure and lower the frame rate
                // before the capture system shuts itself down.
                pressureObservation = device.observe(\.systemPressureState, options: [.initial, .new]) { [weak self] device, _ in
                    let level = Self.pressureLevel(device.systemPressureState.level)
                    DispatchQueue.main.async { self?.onPressure?(level) }
                }
                configureAutoFocus(device, at: nil)
                focusObservation = device.observe(\.isAdjustingFocus, options: [.initial, .new]) { [weak self] device, _ in
                    let adjusting = device.isAdjustingFocus
                    DispatchQueue.main.async { self?.onFocusAdjusting?(adjusting) }
                }
            }

            var mode: ActiveMode?
            if let device = currentDevice {
                if hdr { mode = selectFormat(device, uhd: uhd, fps: fps, hdr: true) }
                if mode == nil { mode = selectFormat(device, uhd: uhd, fps: fps, hdr: false) }
            }
            if mode == nil {
                session.sessionPreset = session.canSetSessionPreset(.hd1920x1080) ? .hd1920x1080 : .high
            }

            if let connection = videoOutput.connection(with: .video) {
                if connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = false
                }
                if connection.isVideoStabilizationSupported {
                    connection.preferredVideoStabilizationMode = .auto
                }
                // Frames stay as the sensor delivers them; recordings carry the rotation.
                if connection.isVideoRotationAngleSupported(0) {
                    connection.videoRotationAngle = 0
                }
            }
            session.commitConfiguration()
            if !session.isRunning { session.startRunning() }
            // Formats can reset the frame rate when the session commits; set it again.
            modeFPS = mode?.fps ?? 0
            if let device = currentDevice, let mode { applyFrameRate(device, fps: min(mode.fps, fpsCap ?? mode.fps)) }
            if let device = currentDevice { applyExposure(device) }
            let active = currentDevice
            DispatchQueue.main.async { completion(active, mode) }
        }
    }

    /// Picks the camera format for 4K or 1080p at the wanted frame rate (falling back to the
    /// best the camera can do) and returns what it's running.
    private func selectFormat(_ device: AVCaptureDevice, uhd: Bool, fps: Int, hdr: Bool) -> ActiveMode? {
        func dims(_ f: AVCaptureDevice.Format) -> CMVideoDimensions { CMVideoFormatDescriptionGetDimensions(f.formatDescription) }
        func maxRate(_ f: AVCaptureDevice.Format) -> Double { f.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0 }
        func usable(_ f: AVCaptureDevice.Format) -> Bool {
            let sub = CMFormatDescriptionGetMediaSubType(f.formatDescription)
            if hdr {
                // 10-bit, and able to record HLG.
                return sub == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange && f.supportedColorSpaces.contains(.HLG_BT2020)
            }
            return sub == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || sub == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        }
        func best(width: Int32) -> AVCaptureDevice.Format? {
            let candidates = device.formats.filter { usable($0) && dims($0).width == width && dims($0).height == width * 9 / 16 }
            let fast = candidates.filter { maxRate($0) >= Double(fps) - 0.5 }
            let pool = fast.isEmpty ? candidates : fast
            // Prefer video-range 8-bit, unbinned, highest frame rate.
            return pool.max { a, b in
                func score(_ f: AVCaptureDevice.Format) -> Double {
                    var s = min(maxRate(f), Double(fps)) * 10
                    if CMFormatDescriptionGetMediaSubType(f.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange { s += 2 }
                    if !f.isVideoBinned { s += 1 }
                    if f.isVideoHDRSupported { s += 0.5 } // extended range for bright highlights
                    return s
                }
                return score(a) < score(b)
            }
        }
        guard let format = (uhd ? best(width: 3840) : nil) ?? best(width: 1920) else { return nil }
        guard (try? device.lockForConfiguration()) != nil else { return nil }
        device.activeFormat = format // also switches the session to input-priority
        if hdr {
            device.activeColorSpace = .HLG_BT2020
        } else if format.supportedColorSpaces.contains(.sRGB) {
            device.activeColorSpace = .sRGB
        }
        device.unlockForConfiguration()
        hdrActive = hdr
        let subtype = CMFormatDescriptionGetMediaSubType(format.formatDescription)
        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: subtype]
        let rate = Int(min(maxRate(format), Double(fps)).rounded())
        applyFrameRate(device, fps: rate)
        let d = dims(format)
        return ActiveMode(width: Int(d.width), height: Int(d.height), fps: rate, hdr: hdr)
    }

    static func pressureLevel(_ level: AVCaptureDevice.SystemPressureState.Level) -> Int {
        switch level {
        case .nominal: return 0
        case .fair: return 1
        case .serious: return 2
        case .critical: return 3
        case .shutdown: return 4
        default: return 0
        }
    }

    /// Caps the frame rate (nil = back to the mode's own rate). Used while the phone is hot:
    /// half the frames is much less work for the sensor, encoder and hand tracking.
    func setFrameRateCap(_ cap: Int?) {
        sessionQueue.async { [self] in
            guard fpsCap != cap else { return }
            fpsCap = cap
            guard let device = currentDevice, modeFPS > 0 else { return }
            applyFrameRate(device, fps: min(modeFPS, cap ?? modeFPS))
        }
    }

    private func applyFrameRate(_ device: AVCaptureDevice, fps: Int) {
        guard fps > 0, (try? device.lockForConfiguration()) != nil else { return }
        let duration = CMTime(value: 1, timescale: CMTimeScale(fps))
        if device.activeFormat.videoSupportedFrameRateRanges.contains(where: { $0.maxFrameRate >= Double(fps) - 0.5 && $0.minFrameRate <= Double(fps) + 0.5 }) {
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
        }
        device.unlockForConfiguration()
    }

    /// Clockwise degrees that turn sensor frames upright (0, 90, 180 or 270). Recordings and
    /// gesture detection use it; it's only changed between takes.
    private var _rotation: CGFloat = 90
    var rotation: CGFloat {
        stateLock.lock(); defer { stateLock.unlock() }
        return _rotation
    }

    func setRotation(_ angle: CGFloat) {
        stateLock.lock(); _rotation = angle; stateLock.unlock()
    }

    static func orientation(for angle: CGFloat) -> CGImagePropertyOrientation {
        switch Int(angle) {
        case 90: return .right
        case 180: return .down
        case 270: return .left
        default: return .up
        }
    }

    // MARK: - Focus

    /// How much darker (−) or brighter (+) than the camera's own choice, in stops, and whether to
    /// use the camera's extended range so bright, shiny highlights keep their detail.
    private var exposureBias: Float = 0
    private var protectHighlights = true
    private var hdrActive = false

    func setExposure(bias: Float, protectHighlights: Bool) {
        sessionQueue.async { [self] in
            exposureBias = bias
            self.protectHighlights = protectHighlights
            if let device = videoInput?.device { applyExposure(device) }
        }
    }

    private func applyExposure(_ device: AVCaptureDevice) {
        guard (try? device.lockForConfiguration()) != nil else { return }
        let bias = min(max(exposureBias, device.minExposureTargetBias), device.maxExposureTargetBias)
        device.setExposureTargetBias(bias, completionHandler: nil)
        // HDR formats manage their own range.
        if !hdrActive, device.activeFormat.isVideoHDRSupported {
            device.automaticallyAdjustsVideoHDREnabled = false
            device.isVideoHDREnabled = protectHighlights
        }
        device.unlockForConfiguration()
    }

    /// Nudges the white balance by scaling red and blue against green, and holds it there;
    /// nil hands white balance back to the camera.
    func adjustWhiteBalance(redScale: Float, blueScale: Float) {
        sessionQueue.async { [self] in
            guard let device = videoInput?.device, device.isWhiteBalanceModeSupported(.locked),
                  (try? device.lockForConfiguration()) != nil else { return }
            let now = device.deviceWhiteBalanceGains
            var red = now.redGain * redScale, green = now.greenGain, blue = now.blueGain * blueScale
            // Gains can't go below 1: lift all three together, then keep within the camera's limit.
            let lowest = min(red, green, blue)
            if lowest > 0 { red /= lowest; green /= lowest; blue /= lowest }
            let top = device.maxWhiteBalanceGain
            let gains = AVCaptureDevice.WhiteBalanceGains(redGain: min(max(red, 1), top), greenGain: min(max(green, 1), top),
                                                          blueGain: min(max(blue, 1), top))
            device.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
            device.unlockForConfiguration()
        }
    }

    func automaticWhiteBalance() {
        sessionQueue.async { [self] in
            guard let device = videoInput?.device, device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance),
                  (try? device.lockForConfiguration()) != nil else { return }
            device.whiteBalanceMode = .continuousAutoWhiteBalance
            device.unlockForConfiguration()
        }
    }

    /// Focus (and expose) on a point in device coordinates (0–1); nil goes back to automatic,
    /// which follows faces.
    func focus(at point: CGPoint?) {
        sessionQueue.async { [self] in
            guard let device = videoInput?.device else { return }
            configureAutoFocus(device, at: point)
        }
    }

    private func configureAutoFocus(_ device: AVCaptureDevice, at point: CGPoint?) {
        guard (try? device.lockForConfiguration()) != nil else { return }
        let target = point ?? CGPoint(x: 0.5, y: 0.5)
        if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = target }
        if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        } else if device.isFocusModeSupported(.autoFocus) {
            device.focusMode = .autoFocus
        }
        if device.isSmoothAutoFocusSupported { device.isSmoothAutoFocusEnabled = true }
        if device.isExposurePointOfInterestSupported { device.exposurePointOfInterest = target }
        if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
        // Automatic focus follows faces; a tapped point overrides that.
        device.automaticallyAdjustsFaceDrivenAutoFocusEnabled = point == nil
        device.automaticallyAdjustsFaceDrivenAutoExposureEnabled = point == nil
        if point != nil {
            device.isFaceDrivenAutoFocusEnabled = false
            device.isFaceDrivenAutoExposureEnabled = false
        }
        device.unlockForConfiguration()
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        // The focus box only needs a few of these (up to 60 a second come in), and none
        // during a take.
        guard facesWanted.value else { return }
        let now = CACurrentMediaTime()
        guard now - lastFacesAt >= 0.25 else { return }
        lastFacesAt = now
        DispatchQueue.main.async { [weak self] in self?.onFaces?(metadataObjects) }
    }

    /// Size of the (upright) frames, for converting positions found in them.
    private var _frameSize = CGSize(width: 1080, height: 1920)
    private var frameSize: CGSize {
        stateLock.lock(); defer { stateLock.unlock() }
        return _frameSize
    }

    /// A point in the upright frame (0–1, origin top-left) as a focus point of interest.
    func devicePoint(forFramePoint upright: CGPoint) -> CGPoint {
        // Undo the rotation to get back to the sensor frame.
        let u = upright.x, v = upright.y
        let point: CGPoint
        switch Int(rotation) {
        case 90: point = CGPoint(x: v, y: 1 - u)
        case 180: point = CGPoint(x: 1 - u, y: 1 - v)
        case 270: point = CGPoint(x: 1 - v, y: u)
        default: point = CGPoint(x: u, y: v)
        }
        let size = frameSize
        let rect = CGRect(x: point.x * size.width - 2, y: point.y * size.height - 2, width: 4, height: 4)
        let converted = videoOutput.metadataOutputRectConverted(fromOutputRect: rect)
        return CGPoint(x: converted.midX, y: converted.midY)
    }

    // MARK: - Sound

    struct ChannelLevel {
        var average: Float // dBFS
        var peak: Float    // dBFS
    }

    /// Current microphone levels, one per channel. Main thread.
    func audioLevels() -> [ChannelLevel] {
        guard let connection = audioOutput.connection(with: .audio) else { return [] }
        return connection.audioChannels.map { ChannelLevel(average: $0.averagePowerLevel, peak: $0.peakHoldLevel) }
    }

    /// Starts the camera again after a pause (e.g. the user tapped the notice).
    func resume() {
        sessionQueue.async { [self] in
            if configured && !session.isRunning { session.startRunning() }
            let callNotice = micRemovedForCall
            DispatchQueue.main.async { self.onNotice?(callNotice ? Self.callNotice : nil) }
        }
    }

    // MARK: - Interruptions

    private func handleInterruption(_ note: Notification) {
        let raw = (note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber)?.intValue ?? -1
        let reason = AVCaptureSession.InterruptionReason(rawValue: raw)
        switch reason {
        case .audioDeviceInUseByAnotherClient?:
            // A phone/FaceTime call has the microphone. Keep the camera going without it;
            // the mic comes back when the call ends.
            sessionQueue.async { [self] in
                if let mic = micInput, session.inputs.contains(mic) {
                    session.beginConfiguration()
                    session.removeInput(mic)
                    session.commitConfiguration()
                }
                micRemovedForCall = true
                if !session.isRunning { session.startRunning() }
            }
            onNotice?(Self.callNotice)
        case .videoDeviceInUseByAnotherClient?:
            onNotice?("Another app is using the camera — tap to retry")
        case .videoDeviceNotAvailableDueToSystemPressure?:
            onNotice?("Camera paused: iPhone is too hot — tap to retry")
        case .videoDeviceNotAvailableInBackground?:
            break // resumes by itself when the app comes back
        default:
            onNotice?("Camera paused — tap to retry")
        }
    }

    private func restartSoon() {
        sessionQueue.asyncAfter(deadline: .now() + 1) { [self] in
            if configured && !session.isRunning { session.startRunning() }
        }
    }

    private func restoreMicIfPossible() {
        let onCall = callObserver.calls.contains { !$0.hasEnded }
        guard !onCall else { return }
        sessionQueue.async { [self] in
            guard micRemovedForCall, let mic = micInput else { return }
            session.beginConfiguration()
            if session.canAddInput(mic) { session.addInput(mic) }
            session.commitConfiguration()
            micRemovedForCall = false
            if !session.isRunning { session.startRunning() }
            DispatchQueue.main.async { self.onNotice?(nil) }
        }
    }

    func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        if call.hasEnded {
            // Give the phone call a moment to release the audio hardware.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.restoreMicIfPossible() }
        }
    }

    func stopRunning() {
        sessionQueue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    func startRunning() {
        sessionQueue.async { [self] in
            if configured && !session.isRunning { session.startRunning() }
        }
    }

    /// Starts writing a take to `fileURL` on the phone. The file and its encoders are built and
    /// started first. `zeroIn`: the take starts that many seconds from now (the count's end);
    /// picture and sound from now until then are recorded too, kept in the file before its zero
    /// point, and the file plays from the zero point. nil: the take's first frame is the first
    /// one the camera takes once the file is ready. `ready` runs (on the capture queue) once the
    /// file takes frames.
    func startTake(fileURL: URL, config: TakeWriter.Config, zeroIn: Double? = nil, ready: (() -> Void)? = nil) {
        let asked = CMClockGetTime(session.synchronizationClock ?? CMClockGetHostTimeClock())
        captureQueue.async { [self] in
            let fresh = TakeWriter(fileURL: fileURL, config: config)
            stateLock.lock(); let size = _frameSize; stateLock.unlock()
            let zero = zeroIn.map { CMTimeAdd(asked, CMTime(seconds: max(0, $0), preferredTimescale: 600)) }
            fresh.prepare(dimensions: CMVideoDimensions(width: Int32(size.width), height: Int32(size.height)),
                          audioFormat: lastAudioFormat, zero: zero)
            // From now on (never before the end of the take before, which may still be finishing).
            let now = CMClockGetTime(session.synchronizationClock ?? CMClockGetHostTimeClock())
            let from = zero == nil ? now : asked
            fresh.notBefore = !lastStop.isValid || CMTimeCompare(from, lastStop) > 0 ? from : lastStop
            takeDrops = 0
            fresh.onDrop = { [weak self] in self?.frameLost() }
            writer = fresh
            ready?()
        }
    }

    /// The microphone's format, from the latest audio (capture queue only).
    private var lastAudioFormat: CMFormatDescription?

    /// Ends the take at this moment on the camera's clock: frames from before it that are still
    /// on their way are written, nothing after it. Calls back on a background thread once the
    /// file is complete.
    func stopTake(_ completion: @escaping (TakeWriter.Result) -> Void) {
        let stop = CMClockGetTime(session.synchronizationClock ?? CMClockGetHostTimeClock())
        // With the camera stopped (the app went to the background), no more frames will come:
        // don't wait long for them.
        let wait = session.isRunning ? 3.0 : 0.3
        captureQueue.async { [self] in
            guard let current = writer else {
                completion(TakeWriter.Result(bytes: 0, duration: 0, ok: false, audioBuffers: 0))
                return
            }
            writer = nil
            lastStop = stop
            finishing.append(current)
            current.finish(at: stop, wait: wait, queue: captureQueue) { [weak self] result in
                completion(result)
                self?.captureQueue.async { self?.finishing.removeAll { $0.isClosed } }
            }
            finishing.removeAll { $0.isClosed }
        }
    }

    /// Drops the take being written (a count-in that was cancelled in its last second):
    /// nothing more goes into it and its file is deleted.
    func cancelTake(fileURL: URL) {
        let stop = CMClockGetTime(session.synchronizationClock ?? CMClockGetHostTimeClock())
        captureQueue.async { [self] in
            guard let current = writer else {
                try? FileManager.default.removeItem(at: fileURL)
                return
            }
            writer = nil
            lastStop = stop
            finishing.append(current)
            current.finish(at: stop, wait: 0.3, queue: captureQueue) { [weak self] _ in
                try? FileManager.default.removeItem(at: fileURL)
                self?.captureQueue.async { self?.finishing.removeAll { $0.isClosed } }
            }
            finishing.removeAll { $0.isClosed }
        }
    }

    // MARK: - Frames lost during a take

    /// Frames this take lost: the camera dropped them before they reached the app, or the file
    /// writer wasn't ready for them. Capture queue only.
    private var takeDrops = 0
    /// Called on the capture queue with the take's running count each time a frame is lost.
    var dropHandler: ((Int) -> Void)?

    private func frameLost() {
        takeDrops += 1
        dropHandler?(takeDrops)
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        // Only picture frames lost while a take is being written count.
        guard output === videoOutput, writer?.hasStarted == true else { return }
        frameLost()
    }

    // MARK: - Sample buffer delegate (video and audio share this method)

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === videoOutput {
            stateLock.lock()
            if let format = CMSampleBufferGetFormatDescription(sampleBuffer) {
                let dims = CMVideoFormatDescriptionGetDimensions(format)
                _frameSize = CGSize(width: CGFloat(dims.width), height: CGFloat(dims.height))
            }
            let angle = _rotation
            stateLock.unlock()
            for old in finishing { old.appendVideo(sampleBuffer) }
            if !finishing.isEmpty { finishing.removeAll { $0.isClosed } }
            writer?.appendVideo(sampleBuffer)
            frameHandler?(sampleBuffer, Self.orientation(for: angle))
        } else {
            lastAudioFormat = CMSampleBufferGetFormatDescription(sampleBuffer) ?? lastAudioFormat
            for old in finishing { old.appendAudio(sampleBuffer) }
            writer?.appendAudio(sampleBuffer)
            audioHandler?(sampleBuffer)
        }
    }
}
#endif
