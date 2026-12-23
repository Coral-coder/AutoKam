#if os(iOS)
import SwiftUI
import CoreMotion
import Vision
import AVFoundation
import UIKit
import ImageIO
import AudioToolbox

enum GestureSpeed: String, Codable, CaseIterable, Identifiable {
    case quick, normal, careful
    var id: String { rawValue }
    var label: String {
        switch self {
        case .quick: return "High"
        case .normal: return "Medium"
        case .careful: return "Low"
        }
    }
    /// How loose the shapes may be and how long to hold them.
    var tuning: GestureTuning {
        switch self {
        case .quick: return .high
        case .normal: return .medium
        case .careful: return .low
        }
    }
}

enum GestureMode: String, Codable, CaseIterable, Identifiable {
    case corner, bothHands, anywhere
    var id: String { rawValue }
    var label: String {
        switch self {
        case .corner: return "One hand, in the corner"
        case .bothHands: return "Both hands, anywhere"
        case .anywhere: return "One hand, anywhere"
        }
    }
}

enum CornerSide: String, Codable, CaseIterable, Identifiable {
    case left, right
    var id: String { rawValue }
    var label: String { self == .left ? "Top left" : "Top right" }
}

enum VideoQuality: String, Codable, CaseIterable, Identifiable {
    case standard, high, max
    var id: String { rawValue }
    var label: String {
        switch self {
        case .standard: return "Standard (smaller files)"
        case .high: return "High"
        case .max: return "Maximum"
        }
    }
    /// Average video bitrate for a mode, in bits per second.
    func bitrate(width: Int, fps: Int, hevc: Bool) -> Int {
        let uhd = width >= 3840
        let base: Double // HEVC at 30 fps, Mbit/s
        switch self {
        case .standard: base = uhd ? 28 : 10
        case .high: base = uhd ? 40 : 16
        case .max: base = uhd ? 65 : 25
        }
        let rate = fps > 30 ? 1.5 : 1.0
        let codec = hevc ? 1.0 : 1.6
        return Int(base * rate * codec * 1_000_000)
    }
}

/// Starting points for the gesture shape thresholds.
enum GesturePreset: String, CaseIterable, Identifiable {
    case loose, medium, strict
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

/// Every setting the app has. Older saved settings are missing newer keys; those get the
/// default, everything else is kept.
struct CaptureSettings: Codable, Equatable {
    // Gestures
    var gesturesEnabled = true
    var gestureMode = GestureMode.corner
    var disabledGestures: [String] = []
    /// Which hand shape does what (action → gesture); anything missing is standard.
    var gestureMap: [String: String] = [:]
    /// ✌️ ends the part as a keeper; then either count in the next part (false) or stop and
    /// wait for ✋ to start it (true).
    var peaceWaits = false
    /// Her notes for each part, read on screen while filming (a blank line between parts).
    var notes = ""
    var showNotes = true
    /// How big the notes are on screen (points).
    var notesSize = 30.0
    /// Hand-sign cheat sheet: 0 small, 1 large, 2 extra large (readable from further away).
    var cheatSheetSize = 1
    /// Cheat sheet as a row of coloured sign icons, no words.
    var cheatSheetIconsOnly = false
    /// Where she dragged the notes and the cheat sheet to (points from where they start).
    var notesOffset: [Double] = [0, 0]
    var cheatSheetOffset: [Double] = [0, 0]
    /// The widest the notes get on screen (points), so her face stays clear.
    var notesWidth = 520.0
    /// 3 = the three-sign set (✋ ✌️ 👍). Older saved settings had a ✊ and are reset once.
    var gestureSet = 3
    /// The gesture box, as a share of the picture as it appears on screen (origin top-left).
    var zoneX = 0.55, zoneY = 0.0, zoneW = 0.45, zoneH = 0.4
    var holdSeconds = 1.0
    var jointConfidence = 0.12
    var straightAngle = 128.0
    var bentAngle = 140.0
    var maxTilt = 85.0
    var stillness = 1.3
    var minFrames = 3
    var cooldownSeconds = 1.5
    var lockoutSeconds = 0.8
    var gestureDebug = false
    // Count-in and beeps
    var countdown = 3
    var minCountIn = 2
    var countInBeeps = true
    var confirmBeep = true
    var beepVolume = 1.0
    // Takes
    var trimGesture = true
    var trimOffset = 0.4
    var deleteAfterTransfer = true
    /// Send the take to the Mac while filming, so the Mac has its own copy as it's made.
    var sendWhileFilming = true
    // Video
    var frontCamera = true
    var uhd = true
    var fps = 60
    var quality = VideoQuality.high
    var hevc = true
    /// Stops darker (−) or brighter (+) than the camera would choose. Slightly dark keeps shiny
    /// skin from glowing white.
    /// Record 10-bit HDR (HLG) where the camera can.
    var hdr = false
    var exposureBias = -0.3
    var protectHighlights = true
    /// Set the white balance from the whitest thing in view.
    var whiteFromWhitest = true
    /// A spot she marked as white or grey (camera coordinates, 0–1); empty = find the whitest.
    var whiteSpot: [Double] = []
    /// Find the ace flag (white balance) and the rainbow flag (colour check) by themselves.
    var useFlags = true
    /// The rainbow flag's colours on a day the picture looked right.
    var rainbowReference: [Double] = []
    /// Turn the brightness down by itself when highlights blow out.
    var autoHighlights = true
    var mirrorPreview = true
    // Focus
    var focusOnShownObjects = true
    var objectHoldSeconds = 0.5
    var objectReleaseSeconds = 0.7
    var showFocusTarget = true
    // Sound
    var warnNoExternalMic = true
    var silenceThreshold = -65.0
    var silenceSeconds = 4.0
    // On screen
    var showLevel = true
    var warnSidewaysFace = true
    var showProductBox = true
    /// Only products held up inside the product box count; the box shows on screen.
    var useProductZone = true
    /// The product box, as a share of the picture as it appears on screen (origin top-left).
    var productZoneX = 0.2, productZoneY = 0.25, productZoneW = 0.6, productZoneH = 0.6
    var showVUMeter = true
    var showGestureBar = true
    var showMicChip = true
    var showStorage = true
    /// Turn the camera picture on the phone's screen off during takes (filming carries on).
    var hidePreviewWhileFilming = false
    // Live view on the Mac
    var sendPreview = true
    var previewFPS = 15.0
    var previewSize = 720.0
    // Older key kept so old settings still load.
    var gestureSpeed = GestureSpeed.normal

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = CaptureSettings()
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }
        gesturesEnabled = v(.gesturesEnabled, d.gesturesEnabled)
        gestureMode = v(.gestureMode, d.gestureMode)
        disabledGestures = v(.disabledGestures, d.disabledGestures)
        gestureMap = v(.gestureMap, d.gestureMap)
        peaceWaits = v(.peaceWaits, d.peaceWaits)
        notes = v(.notes, d.notes)
        showNotes = v(.showNotes, d.showNotes)
        notesSize = v(.notesSize, d.notesSize)
        cheatSheetSize = v(.cheatSheetSize, d.cheatSheetSize)
        cheatSheetIconsOnly = v(.cheatSheetIconsOnly, d.cheatSheetIconsOnly)
        notesOffset = v(.notesOffset, d.notesOffset)
        cheatSheetOffset = v(.cheatSheetOffset, d.cheatSheetOffset)
        notesWidth = v(.notesWidth, d.notesWidth)
        // Settings saved before the three-sign set: start from the standard signs, all on.
        if v(.gestureSet, 0) < 3 {
            gestureMap = [:]
            disabledGestures = []
        }
        gestureSet = 3
        zoneX = v(.zoneX, d.zoneX); zoneY = v(.zoneY, d.zoneY); zoneW = v(.zoneW, d.zoneW); zoneH = v(.zoneH, d.zoneH)
        if c.contains(.zoneX) == false, let legacy = try? decoder.container(keyedBy: LegacyKeys.self),
           (try? legacy.decodeIfPresent(String.self, forKey: .cornerSide)) == "left" {
            zoneX = 0 // the earlier top-left corner choice
        }
        holdSeconds = v(.holdSeconds, d.holdSeconds)
        jointConfidence = v(.jointConfidence, d.jointConfidence)
        straightAngle = v(.straightAngle, d.straightAngle)
        bentAngle = v(.bentAngle, d.bentAngle)
        maxTilt = v(.maxTilt, d.maxTilt)
        stillness = v(.stillness, d.stillness)
        minFrames = v(.minFrames, d.minFrames)
        cooldownSeconds = v(.cooldownSeconds, d.cooldownSeconds)
        lockoutSeconds = v(.lockoutSeconds, d.lockoutSeconds)
        gestureDebug = v(.gestureDebug, d.gestureDebug)
        countdown = v(.countdown, d.countdown)
        minCountIn = v(.minCountIn, d.minCountIn)
        countInBeeps = v(.countInBeeps, d.countInBeeps)
        confirmBeep = v(.confirmBeep, d.confirmBeep)
        beepVolume = v(.beepVolume, d.beepVolume)
        trimGesture = v(.trimGesture, d.trimGesture)
        trimOffset = v(.trimOffset, d.trimOffset)
        deleteAfterTransfer = v(.deleteAfterTransfer, d.deleteAfterTransfer)
        sendWhileFilming = v(.sendWhileFilming, d.sendWhileFilming)
        frontCamera = v(.frontCamera, d.frontCamera)
        uhd = v(.uhd, d.uhd)
        fps = v(.fps, d.fps)
        if c.contains(.fps) == false { uhd = true } // older builds ran at 1080p 30; start at 4K 60
        quality = v(.quality, d.quality)
        hevc = v(.hevc, d.hevc)
        hdr = v(.hdr, d.hdr)
        exposureBias = v(.exposureBias, d.exposureBias)
        protectHighlights = v(.protectHighlights, d.protectHighlights)
        whiteFromWhitest = v(.whiteFromWhitest, d.whiteFromWhitest)
        whiteSpot = v(.whiteSpot, d.whiteSpot)
        useFlags = v(.useFlags, d.useFlags)
        rainbowReference = v(.rainbowReference, d.rainbowReference)
        autoHighlights = v(.autoHighlights, d.autoHighlights)
        mirrorPreview = v(.mirrorPreview, d.mirrorPreview)
        focusOnShownObjects = v(.focusOnShownObjects, d.focusOnShownObjects)
        objectHoldSeconds = v(.objectHoldSeconds, d.objectHoldSeconds)
        objectReleaseSeconds = v(.objectReleaseSeconds, d.objectReleaseSeconds)
        showFocusTarget = v(.showFocusTarget, d.showFocusTarget)
        warnNoExternalMic = v(.warnNoExternalMic, d.warnNoExternalMic)
        silenceThreshold = v(.silenceThreshold, d.silenceThreshold)
        silenceSeconds = v(.silenceSeconds, d.silenceSeconds)
        showLevel = v(.showLevel, d.showLevel)
        warnSidewaysFace = v(.warnSidewaysFace, d.warnSidewaysFace)
        showProductBox = v(.showProductBox, d.showProductBox)
        useProductZone = v(.useProductZone, d.useProductZone)
        productZoneX = v(.productZoneX, d.productZoneX); productZoneY = v(.productZoneY, d.productZoneY)
        productZoneW = v(.productZoneW, d.productZoneW); productZoneH = v(.productZoneH, d.productZoneH)
        showVUMeter = v(.showVUMeter, d.showVUMeter)
        showGestureBar = v(.showGestureBar, d.showGestureBar)
        showMicChip = v(.showMicChip, d.showMicChip)
        showStorage = v(.showStorage, d.showStorage)
        hidePreviewWhileFilming = v(.hidePreviewWhileFilming, d.hidePreviewWhileFilming)
        sendPreview = v(.sendPreview, d.sendPreview)
        previewFPS = v(.previewFPS, d.previewFPS)
        previewSize = v(.previewSize, d.previewSize)
        gestureSpeed = v(.gestureSpeed, d.gestureSpeed)
    }

    private enum LegacyKeys: String, CodingKey { case cornerSide }

    enum CodingKeys: String, CodingKey {
        case gesturesEnabled, gestureMode, disabledGestures, gestureMap, peaceWaits, gestureSet, notes, showNotes, notesSize, cheatSheetSize, cheatSheetIconsOnly, notesOffset, cheatSheetOffset, notesWidth, zoneX, zoneY, zoneW, zoneH, holdSeconds,
             jointConfidence, straightAngle, bentAngle, maxTilt, stillness, minFrames, cooldownSeconds,
             lockoutSeconds, gestureDebug, countdown, minCountIn, countInBeeps, confirmBeep, beepVolume,
             trimGesture, trimOffset, deleteAfterTransfer, sendWhileFilming, frontCamera, uhd, fps, quality, hevc, hdr, exposureBias, protectHighlights, whiteFromWhitest, whiteSpot, useFlags, rainbowReference, autoHighlights,
             mirrorPreview, focusOnShownObjects, objectHoldSeconds, objectReleaseSeconds, showFocusTarget,
             warnNoExternalMic, silenceThreshold, silenceSeconds, showLevel, warnSidewaysFace, showProductBox, showVUMeter, showGestureBar,
             showMicChip, showStorage, hidePreviewWhileFilming, sendPreview, previewFPS, previewSize, gestureSpeed,
             useProductZone, productZoneX, productZoneY, productZoneW, productZoneH
    }

    /// The gesture reader's thresholds from these settings.
    var tuning: GestureTuning {
        GestureTuning(hold: holdSeconds, jointConfidence: Float(jointConfidence), straight: CGFloat(straightAngle),
                      bent: CGFloat(bentAngle), maxTilt: CGFloat(maxTilt), stillness: CGFloat(stillness),
                      minFrames: minFrames)
    }

    mutating func apply(_ preset: GesturePreset) {
        switch preset {
        case .loose: (jointConfidence, straightAngle, bentAngle, maxTilt, stillness, minFrames) = (0.12, 128, 140, 85, 1.3, 3)
        case .medium: (jointConfidence, straightAngle, bentAngle, maxTilt, stillness, minFrames) = (0.25, 148, 122, 65, 0.7, 4)
        case .strict: (jointConfidence, straightAngle, bentAngle, maxTilt, stillness, minFrames) = (0.4, 160, 110, 45, 0.45, 6)
        }
    }

    /// The gesture box in screen terms; resets to the top right.
    mutating func resetZone() {
        let d = CaptureSettings()
        (zoneX, zoneY, zoneW, zoneH) = (d.zoneX, d.zoneY, d.zoneW, d.zoneH)
    }

    /// The product box back in the middle.
    mutating func resetProductZone() {
        let d = CaptureSettings()
        (productZoneX, productZoneY, productZoneW, productZoneH) = (d.productZoneX, d.productZoneY, d.productZoneW, d.productZoneH)
    }
}

/// Which microphone is in use. Changes rarely, so the mic chip doesn't redraw with the meter.
final class MicRoute: ObservableObject {
    @Published fileprivate(set) var micName = "iPhone mic"
    @Published fileprivate(set) var isExternal = false
    @Published fileprivate(set) var isStereo = false
}

/// A hand in view: the sign being held and how far along it is, and whether a hand is in the
/// gesture box. Updated up to 4 times a second, kept apart from the main model so only the
/// pieces that show it redraw.
final class HandState: ObservableObject {
    @Published fileprivate(set) var progress: GestureProgress?
    @Published fileprivate(set) var inZone = false
}

/// How loud the microphone is. Updated 10 times a second (4 during a take), kept apart
/// from the main model so only the meter redraws.
final class AudioMeter: ObservableObject {
    struct Channel: Equatable {
        var average: Float
        var peak: Float
    }

    @Published private(set) var channels: [Channel] = []
    /// Which mic it is (the mic chip watches this, not the meter).
    let route = MicRoute()
    var micName: String { route.micName }
    var isExternal: Bool { route.isExternal }
    /// Last time the mic picked up anything above a dead-quiet level.
    private(set) var lastSoundAt = Date()
    /// Below this (dBFS) counts as no sound at all.
    var silenceThreshold: Float = -65

    var isStereo: Bool { channels.count >= 2 }

    /// Off when the meter isn't on screen: the silence warning still hears the sound, but
    /// nothing redraws.
    var visible = true

    func update(_ levels: [CameraController.ChannelLevel]) {
        let new = levels.prefix(2).map { Channel(average: $0.average, peak: $0.peak) }
        if new.contains(where: { $0.peak > silenceThreshold }) { lastSoundAt = Date() }
        let stereo = new.count >= 2
        if route.isStereo != stereo { route.isStereo = stereo }
        guard visible else {
            if !channels.isEmpty { channels = [] }
            return
        }
        if new != channels { channels = new }
    }

    func updateRoute() {
        let inputs = AVAudioSession.sharedInstance().currentRoute.inputs
        let name: String
        let external: Bool
        if let input = inputs.first {
            external = input.portType != .builtInMic
            name = external ? input.portName : "iPhone mic"
        } else {
            external = false
            name = "No mic"
        }
        if name != route.micName { route.micName = name }
        if external != route.isExternal { route.isExternal = external }
    }

    func resetSilenceTimer() { lastSoundAt = Date() }

    /// The meter stops for the rest of a take once the no-sound check is done: nothing to draw.
    func clear() {
        if !channels.isEmpty { channels = [] }
    }
}

/// Where the camera is focusing, in preview (screen) coordinates.
final class FocusTracker: ObservableObject {
    enum Mode { case auto, face, manual, object }
    @Published private(set) var rect: CGRect?
    @Published private(set) var mode: Mode = .auto
    @Published var adjusting = false

    func set(_ newRect: CGRect, mode newMode: Mode) {
        if newMode != mode { mode = newMode }
        if let rect, abs(rect.midX - newRect.midX) < 4, abs(rect.midY - newRect.midY) < 4,
           abs(rect.width - newRect.width) < 6 { return }
        rect = newRect
    }

    /// No box (during a take, when faces aren't passed on).
    func clear() {
        if rect != nil { rect = nil }
        if mode != .auto { mode = .auto }
    }
}

struct RecognizedGesture: Equatable, Identifiable {
    let id = UUID()
    var gesture: HandGesture
    var action: String
}

enum OrientationMode: String, CaseIterable, Identifiable {
    case auto, portrait, landscape
    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: return "Follow phone"
        case .portrait: return "Portrait 9:16"
        case .landscape: return "Landscape 16:9"
        }
    }

    var shortLabel: String {
        switch self {
        case .auto: return "Auto"
        case .portrait: return "9:16"
        case .landscape: return "16:9"
        }
    }

    var symbol: String {
        switch self {
        case .auto: return "arrow.triangle.2.circlepath"
        case .portrait: return "rectangle.portrait"
        case .landscape: return "rectangle"
        }
    }

    var mask: UIInterfaceOrientationMask {
        switch self {
        case .auto: return .allButUpsideDown
        case .portrait: return .portrait
        case .landscape: return .landscape
        }
    }
}

/// The box around a product she's holding up, in preview coordinates.
struct ProductBox: Equatable {
    var rect: CGRect
    var name: String?
    var confidence: Double
    /// The Mac has matched it to a product.
    var known: Bool { name != nil && confidence >= 0.7 }
    /// Sure enough to show the name.
    var labelled: Bool { known }
}

struct PhoneStorage: Equatable {
    var freeBytes: Int64
    var bytesPerSecond: Double
    var secondsLeft: Double
}

struct Toast: Equatable, Identifiable {
    let id = UUID()
    var text: String
    var color: Color
}

final class CameraAppModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case countdown(Int)
        case recording
    }

    @Published private(set) var phase: Phase = .idle {
        didSet { if phase != oldValue { sendStatus(); updateScreenPreview() } }
    }
    /// The phone's own picture is off for this take (Settings: hide the preview while filming).
    @Published private(set) var screenPreviewHidden = false
    @Published private(set) var recordingStart: Date?
    @Published private(set) var currentNumber = 1
    @Published private(set) var sessionName: String
    @Published var settings: CaptureSettings {
        didSet { settingsChanged(from: oldValue) }
    }
    /// The sign being held and the hand in the gesture box (watched only by what shows them).
    let hand = HandState()
    var gestureProgress: GestureProgress? { hand.progress }
    /// What the phone sees per finger (Settings → Gestures → Show what it sees).
    @Published private(set) var gestureDebugText: String?
    /// The gesture corner on screen (preview coordinates), when gestures use the corner.
    @Published private(set) var zoneScreenRect: CGRect?
    /// The product box on screen (preview coordinates), when only products inside it count.
    @Published private(set) var productZoneScreenRect: CGRect?
    /// How hot the phone is: 0 fine, 1 warm, 2 hot, 3 too hot, 4 about to shut down. The
    /// higher of iOS's thermal state and the camera's own pressure level.
    @Published private(set) var heatLevel = 0
    /// Shown while the phone is hot and AutoKam is going easy on it.
    @Published private(set) var heatNotice: String?
    private var thermalLevel = 0
    private var pressureLevel = 0
    /// The hottest the phone got during the take being filmed (same scale as heatLevel).
    private var takeHeatPeak = 0
    /// The take that just ended lost frames: shown until she taps OK (here or on the Mac) or
    /// the next take starts. Filming isn't held up by it.
    @Published private(set) var dropAlert: DropAlert?
    struct DropAlert: Equatable {
        let take: Int
        var frames: Int
    }
    /// The number of the take that last started filming (for the dropped-frames notice).
    private var droppedTakeNumber = 0
    private var thermalObserver: NSObjectProtocol?
    /// A hand is in the gesture corner right now.
    var handInZone: Bool { hand.inZone }
    @Published private(set) var toast: Toast?
    @Published private(set) var flashColor: Color?
    @Published private(set) var cameraReady = false
    /// What the camera is really running, e.g. "4K 60".
    @Published private(set) var activeMode: CameraController.ActiveMode?
    @Published private(set) var accessDenied = false
    /// Why the camera or its sound is paused (e.g. on a phone call); nil when all is well.
    @Published private(set) var cameraNotice: String?
    /// Portrait or landscape video. The screen rotates to match.
    @Published var orientationMode: OrientationMode {
        didSet {
            UserDefaults.standard.set(orientationMode.rawValue, forKey: "orientationMode")
            applyScreenOrientation()
            updateCaptureAngle(rawCaptureAngle)
            lookAtFaceNow()
        }
    }
    /// Whether the next (or current) take is landscape.
    @Published private(set) var recordsLandscape = false
    /// The part of the video being recorded, and the try at it (the next one when idle).
    @Published private(set) var segment = 1
    @Published private(set) var segmentTake = 1
    /// Pops up big on screen for a moment when a gesture fires.
    @Published private(set) var recognized: RecognizedGesture?
    /// A small, non-blocking sound warning (no external mic, or no sound while recording).
    @Published private(set) var audioWarning: String?
    /// Shown when her face is on its side in the picture being recorded.
    @Published private(set) var sidewaysNotice: String?
    /// Free space on the phone and how long it lasts at the current quality.
    @Published private(set) var storage: PhoneStorage?
    private var storageTick = 0
    /// The Mac runs a different AutoKam than this phone.
    @Published private(set) var versionNotice: String?
    /// A newer AutoKam is out.
    @Published private(set) var updateAvailable = false
    private var macRevision: Int?
    private var updateTimer: Timer?
    /// The box around a product she's holding up (experimental).
    @Published private(set) var productBox: ProductBox?
    private var shownFramePoint: CGPoint?
    private var shotTimer: Timer?
    private var shotsSent = 0
    private let idleShotID = UUID()
    @Published var showWalkthrough = !UserDefaults.standard.bool(forKey: "walkthroughSeen")

    let meter = AudioMeter()
    let focus = FocusTracker()
    let level = LevelMeter()
    private let beeper = Beeper()

    let camera = CameraController()
    let link = PhoneLink()
    let store = TakeStore()
    private let gestures = GestureDetector()
    private let previewEncoder = PreviewEncoder()

    private var currentTake: TakeInfo?
    private var lastTakeID: UUID?
    private var nextNumber: Int {
        didSet {
            UserDefaults.standard.set(nextNumber, forKey: "nextTakeNumber")
            if phase != .recording { currentNumber = nextNumber }
        }
    }
    private var countdownTimer: Timer?
    private var statusTimer: Timer?
    private var uploading = Set<UUID>()
    private weak var previewLayer: AVCaptureVideoPreviewLayer?
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservers: [NSKeyValueObservation] = []
    private var captureAngle: CGFloat = 90
    private var rawCaptureAngle: CGFloat = 90
    private var toastWork: DispatchWorkItem?
    private var recognizedWork: DispatchWorkItem?
    private var meterTimer: Timer?
    private var manualFocusPoint: CGPoint?
    /// Focus point of something she's holding up to the camera.
    private var objectFocusPoint: CGPoint?
    private var lastFaceAt = Date.distantPast
    private var snoozedWarning: (text: String, until: Date)?
    private var lastGestureForMac: (HandGesture, Date)?
    private var routeObserver: NSObjectProtocol?
    private var takeHadSoundWarning = false
    /// During a take, the no-sound check runs until the mic hears something or two minutes
    /// pass; then it and the sound meter stop for the rest of the take.
    private var soundCheckDone = false
    /// No sound in the take's first two minutes: the warning stays up for the rest of it.
    private var soundCheckFailed = false
    private var soundCheckFrom = Date.distantPast
    private static let soundCheckSeconds: TimeInterval = 120
    private var started = false

    // Read on the capture queue.
    private var previewEnabled = true
    private var previewMirrored = false // the Mac view matches the recording: never mirrored
    /// What the Mac asked for (see Message.liveViewWanted): -1 = the phone's own setting (also
    /// until it says, so an older Mac still gets the live view), 0 = none. Read on the camera
    /// queue.
    private var macLiveViewFPS: Double {
        get { _macLiveViewFPS.value }
        set { _macLiveViewFPS.value = newValue }
    }
    private let _macLiveViewFPS = Guarded<Double>(-1)
    /// Mac View is on at the Mac (Message.macView). Off: no pictures of any kind go to the Mac.
    /// Read on the camera queue.
    private let _macViewOn = Guarded(true)
    /// Pictures may go to the Mac: "Send live view" is on here and Mac View is on at the Mac.
    /// Either one off means none at all: no live view, no picture copies, no close-ups.
    private var picturesToMac: Bool { previewEnabled && _macViewOn.value }
    /// A take is being filmed: the live view drops to 5 a second (read on the camera queue).
    private let liveViewDuringTake = Guarded(false)
    /// A take is being filmed: the phone's own sideways-face check doesn't run (read on the
    /// camera queue).
    private let takeRunning = Guarded(false)
    /// How much of the take was sent while filming before "Send to the Mac while filming" was
    /// turned off partway through it.
    private var pausedLiveSent: Int64 = 0
    /// Keeps the app running in the background long enough to finish a take's file.
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    // Read on the capture queue.
    /// A close-up to grab on the next frame: where, for which take, how far into it.
    private typealias Shot = (point: CGPoint, take: UUID, at: Double, rect: CGRect?)
    private let _pendingShot = Guarded<Shot?>(nil)
    private var pendingShot: Shot? {
        get { _pendingShot.value }
        set { _pendingShot.value = newValue }
    }
    /// The Mac asked for a close-up (it now finds the product itself); until a while after,
    /// the phone doesn't send its own.
    private var macCloseUpAt = Date.distantPast
    /// The box was started by the Mac (it saw a product or a barcode), not by her hand.
    private var macStartedBox = false
    private var macFocusAt: CGPoint?
    /// Her voice, copied small for the Mac to listen to while filming.
    /// "You said that line again", from the Mac.
    @Published private(set) var repeatNotice: String?
    /// Set while notes from the Mac are being saved, so they aren't sent straight back.
    private var notesFromMac = false
    private var notesSendWork: DispatchWorkItem?

    /// The notes for the part she's on (nil when there are none or they're switched off).
    var currentNotes: (part: Int, of: Int, text: String)? {
        guard settings.showNotes else { return nil }
        let parts = FilmingNotes.parts(settings.notes)
        guard !parts.isEmpty else { return nil }
        let k = min(max(segment, 1), parts.count)
        return (k, parts.count, parts[k - 1])
    }

    /// Notes typed on the phone go to the Mac too, a moment after she stops typing.
    private func notesEdited() {
        guard !notesFromMac else { return }
        notesSendWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.link.isConnected else { return }
            self.link.send(.notes(text: self.settings.notes))
        }
        notesSendWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }
    private var repeatWork: DispatchWorkItem?
    /// The product box in the upright frame (0–1, origin top-left), and where her hand is
    /// while she's showing something; the product's own box once it's been found.
    private var productArea: CGRect?
    private var showingAt: CGPoint?
    private let _foundProduct = Guarded<(rect: CGRect, at: Date)?>(nil)
    private var foundProduct: (rect: CGRect, at: Date)? {
        get { _foundProduct.value }
        set { _foundProduct.value = newValue }
    }
    /// Uploads wait while the phone is hot (read on the upload queue).
    private let uploadGate = UploadGate()
    /// On while filming with "Send to the Mac while filming" off: nothing of any take is sent
    /// until the take stops, and a transfer already going pauses where it is.
    private let filmingGate = UploadGate()
    /// Takes whose sending was going on when the app closed twice; they wait for a tap.
    private var heldUploads = Set<UUID>()
    /// Live view rate and size after heat (read on the camera queue).
    private let _previewFPS = Guarded(15.0)
    private var previewFPS: Double {
        get { _previewFPS.value }
        set { _previewFPS.value = newValue }
    }
    private let _previewSize = Guarded(720.0)
    private var previewSize: Double {
        get { _previewSize.value }
        set { _previewSize.value = newValue }
    }

    init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: "settings"),
           let saved = try? JSONDecoder().decode(CaptureSettings.self, from: data) {
            settings = saved
        } else {
            settings = CaptureSettings()
        }
        sessionName = defaults.string(forKey: "sessionName") ?? ""
        orientationMode = OrientationMode(rawValue: defaults.string(forKey: "orientationMode") ?? "") ?? .auto
        nextNumber = max(1, defaults.integer(forKey: "nextTakeNumber"))
        currentNumber = nextNumber
        segment = max(1, defaults.integer(forKey: "segment"))
        segmentTake = max(1, defaults.integer(forKey: "segmentTake"))
        previewEnabled = settings.sendPreview
        wire()
    }

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        started = true
        UIApplication.shared.isIdleTimerDisabled = true
        UIDevice.current.isBatteryMonitoringEnabled = true
        applyScreenOrientation()
        startFollowingPhoneTurns()
        thermalObserver = NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification,
                                                                 object: nil, queue: .main) { [weak self] _ in
            self?.thermalChanged()
        }
        thermalChanged()
        checkUploadsThatClosedTheApp()
        store.checkInterruptedTakes { [weak self] takes in
            guard let self else { return }
            for info in takes {
                if self.link.isConnected { self.link.send(.takeInfo(info)) }
                if info.damaged == true {
                    self.showToast("\(info.displayName) was cut off and can\u{2019}t be played. It\u{2019}s kept on this iPhone.", color: .orange)
                } else {
                    self.showToast("\(info.displayName) was cut off but saved up to that point", color: .yellow)
                }
            }
        }
        requestAccess { [weak self] granted in
            guard let self else { return }
            if granted {
                self.configureCamera()
            } else {
                self.accessDenied = true
            }
        }
        link.start()
        // Count-in beeps play while the microphone is live.
        try? AVAudioSession.sharedInstance().setAllowHapticsAndSystemSoundsDuringRecording(true)
        meter.updateRoute()
        if settings.showLevel { level.start() }
        routeObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.routeChanged()
        }
        statusTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.checkWarnings()
            // The focus box is drawn between takes only (no face reports during a take).
            if self.phase != .recording { self.refreshAutoFocusTarget() }
            self.sendStatus()
        }
        startMeter(every: 1.0 / 10)
    }

    /// Reads the sound level: 10 times a second between takes, 4 during a take until the
    /// no-sound check is done.
    private func startMeter(every interval: TimeInterval) {
        meterTimer?.invalidate()
        meterTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.meter.update(self.camera.audioLevels())
        }
    }

    func isGestureOn(_ gesture: HandGesture) -> Bool {
        !settings.disabledGestures.contains(gesture.rawValue)
    }

    func setGesture(_ gesture: HandGesture, on: Bool) {
        settings.disabledGestures.removeAll { $0 == gesture.rawValue }
        if !on { settings.disabledGestures.append(gesture.rawValue) }
    }

    /// One tap on the gesture strip pauses or resumes gestures.
    func toggleGestures() {
        settings.gesturesEnabled.toggle()
        showToast(settings.gesturesEnabled ? "Gestures on" : "Gestures paused", color: .white)
    }

    func walkthroughDone() {
        UserDefaults.standard.set(true, forKey: "walkthroughSeen")
        showWalkthrough = false
    }

    func enteredBackground() {
        cancelCountdown()
        guard phase == .recording else { return }
        // iOS gives the app a little time in the background: ask for it, so the take's file
        // is finished properly, and hand it back once it is.
        endBackgroundTask()
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Finish the take") { [weak self] in
            self?.endBackgroundTask()
        }
        stopTake(good: false, finished: { [weak self] in self?.endBackgroundTask() })
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    func attachPreview(_ layer: AVCaptureVideoPreviewLayer) {
        previewLayer = layer
        setUpRotation(camera.currentDevice)
        updateScreenPreview()
    }

    /// With "Hide the preview while filming" on, the screen's camera picture is switched off for
    /// each take: its connection is turned off (Apple: isEnabled "turns the connection on and
    /// off"), so the screen gets no frames to draw. The recording has its own connection.
    private func updateScreenPreview() {
        let hide = phase == .recording && settings.hidePreviewWhileFilming
        if screenPreviewHidden != hide { screenPreviewHidden = hide }
        if let connection = previewLayer?.connection, connection.isEnabled == hide {
            connection.isEnabled = !hide
        }
    }

    // MARK: - Recording

    var isRecording: Bool { phase == .recording }

    func recordButtonTapped() {
        switch phase {
        case .idle: startTake()
        case .countdown: cancelCountdown()
        case .recording: stopTake(good: false)
        }
    }

    /// `minimumCountIn` makes sure there's time to put a hand down after a gesture.
    func startTake(useCountdown: Bool = true, minimumCountIn: Int = 0) {
        guard phase == .idle, cameraReady else { return }
        let seconds = useCountdown ? max(settings.countdown, minimumCountIn) : 0
        if seconds > 0 {
            phase = .countdown(seconds)
            beep()
            // Her ask (Dec 23): record through the count; the take starts at its zero.
            startLeadIn(zeroIn: Double(seconds))
            countdownTimer?.invalidate()
            countdownTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                self?.tick()
            }
        } else {
            // Right away: recording starts the moment the file is ready to take frames, and
            // the screen says recording only then.
            phase = .countdown(0)
            startLeadIn(zeroIn: nil)
            beginWhenReady = true
        }
    }

    func cancelCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        if case .countdown = phase { phase = .idle }
        beginWhenReady = false
        // The file had started on the count's "1": it goes, and the Mac never heard of it.
        if let lead = leadIn {
            leadIn = nil
            camera.cancelTake(fileURL: store.fileURL(for: lead.id))
        }
    }

    /// Her rule (Dec 23, 2:33 PM): record through the count, and the take starts exactly at its
    /// zero. So when the count starts, the file and its encoders are built and started and
    /// picture and sound go in from then; the file plays from the count's end (what's before it
    /// stays in the file, unplayed). Only that cut, by the clock: never by speech or silence.
    /// The take itself (its number, the Mac's row, "recording" on screen) starts at zero. With
    /// no count, the take starts the moment the file is ready, and the screen says recording
    /// only then.
    private var leadIn: (id: UUID, at: Date, ready: Bool)?
    /// The count ended (or there's no count) before the file was ready: start the take when it is.
    private var beginWhenReady = false
    /// When the count ended and the take began, for the gesture lockout at the start of a take.
    private var countEndedAt: Date?
    private func startLeadIn(zeroIn: Double?) {
        guard leadIn == nil else { return }
        let id = UUID()
        let (angle, config) = takeConfig()
        camera.setRotation(angle)
        leadIn = (id, Date().addingTimeInterval(zeroIn ?? 0), false)
        camera.startTake(fileURL: store.fileURL(for: id), config: config, zeroIn: zeroIn) { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.leadIn?.id == id else { return }
                self.leadIn?.ready = true
                // The take's zero: the count's end, or now when the file was slower than that.
                if let at = self.leadIn?.at, at < Date() { self.leadIn?.at = Date() }
                if self.beginWhenReady {
                    self.beginWhenReady = false
                    self.beginRecording()
                }
            }
        }
    }

    /// The rotation and file settings for the next take.
    private func takeConfig() -> (angle: CGFloat, config: TakeWriter.Config) {
        let angle = captureAngle
        let fps = activeMode?.fps ?? settings.fps
        let width = activeMode?.width ?? (settings.uhd ? 3840 : 1920)
        let hdr = activeMode?.hdr ?? false
        let config = TakeWriter.Config(hevc: settings.hevc || hdr, rotation: angle, fps: fps,
                                       bitrate: videoBitrate(width: width, fps: fps), hdr: hdr)
        return (angle, config)
    }

    /// `byHand`: from a hand sign, which gets the minimum count-in so her hand can come down.
    /// The remote, the Mac and the screen go by the countdown setting alone.
    func retake(byHand: Bool = false) {
        guard phase == .recording else { return }
        stopTake(good: false, quiet: true)
        showToast("\(gesture(for: .start).emoji) Retake — Seg \(String(format: "%02d", segment)), take \(segmentTake)", color: .orange)
        startTake(minimumCountIn: byHand ? settings.minCountIn : 0)
    }

    /// ✌️ Keep this take and move on to the next part. Then count it in, or (with
    /// "Peace sign waits" on) stop and wait for ✋ to start it.
    func cut(gestureAt: Date? = nil, byHand: Bool = false) {
        let sign = gesture(for: .cut).emoji
        let startSign = gesture(for: .start).emoji
        switch phase {
        case .recording:
            stopTake(good: true, gestureAt: gestureAt, quiet: true)
            setSegment(segment + 1)
            if settings.peaceWaits {
                showToast("\(sign) Kept. Part \(segment) is next: \(startSign) when you're ready", color: .green)
            } else {
                showToast("\(sign) Kept. Part \(segment) next", color: .green)
                startTake(minimumCountIn: byHand ? settings.minCountIn : 0)
            }
        case .idle:
            // Move on only past a part that has something filmed.
            if hasTakes(inSegment: segment) { setSegment(segment + 1) }
            if settings.peaceWaits {
                showToast("\(sign) Part \(segment) is next: \(startSign) when you're ready", color: .green)
            } else {
                showToast("\(sign) Part \(segment)", color: .green)
                startTake(minimumCountIn: byHand ? settings.minCountIn : 0)
            }
        case .countdown:
            break
        }
    }

    /// Step the segment back or forward by hand (when not recording).
    func changeSegment(by delta: Int) {
        guard phase == .idle else { return }
        setSegment(max(1, segment + delta))
    }

    func setSegment(_ value: Int) {
        segment = value
        let tried = store.takes
            .filter { $0.info.session == sessionName && $0.info.segment == value }
            .compactMap { $0.info.segmentTake }
            .max() ?? 0
        segmentTake = tried + 1
        saveSegment()
    }

    /// The next try number of the part being filmed: one past every try it has.
    private func renumberTries() {
        let tried = store.takes
            .filter { $0.info.session == sessionName && $0.info.segment == segment }
            .compactMap { $0.info.segmentTake }
            .max() ?? 0
        segmentTake = tried + 1
        saveSegment()
    }

    private func hasTakes(inSegment value: Int) -> Bool {
        store.takes.contains { $0.info.session == sessionName && $0.info.segment == value }
    }

    private func saveSegment() {
        UserDefaults.standard.set(segment, forKey: "segment")
        UserDefaults.standard.set(segmentTake, forKey: "segmentTake")
    }

    // MARK: - Focus

    /// Tap on the preview: focus and expose there (in preview coordinates).
    func focusTap(at point: CGPoint) {
        guard let layer = previewLayer else { return }
        let devicePoint = layer.captureDevicePointConverted(fromLayerPoint: point)
        if pickingWhiteSpot {
            // This tap marks the white reference instead of focusing.
            pickingWhiteSpot = false
            settings.whiteSpot = [Double(min(max(devicePoint.x, 0), 1)), Double(min(max(devicePoint.y, 0), 1))]
            settings.whiteFromWhitest = true
            lastPictureCheck = 0
            refreshAutoFocusTarget()
            showToast("White spot set", color: .white)
            return
        }
        manualFocusPoint = devicePoint
        objectFocusPoint = nil
        camera.focus(at: devicePoint)
        focus.set(CGRect(x: point.x - 45, y: point.y - 45, width: 90, height: 90), mode: .manual)
    }

    /// Long-press: back to automatic focus (follows her face).
    func resetFocus() {
        manualFocusPoint = nil
        objectFocusPoint = nil
        camera.focus(at: nil)
        lastFaceAt = .distantPast
        refreshAutoFocusTarget()
        showToast("Autofocus", color: .white)
    }

    /// She's holding something up (point in frame coordinates), or has put it away (nil).
    private func showingChanged(_ framePoint: CGPoint?) {
        link.send(.showing(point: framePoint.map { [Double($0.x), Double($0.y)] }))
        guard manualFocusPoint == nil else { return } // a tapped focus point wins
        if let framePoint {
            let wasShowing = objectFocusPoint != nil
            // Focus on what she's holding up. Nothing is sent to identify it: the Mac finds the
            // product from the take's file once it arrives.
            shownFramePoint = framePoint
            showingAt = framePoint
            let devicePoint = camera.devicePoint(forFramePoint: framePoint)
            objectFocusPoint = devicePoint
            camera.focus(at: devicePoint)
            refreshAutoFocusTarget()
            if !wasShowing, hand.progress != nil { hand.progress = nil }
        } else if objectFocusPoint != nil {
            objectFocusPoint = nil
            camera.focus(at: nil) // back to following her face
            lastFaceAt = .distantPast
            refreshAutoFocusTarget()
        }
    }

    /// The Mac found a line said twice in the take it just received (it reads the take's file
    /// once it arrives, so this comes after the take).
    private func showRepeat(_ line: String) {
        repeatWork?.cancel()
        repeatNotice = line
        flash(.orange)
        let work = DispatchWorkItem { [weak self] in self?.repeatNotice = nil }
        repeatWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }

    /// The camera reports faces with every frame (up to 60 a second); the focus box only
    /// needs a few of those (CameraController passes on at most 4 a second).
    private func updateFaces(_ objects: [AVMetadataObject]) {
        guard manualFocusPoint == nil, objectFocusPoint == nil, let layer = previewLayer else { return }
        let faces = objects.compactMap { $0 as? AVMetadataFaceObject }
        guard let face = faces.max(by: { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }),
              let converted = layer.transformedMetadataObject(for: face) else { return }
        lastFaceAt = Date()
        focus.set(converted.bounds.insetBy(dx: -converted.bounds.width * 0.1, dy: -converted.bounds.height * 0.1), mode: .face)
    }

    /// Tells the detector which gestures count where, and places the box on screen.
    private func applyGestureMode() {
        gestures.tuning = settings.tuning
        gestures.requireBothHands = settings.gestureMode == .bothHands
        gestures.cooldown = settings.cooldownSeconds
        gestures.objectHold = settings.objectHoldSeconds
        gestures.objectRelease = settings.objectReleaseSeconds
        meter.silenceThreshold = Float(settings.silenceThreshold)
        applyHeat()
        // The product box, as recorded (unmirrored): top-left for close-ups, y-up for the
        // detector.
        if settings.useProductZone {
            let x = previewIsMirrored ? 1 - settings.productZoneX - settings.productZoneW : settings.productZoneX
            let area = CGRect(x: x, y: settings.productZoneY, width: settings.productZoneW, height: settings.productZoneH)
            productArea = area
            gestures.productZone = CGRect(x: area.minX, y: 1 - area.maxY, width: area.width, height: area.height)
        } else {
            productArea = nil
            gestures.productZone = nil
        }
        if settings.gestureMode == .corner {
            // The box is set as seen on screen; a mirrored preview shows the picture flipped,
            // so flip it back for the detector (which sees the picture as recorded).
            let x = previewIsMirrored ? 1 - settings.zoneX - settings.zoneW : settings.zoneX
            gestures.zone = CGRect(x: x, y: 1 - settings.zoneY - settings.zoneH, width: settings.zoneW, height: settings.zoneH)
        } else {
            gestures.zone = nil
        }
        updateZoneOnScreen()
    }

    private var previewIsMirrored: Bool { settings.frontCamera && settings.mirrorPreview }

    /// Where the picture sits on screen (the preview letterboxes it).
    private var videoRectOnScreen: CGRect? {
        guard let layer = previewLayer, layer.connection != nil else { return nil }
        let video = layer.layerRectConverted(fromMetadataOutputRect: CGRect(x: 0, y: 0, width: 1, height: 1))
        return video.width > 0 && video.height > 0 ? video : nil
    }

    private func updateZoneOnScreen() {
        if settings.useProductZone, settings.focusOnShownObjects, settings.gesturesEnabled, let video = videoRectOnScreen {
            let rect = CGRect(x: video.minX + settings.productZoneX * video.width, y: video.minY + settings.productZoneY * video.height,
                              width: settings.productZoneW * video.width, height: settings.productZoneH * video.height)
            if productZoneScreenRect != rect { productZoneScreenRect = rect }
        } else if productZoneScreenRect != nil {
            productZoneScreenRect = nil
        }
        guard settings.gestureMode == .corner, settings.gesturesEnabled, let video = videoRectOnScreen else {
            if zoneScreenRect != nil { zoneScreenRect = nil }
            return
        }
        let rect = CGRect(x: video.minX + settings.zoneX * video.width, y: video.minY + settings.zoneY * video.height,
                          width: settings.zoneW * video.width, height: settings.zoneH * video.height)
        if zoneScreenRect != rect { zoneScreenRect = rect }
    }

    /// She dragged or resized the gesture box (screen coordinates).
    func setZone(_ rect: CGRect) {
        guard let video = videoRectOnScreen else { return }
        var w = min(max(rect.width / video.width, 0.15), 1)
        var h = min(max(rect.height / video.height, 0.15), 1)
        let x = min(max((rect.minX - video.minX) / video.width, 0), 1 - w)
        let y = min(max((rect.minY - video.minY) / video.height, 0), 1 - h)
        w = min(w, 1 - x); h = min(h, 1 - y)
        settings.zoneX = Double(x); settings.zoneY = Double(y)
        settings.zoneW = Double(w); settings.zoneH = Double(h)
    }

    /// She dragged or resized the product box (screen coordinates).
    func setProductZone(_ rect: CGRect) {
        guard let video = videoRectOnScreen else { return }
        var w = min(max(rect.width / video.width, 0.15), 1)
        var h = min(max(rect.height / video.height, 0.15), 1)
        let x = min(max((rect.minX - video.minX) / video.width, 0), 1 - w)
        let y = min(max((rect.minY - video.minY) / video.height, 0), 1 - h)
        w = min(w, 1 - x); h = min(h, 1 - y)
        settings.productZoneX = Double(x); settings.productZoneY = Double(y)
        settings.productZoneW = Double(w); settings.productZoneH = Double(h)
    }

    // MARK: Dropped frames

    /// Her rule (Dec 23): a take never stops for lost frames. While filming, a warning shows
    /// how many it has lost so far (on the phone and the Mac); when the take ends, a notice
    /// says how many it lost. `count` is the take's running total of lost frames.
    private func framesLost(_ count: Int) {
        switch phase {
        case .recording:
            takeDropsSoFar = count
            sendStatus()
        case .idle, .countdown:
            // Lost at the very end of the take just stopped (still being finished).
            if var alert = dropAlert {
                if count > alert.frames { alert.frames = count; dropAlert = alert; sendStatus() }
            } else if count > takeDropsAtStop {
                dropAlert = DropAlert(take: droppedTakeNumber, frames: count)
                sendStatus()
            }
        }
    }

    /// Frames the take being filmed has lost so far (0 when it's lost none).
    @Published private(set) var takeDropsSoFar = 0
    /// What the take just stopped had lost when it stopped.
    private var takeDropsAtStop = 0

    /// The warning while filming, nil when nothing's been lost.
    var dropWarning: String? {
        guard phase == .recording, takeDropsSoFar > 0 else { return nil }
        return "Lost \(takeDropsSoFar) frame\(takeDropsSoFar == 1 ? "" : "s") so far. Still filming."
    }

    /// OK on the dropped-frames notice (the phone's button or the Mac's).
    func acknowledgeDrops() {
        guard dropAlert != nil else { return }
        dropAlert = nil
        sendStatus()
    }

    // MARK: Heat

    private func thermalChanged() {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermalLevel = 0
        case .fair: thermalLevel = 1
        case .serious: thermalLevel = 2
        case .critical: thermalLevel = 3
        @unknown default: thermalLevel = 0
        }
        heatChanged()
    }

    /// The phone got hotter or cooler. Hot (serious): keep her frame rate, read hands less often,
    /// send a smaller, slower live view and hold transfers. Heat never stops or blocks a take
    /// (her call): a take that got hot ends with the alert tone instead.
    private func heatChanged() {
        let level = max(thermalLevel, pressureLevel)
        guard level != heatLevel else { return }
        let old = heatLevel
        heatLevel = level
        if phase == .recording { takeHeatPeak = max(takeHeatPeak, level) }
        applyHeat()
        if phase == .recording {
            // No toast over the take; the tone at the end says it got hot.
        } else if level >= 3 && old < 3 {
            showToast("iPhone is very hot. Filming still works; it may slow down.", color: .red)
        } else if level >= 2 && old < 2 {
            showToast("iPhone is hot: transfers wait until it cools. Filming stays at your frame rate.", color: .orange)
        } else if level < 2 && old >= 2 {
            showToast("iPhone has cooled down", color: .green)
            didConnect() // picks up held transfers
        }
    }

    private func applyHeat() {
        let hot = heatLevel >= 2
        previewFPS = hot ? min(settings.previewFPS, 4) : heatLevel == 1 ? min(settings.previewFPS, 8) : settings.previewFPS
        previewSize = hot ? min(settings.previewSize, 480) : settings.previewSize
        gestures.minInterval = hot ? 0.35 : 0.25
        // Filming stays at the frame rate she chose; only the extras slow down.
        camera.setFrameRateCap(nil)
        uploadGate.paused = hot
        let notice: String? = heatLevel >= 3
            ? "iPhone is very hot: transfers paused and live view slowed. Filming stays on."
            : hot ? "iPhone is hot: transfers paused and live view slowed. Filming stays at your frame rate." : nil
        if heatNotice != notice { heatNotice = notice }
    }

    // MARK: Transfers that closed the app

    /// A take that was being sent each of the last two times the app closed waits for a tap
    /// (Settings → Send waiting takes now) instead of starting again by itself.
    private func checkUploadsThatClosedTheApp() {
        let defaults = UserDefaults.standard
        let active = defaults.stringArray(forKey: "activeUploads") ?? []
        defaults.removeObject(forKey: "activeUploads")
        var crashes = defaults.dictionary(forKey: "uploadCrashes") as? [String: Int] ?? [:]
        for id in active { crashes[id, default: 0] += 1 }
        defaults.set(crashes, forKey: "uploadCrashes")
        for (id, count) in crashes where count >= 2 {
            guard let uuid = UUID(uuidString: id), let take = store.take(uuid), !take.synced else { continue }
            heldUploads.insert(uuid)
            showToast("\(take.info.displayName) is waiting: the app closed while sending it. Tap Send waiting takes now to retry.", color: .orange)
        }
    }

    private func markUploading(_ id: UUID, _ on: Bool) {
        let defaults = UserDefaults.standard
        var active = defaults.stringArray(forKey: "activeUploads") ?? []
        active.removeAll { $0 == id.uuidString }
        if on { active.append(id.uuidString) }
        defaults.set(active, forKey: "activeUploads")
        if !on, store.take(id)?.synced == true {
            var crashes = defaults.dictionary(forKey: "uploadCrashes") as? [String: Int] ?? [:]
            crashes[id.uuidString] = nil
            defaults.set(crashes, forKey: "uploadCrashes")
        }
    }

    func applyPreset(_ preset: GesturePreset) {
        settings.apply(preset)
        showToast("Gestures: \(preset.label)", color: .white)
    }

    func resetAllSettings() {
        // Not mid-take: a reset can change the camera, which would rebuild it under the take.
        guard phase == .idle else { return }
        // Her notes aren't a setting (and the Mac shares them): they stay.
        var fresh = CaptureSettings()
        fresh.notes = settings.notes
        settings = fresh
        showToast("Settings reset", color: .white)
    }

    /// Without a face, autofocus works on the middle of the frame (or the tapped point).
    private func refreshAutoFocusTarget() {
        updateZoneOnScreen()
        var spot: CGPoint?
        if settings.whiteFromWhitest, let layer = previewLayer {
            if settings.whiteSpot.count == 2 {
                spot = layer.layerPointConverted(fromCaptureDevicePoint: CGPoint(x: settings.whiteSpot[0], y: settings.whiteSpot[1]))
            } else if let flagSpot {
                spot = layer.layerPointConverted(fromCaptureDevicePoint: flagSpot)
            }
        }
        if spot != whiteSpotOnScreen { whiteSpotOnScreen = spot }
        guard let layer = previewLayer else { return }
        if let manual = manualFocusPoint {
            let p = layer.layerPointConverted(fromCaptureDevicePoint: manual)
            focus.set(CGRect(x: p.x - 45, y: p.y - 45, width: 90, height: 90), mode: .manual)
        } else if let object = objectFocusPoint {
            let p = layer.layerPointConverted(fromCaptureDevicePoint: object)
            focus.set(CGRect(x: p.x - 55, y: p.y - 55, width: 110, height: 110), mode: .object)
        } else if phase == .recording {
            // Faces aren't passed on during a take, so there's no face box to keep up to date.
            focus.clear()
        } else if Date().timeIntervalSince(lastFaceAt) > 0.6 {
            let p = layer.layerPointConverted(fromCaptureDevicePoint: CGPoint(x: 0.5, y: 0.5))
            focus.set(CGRect(x: p.x - 60, y: p.y - 60, width: 120, height: 120), mode: .auto)
        }
    }

    // MARK: - Sound

    private func routeChanged() {
        let wasExternal = meter.isExternal
        meter.updateRoute()
        if meter.isExternal && !wasExternal {
            showToast("🎙 \(meter.micName) connected", color: .green)
        } else if !meter.isExternal && wasExternal {
            showToast("🎙 External mic disconnected", color: .orange)
        }
    }

    private func checkWarnings() {
        // The mic's name is kept up to date by routeChanged (AVAudioSession's route change).
        var warning: String?
        if settings.warnNoExternalMic && !meter.isExternal {
            warning = "No external mic — using the \(meter.micName)"
        }
        if phase == .recording, let start = recordingStart {
            if !soundCheckDone {
                let heard = meter.lastSoundAt > soundCheckFrom
                if heard || Date().timeIntervalSince(start) > Self.soundCheckSeconds {
                    // Done for this take: the mic heard her, or it's been two minutes. The
                    // meter stops until the take ends.
                    soundCheckDone = true
                    soundCheckFailed = !heard
                    meterTimer?.invalidate()
                    meterTimer = nil
                    meter.clear()
                }
            }
            if soundCheckFailed || (!soundCheckDone && Date().timeIntervalSince(max(start, meter.lastSoundAt)) > settings.silenceSeconds) {
                warning = "No sound detected — check the mic"
            }
        }
        if let snoozed = snoozedWarning, snoozed.text == warning, Date() < snoozed.until {
            warning = nil
        }
        if warning != audioWarning { audioWarning = warning }
    }

    /// Tapping a warning hides it for two minutes.
    func dismissWarning() {
        if let audioWarning { snoozedWarning = (audioWarning, Date().addingTimeInterval(120)) }
        audioWarning = nil
    }

    /// The next take number of a session the Mac switched to while a take was being filmed.
    private var sessionStartOwed: Int?

    /// `finished` runs on the main thread once the take's file is complete.
    func stopTake(good: Bool, gestureAt: Date? = nil, quiet: Bool = false, finished: (() -> Void)? = nil) {
        guard phase == .recording, let take = currentTake else {
            finished?()
            return
        }
        let started = recordingStart
        phase = .idle
        // Lost frames: the notice comes up now, with how many (the alert tone plays below).
        takeDropsAtStop = takeDropsSoFar
        if takeDropsSoFar > 0 {
            dropAlert = DropAlert(take: take.number, frames: takeDropsSoFar)
            if takeHeatPeak < 2 { beeper.play(.hot, volume: max(settings.beepVolume, 0.6)) }
        }
        takeDropsSoFar = 0
        // The phone got hot (iOS's "serious" or worse) at some point in this take: the alert tone.
        if takeHeatPeak >= 2 {
            beeper.play(.hot, volume: max(settings.beepVolume, 0.6))
        }
        takeHeatPeak = 0
        // Catch up if the phone was turned during the take.
        applyScreenOrientation()
        updateCaptureAngle(rawCaptureAngle)
        currentTake = nil
        recordingStart = nil
        lastTakeID = take.id
        currentNumber = nextNumber
        if take.segment == segment {
            // The next try: after every try this part has (moved ones from the Mac included).
            renumberTries()
        }
        if let owed = sessionStartOwed {
            // The Mac moved to another session during this take (and didn't come back to
            // this take's own): that session's numbering starts now.
            sessionStartOwed = nil
            if take.session != sessionName {
                nextNumber = max(1, owed)
                setSegment(1)
            }
        }
        updateCaptureAngle(rawCaptureAngle)
        if good {
            flash(.green)
            showToast("\(gesture(for: .keep).emoji) \(take.displayName) kept", color: .green)
        } else if !quiet {
            showToast("\(take.displayName) saved", color: .white)
        }
        let trim = settings.trimGesture
        let sent = max(stopLiveSend(), pausedLiveSent)
        pausedLiveSent = 0
        liveViewDuringTake.value = false
        takeRunning.value = false
        camera.setFaceReports(true)
        lastFaceAt = .distantPast
        filmingGate.paused = false
        // Between takes: the level line and the full-rate sound meter come back.
        if settings.showLevel { level.start() }
        if self.started {
            startMeter(every: 1.0 / 10)
            startFollowingPhoneTurns()
        }
        soundCheckDone = false
        soundCheckFailed = false
        repeatWork?.cancel()
        repeatNotice = nil
        camera.stopTake { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                var info = self.store.take(take.id)?.info ?? take
                info.finished = true
                info.totalBytes = result.bytes
                info.duration = result.duration
                // The recording failed partway but left a file: it's handled like a take cut
                // off by the app closing (kept on this iPhone, sent as it is, and the Mac works
                // out whether it plays), not reported as empty.
                if !result.ok && result.bytes > 0 { info.interrupted = true }
                info.good = info.good || good
                if good, trim, let gestureAt, let started {
                    let end = gestureAt.timeIntervalSince(started) - self.settings.trimOffset
                    if end > 0.5 && end < result.duration { info.trimEnd = end }
                }
                self.store.update(info)
                // Send the finished file to the Mac straight away, unless the next take has
                // already started (then it waits for that one to stop, if sending while
                // filming is off).
                self.link.send(.takeInfo(info))
                if result.bytes > 0 && self.link.isConnected && !self.uploadGate.paused && !self.filmingGate.paused {
                    // The Mac already has most of it from while filming: send the rest, going
                    // back a little in case the end of the file changed as it was finished.
                    self.upload(info.id, from: self.resumePoint(sent))
                }
                self.resumeWaitingTransfers(except: info.id)
                if !result.ok {
                    self.showToast("\(take.displayName) didn't record properly", color: .red)
                } else if result.audioBuffers == 0 {
                    self.showToast("⚠️ \(take.displayName) has no sound — check the mic", color: .yellow)
                }
                finished?()
            }
        }
    }

    func markLastGood() {
        guard let id = lastTakeID ?? store.lastTake?.id, let take = store.take(id) else { return }
        setGood(id, true)
        flash(.green)
        showToast("\(gesture(for: .keep).emoji) \(take.info.displayName) kept", color: .green)
    }

    /// `fromMac`: the Mac set it (Message.takeGood). It already knows, so the take only goes
    /// back to it when something else changed with it (the cut point cleared).
    func setGood(_ id: UUID, _ good: Bool, fromMac: Bool = false) {
        guard var info = store.take(id)?.info else { return }
        if fromMac && info.good == good { return }
        let oldTrim = info.trimEnd
        info.good = good
        if !good { info.trimEnd = nil }
        store.update(info)
        if info.finished && (!fromMac || info.trimEnd != oldTrim) {
            if link.isConnected {
                link.send(.takeInfo(info))
            } else if store.take(id)?.synced == true {
                // The Mac isn't there to hear it, and a take it already has isn't announced
                // again when it connects: remembered, and sent then.
                marksToSend.insert(id)
                saveMarksToSend()
            }
        }
    }

    /// Takes already on the Mac whose keep mark changed while it wasn't connected.
    private lazy var marksToSend: Set<UUID> = Set((UserDefaults.standard.stringArray(forKey: "marksToSend") ?? [])
        .compactMap { UUID(uuidString: $0) })

    private func saveMarksToSend() {
        UserDefaults.standard.set(marksToSend.map(\.uuidString), forKey: "marksToSend")
    }

    func flipCamera() {
        guard phase == .idle else { return }
        settings.frontCamera.toggle()
    }

    func resumeCamera() {
        camera.resume()
    }

    func retryTransfers() {
        heldUploads.removeAll()
        UserDefaults.standard.removeObject(forKey: "uploadCrashes")
        if heatLevel >= 2 { showToast("Transfers start once the iPhone cools down", color: .orange) }
        didConnect()
    }

    func deleteTake(_ id: UUID) {
        // Not the take being filmed: its file is still being written.
        guard store.take(id)?.info.finished == true else { return }
        store.remove(id)
    }

    // MARK: - Private

    private func wire() {
        gestures.tuning = settings.tuning
        gestures.disabled = Set(settings.disabledGestures.compactMap(HandGesture.init(rawValue:)))
        faceWarningOn = settings.warnSidewaysFace
        gestures.detectShowing = settings.focusOnShownObjects
        gestures.debug = settings.gestureDebug
        applyGestureMode()
        gestures.onHandInZone = { [weak self] inZone in
            guard let hand = self?.hand, hand.inZone != inZone else { return }
            hand.inZone = inZone
        }
        gestures.onDebug = { [weak self] text in
            guard let self, self.settings.gestureDebug, self.gestureDebugText != text else { return }
            self.gestureDebugText = text
        }
        gestures.onShowing = { [weak self] point in self?.showingChanged(point) }
        camera.onFaces = { [weak self] objects in self?.updateFaces(objects) }
        camera.onFocusAdjusting = { [weak self] adjusting in
            // Only colours the focus box, which isn't drawn during a take.
            guard let self, self.phase != .recording else { return }
            if self.focus.adjusting != adjusting { self.focus.adjusting = adjusting }
        }
        gestures.enabled = settings.gesturesEnabled
        gestures.onProgress = { [weak self] progress in
            guard let hand = self?.hand, hand.progress != progress else { return }
            hand.progress = progress
        }
        gestures.onGesture = { [weak self] gesture, seenAt in
            self?.handleGesture(gesture, seenAt: seenAt)
        }
        camera.onNotice = { [weak self] notice in
            self?.cameraNotice = notice
        }
        camera.onPressure = { [weak self] level in
            guard let self else { return }
            self.pressureLevel = level
            self.heatChanged()
        }
        camera.frameHandler = { [weak self] sampleBuffer, orientation in
            self?.processFrame(sampleBuffer, orientation: orientation)
        }
        camera.dropHandler = { [weak self] count in
            DispatchQueue.main.async { self?.framesLost(count) }
        }
        link.onMessage = { [weak self] message, payload in
            self?.handle(message, payload)
        }
        link.onConnected = { [weak self] in
            // A newly connected Mac says what it wants: until then the phone's own live view.
            self?.macLiveViewFPS = -1
            self?._macViewOn.value = true
            self?.didConnect()
            // A Mac that doesn't say which version it is within a few seconds is an old one.
            self?.macRevision = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                guard let self, self.macRevision == nil, self.link.hasReadyPeer else { return }
                self.versionNotice = AppVersion.mismatch(other: 0, otherName: "The Mac", thisName: "this iPhone")
            }
        }
        checkForUpdate()
        updateTimer = Timer.scheduledTimer(withTimeInterval: 4 * 3600, repeats: true) { [weak self] _ in self?.checkForUpdate() }
    }

    private func requestAccess(_ done: @escaping (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .video) { video in
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                DispatchQueue.main.async { done(video) }
            }
        }
    }

    private func configureCamera() {
        pushExposure()
        camera.configure(front: settings.frontCamera, uhd: settings.uhd, fps: settings.fps, hdr: settings.hdr) { [weak self] device, mode in
            guard let self else { return }
            self.cameraReady = true
            self.activeMode = mode
            self.meter.updateRoute() // the audio session is set up now
            if self.settings.hdr, mode?.hdr != true {
                self.showToast("This camera can\u{2019}t film HDR at this setting \u{2014} filming standard", color: .yellow)
            }
            if let mode, mode.fps < self.settings.fps || (self.settings.uhd && mode.width < 3840) {
                self.showToast("This camera can do \(mode.label) at most", color: .yellow)
            }
            self.setUpRotation(device)
        }
    }

    private func setUpRotation(_ device: AVCaptureDevice?) {
        rotationObservers.removeAll()
        guard let device else { return }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        rotationCoordinator = coordinator
        applyPreviewAngle(coordinator.videoRotationAngleForHorizonLevelPreview)
        updateCaptureAngle(coordinator.videoRotationAngleForHorizonLevelCapture)
        rotationObservers = [
            coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { [weak self] coordinator, _ in
                let angle = coordinator.videoRotationAngleForHorizonLevelPreview
                DispatchQueue.main.async { self?.applyPreviewAngle(angle) }
            },
            coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.new]) { [weak self] coordinator, _ in
                let angle = coordinator.videoRotationAngleForHorizonLevelCapture
                DispatchQueue.main.async { self?.updateCaptureAngle(angle) }
            },
        ]
    }

    private func applyPreviewAngle(_ angle: CGFloat) {
        guard let connection = previewLayer?.connection else { return }
        // Front camera: mirrored like a mirror, or as recorded (Settings → Video).
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = previewIsMirrored
        }
        if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
    }

    // MARK: Screen orientation

    /// Which way up the phone is being held, from its motion sensor. iOS's own rotation is
    /// skipped when the phone leans forward or back (as it does on a tripod), so the app turns
    /// the screen itself.
    private let turnSensor = PhoneMotion.shared
    private var screenWrongSince: Date?
    private var lastTurnRetry = Date.distantPast
    private var heldAgainstLockSince: Date?
    /// The screen isn't turned the way the phone is held (and what tapping the notice does).
    @Published private(set) var turnNotice: String?
    private var heldAs: UIInterfaceOrientationMask?
    private var lastPull: (x: Double, y: Double, z: Double) = (0, 0, 0)

    private func startFollowingPhoneTurns() {
        guard turnSensor.isAccelerometerAvailable, !turnSensor.isAccelerometerActive else { return }
        turnSensor.accelerometerUpdateInterval = 0.2
        turnSensor.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let self, let a = data?.acceleration else { return }
            // The phone was moved or tilted: check her face again.
            let moved = abs(a.x - self.lastPull.x) + abs(a.y - self.lastPull.y) + abs(a.z - self.lastPull.z)
            if moved > 0.35 {
                self.lastPull = (a.x, a.y, a.z)
                self.lookAtFaceNow()
            }
            // Lying nearly flat: keep whatever it was.
            guard abs(a.z) < 0.92 else { return }
            let x = abs(a.x), y = abs(a.y)
            var held: UIInterfaceOrientationMask?
            // Clearly one way or the other (in between, keep the last one so it doesn't flicker).
            if y > x * 1.7, a.y < 0 { held = .portrait }
            else if x > y * 1.7 { held = a.x < 0 ? .landscapeRight : .landscapeLeft }
            if let held, held != self.heldAs {
                self.heldAs = held
                self.applyScreenOrientation()
            }
            self.checkScreenTurned()
        }
    }

    /// Makes sure the screen really did turn: asks again every second until it has, and says
    /// so if it still hasn't. Also points out when the shape is locked the other way.
    private func checkScreenTurned() {
        guard phase != .recording, let held = heldAs else {
            if turnNotice != nil { turnNotice = nil }
            screenWrongSince = nil
            heldAgainstLockSince = nil
            return
        }
        let now = Date()
        // Locked to a shape, and the phone has been held the other way for a while.
        let heldLandscape = held != .portrait
        let againstLock = (orientationMode == .portrait && heldLandscape) || (orientationMode == .landscape && !heldLandscape)
        if againstLock {
            if heldAgainstLockSince == nil { heldAgainstLockSince = now }
        } else {
            heldAgainstLockSince = nil
        }
        // The screen hasn't followed: ask iOS again.
        if OrientationLock.screenMatches {
            screenWrongSince = nil
        } else {
            if screenWrongSince == nil { screenWrongSince = now }
            if now.timeIntervalSince(lastTurnRetry) > 1 {
                lastTurnRetry = now
                applyScreenOrientation()
            }
        }
        var notice: String?
        if let since = heldAgainstLockSince, now.timeIntervalSince(since) > 2.5 {
            notice = "Locked to \(orientationMode.label). Tap to follow the phone."
        } else if let since = screenWrongSince, now.timeIntervalSince(since) > 3 {
            notice = "The screen didn\u{2019}t turn\(OrientationLock.lastError.map { " (\($0))" } ?? ""). Tap to try again."
        }
        if notice != turnNotice { turnNotice = notice }
    }

    /// Tapping the notice: follow the phone, and turn the screen now.
    func fixScreenTurn() {
        if orientationMode != .auto { orientationMode = .auto }
        OrientationLock.lastError = nil
        applyScreenOrientation()
        updateCaptureAngle(rawCaptureAngle)
    }

    /// Turns the screen to match the phone (Follow phone), or to the locked shape.
    private func applyScreenOrientation() {
        // Never turn the screen in the middle of a take.
        guard phase != .recording else { return }
        let mask: UIInterfaceOrientationMask
        switch orientationMode {
        case .auto:
            mask = heldAs ?? .allButUpsideDown
        case .portrait:
            mask = .portrait
        case .landscape:
            mask = (heldAs == .landscapeLeft || heldAs == .landscapeRight) ? heldAs! : .landscape
        }
        OrientationLock.apply(mask)
    }

    func cycleOrientation() {
        guard phase == .idle else { return }
        let all = OrientationMode.allCases
        let next = all[(all.firstIndex(of: orientationMode)! + 1) % all.count]
        orientationMode = next
        showToast(next.label, color: .white)
    }

    private func updateCaptureAngle(_ raw: CGFloat) {
        rawCaptureAngle = raw
        // The orientation is fixed for the length of a take.
        guard phase != .recording else { return }
        let angle: CGFloat
        switch orientationMode {
        case .auto:
            angle = raw
        case .portrait:
            angle = (raw == 90 || raw == 270) ? raw : 90
        case .landscape:
            angle = (raw == 0 || raw == 180) ? raw : 0
        }
        captureAngle = angle
        recordsLandscape = angle == 0 || angle == 180
        camera.setRotation(angle)
    }

    private func settingsChanged(from old: CaptureSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: "settings")
        }
        if settings.notes != old.notes { notesEdited() }
        gestures.tuning = settings.tuning
        gestures.disabled = Set(settings.disabledGestures.compactMap(HandGesture.init(rawValue:)))
        faceWarningOn = settings.warnSidewaysFace
        gestures.detectShowing = settings.focusOnShownObjects
        gestures.debug = settings.gestureDebug
        applyGestureMode()
        if !settings.gestureDebug { gestureDebugText = nil }
        gestures.enabled = settings.gesturesEnabled
        if !settings.gesturesEnabled, hand.progress != nil { hand.progress = nil }
        previewEnabled = settings.sendPreview
        meter.visible = settings.showVUMeter
        if old.hidePreviewWhileFilming != settings.hidePreviewWhileFilming { updateScreenPreview() }
        if old.showLevel != settings.showLevel {
            // The level line is off during takes either way (it starts again after).
            if !settings.showLevel || phase == .recording { level.stop() } else { level.start() }
        }
        if old.sendWhileFilming != settings.sendWhileFilming, phase == .recording, let take = currentTake {
            // Changed mid-take: send this take now, or hold everything until it stops.
            filmingGate.paused = !settings.sendWhileFilming
            if settings.sendWhileFilming {
                startLiveSend(take.id, from: pausedLiveSent)
                resumeWaitingTransfers(except: take.id)
            } else {
                pausedLiveSent = max(pausedLiveSent, stopLiveSend())
            }
        }
        if old.mirrorPreview != settings.mirrorPreview || old.frontCamera != settings.frontCamera {
            applyPreviewAngle(rotationCoordinator?.videoRotationAngleForHorizonLevelPreview ?? 90)
        }
        if old.exposureBias != settings.exposureBias || old.protectHighlights != settings.protectHighlights
            || old.autoHighlights != settings.autoHighlights {
            if !settings.autoHighlights { autoTrim = 0 }
            pushExposure()
        }
        if old.whiteFromWhitest && !settings.whiteFromWhitest { camera.automaticWhiteBalance() }
        if cameraReady && (old.frontCamera != settings.frontCamera || old.uhd != settings.uhd || old.fps != settings.fps || old.hdr != settings.hdr) {
            configureCamera()
        }
    }

    private func tick() {
        guard case let .countdown(n) = phase else {
            countdownTimer?.invalidate()
            countdownTimer = nil
            return
        }
        if n <= 1 {
            countdownTimer?.invalidate()
            countdownTimer = nil
            if let lead = leadIn, !lead.ready {
                // The file isn't taking frames yet: the take starts the moment it is.
                beginWhenReady = true
            } else {
                beginRecording()
            }
        } else {
            phase = .countdown(n - 1)
            beep()
        }
    }

    private func beginRecording() {
        droppedTakeNumber = nextNumber
        takeHeatPeak = heatLevel
        takeDropsSoFar = 0
        dropAlert = nil
        let lead = leadIn
        leadIn = nil
        var info = TakeInfo(id: lead?.id ?? UUID(), number: nextNumber, session: sessionName, createdAt: Date(),
                            finished: false, totalBytes: 0, duration: 0, good: false, trimEnd: nil,
                            segment: segment, segmentTake: segmentTake)
        // The gesture box in the recorded (unmirrored) picture, for placing titles in the edit.
        let boxX = previewIsMirrored ? 1 - settings.zoneX - settings.zoneW : settings.zoneX
        info.zone = [boxX, settings.zoneY, settings.zoneW, settings.zoneH]
        if let productArea {
            info.productZone = [productArea.minX, productArea.minY, productArea.width, productArea.height].map { Double($0) }
        }
        currentTake = info
        currentNumber = info.number
        nextNumber += 1
        store.add(info)
        link.send(.takeInfo(info))

        filmingGate.paused = !settings.sendWhileFilming
        pausedLiveSent = 0
        if lead == nil {
            // Only if the file wasn't started for this take (it always is now): start it here.
            let (angle, config) = takeConfig()
            camera.setRotation(angle)
            camera.startTake(fileURL: store.fileURL(for: info.id), config: config)
        }
        startLiveSend(info.id)
        // Less for the phone to do while filming: live view at 5 a second, no level line,
        // and the sound meter 4 times a second.
        liveViewDuringTake.value = true
        // During a take the phone does no face work of its own: no sideways-face check and no
        // face box. Face-following focus is the camera's own and keeps running.
        takeRunning.value = true
        camera.setFaceReports(false)
        focus.clear()
        // Checks that cleared before the take don't run during it: no level line or motion
        // reading, no phone-turn reading (caught up when the take stops), and the sound meter
        // only until the no-sound check is done.
        level.stop()
        turnSensor.stopAccelerometerUpdates()
        startMeter(every: 0.25)
        // When the file started: times into the take (her stop sign, the Mac's voice
        // commands) are counted from the file's first frame.
        recordingStart = lead?.at ?? Date()
        countEndedAt = Date()
        meter.resetSilenceTimer()
        soundCheckFrom = meter.lastSoundAt
        soundCheckDone = false
        soundCheckFailed = false
        phase = .recording
        flash(.red)
    }

    // MARK: Updates

    func checkForUpdate() {
        guard AppVersion.revision > 0 else { return }
        Task { [weak self] in
            guard let latest = await AppVersion.latestRevision() else { return }
            await MainActor.run { self?.updateAvailable = latest > AppVersion.revision }
        }
    }

    func openTestFlight() {
        UIApplication.shared.open(AppVersion.testFlightURL)
    }

    // MARK: White balance and blown-out highlights

    /// The next tap on the picture marks the white reference.
    @Published var pickingWhiteSpot = false
    /// Where the marked white spot is on screen.
    @Published private(set) var whiteSpotOnScreen: CGPoint?
    /// Why the marked spot isn't being used right now, if it isn't.
    @Published private(set) var whiteSpotProblem: String?

    func clearWhiteSpot() {
        settings.whiteSpot = []
        whiteSpotProblem = nil
        refreshAutoFocusTarget()
    }

    /// How much the app has turned the brightness down by itself (stops, 0 or below).
    @Published private(set) var autoTrim = 0.0
    private let pictureQueue = DispatchQueue(label: "autokam.picture", qos: .utility)
    private var lastPictureCheck = 0.0
    private let _pictureBusy = Guarded(false)
    private var pictureBusy: Bool {
        get { _pictureBusy.value }
        set { _pictureBusy.value = newValue }
    }

    private func pushExposure() {
        camera.setExposure(bias: Float(settings.exposureBias + autoTrim), protectHighlights: settings.protectHighlights)
    }

    /// Every 2 seconds, makes a small copy of the picture and has it read for: how much of it is
    /// blown out to white; the colour of the whitest thing; her marked white spot; and the two
    /// flags. A connected Mac does the reading (PictureCheck) and sends back what it found; with
    /// no Mac, or one that doesn't answer, the phone reads it itself.
    private func checkPicture(_ pixelBuffer: CVPixelBuffer) {
        let now = CACurrentMediaTime()
        guard now - lastPictureCheck > 2, !pictureBusy else { return }
        lastPictureCheck = now
        pictureBusy = true
        let marked = whiteSpotForCheck
        let lookForFlags = flagsForCheck
        // With pictures to the Mac off, the phone reads its own small copy and sends nothing.
        let toMac = link.hasReadyPeer && picturesToMac && macPicture.ask()
        let phoneLink = link
        pictureQueue.async { [weak self] in
            guard let self else { return }
            let w = PictureCheck.width, h = PictureCheck.height
            // An ordinary 8-bit copy, row 0 at the top like the camera's own frames.
            var small: CVPixelBuffer?
            let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary
            guard CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, attributes, &small) == kCVReturnSuccess, let small else {
                DispatchQueue.main.async { self.pictureBusy = false }
                return
            }
            let image = CIImage(cvPixelBuffer: pixelBuffer)
            let scaled = image.transformed(by: CGAffineTransform(scaleX: CGFloat(w) / max(image.extent.width, 1),
                                                                 y: CGFloat(h) / max(image.extent.height, 1)))
            self.visionContext.render(scaled, to: small, bounds: CGRect(x: 0, y: 0, width: w, height: h),
                                      colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            var bgra = Data(count: w * h * 4)
            CVPixelBufferLockBaseAddress(small, .readOnly)
            if let base = CVPixelBufferGetBaseAddress(small) {
                let rowBytes = CVPixelBufferGetBytesPerRow(small)
                bgra.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
                    for y in 0 ..< h {
                        memcpy(out.baseAddress! + y * w * 4, base + y * rowBytes, w * 4)
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(small, .readOnly)

            if toMac {
                phoneLink.send(.pictureSample(width: w, height: h, marked: marked.map { [$0.x, $0.y] }, flags: lookForFlags),
                               payload: bgra)
                DispatchQueue.main.async { self.pictureBusy = false }
                return
            }
            let result = PictureCheck.read(bgra: bgra, width: w, height: h, marked: marked, lookForFlags: lookForFlags)
            DispatchQueue.main.async {
                self.pictureBusy = false
                if let result { self.pictureChecked(result) }
            }
        }
    }

    /// Picture copies sent to the Mac since it last answered; at 3 the phone reads them itself
    /// (a Mac with an older AutoKam doesn't answer). Read on the camera queue.
    private let macPicture = MacAnswers()

    /// Her marked spot and whether to look for the flags, readable from the camera queue.
    private var whiteSpotForCheck: (x: Double, y: Double)?
    private var flagsForCheck = true

    /// Where the ace flag's grey stripe is (camera coordinates), once it's been seen twice in
    /// the same place.
    private var flagSpot: CGPoint?
    private var lastFlagAt: CGPoint?
    private var flagStreak = 0
    private var flagMisses = 0
    /// The rainbow flag is in view (so its colours can be saved or compared).
    @Published private(set) var rainbowInView = false
    private var rainbowNow: [Double]?
    private var driftStreak = 0
    /// The colour has drifted from the look she saved.
    @Published private(set) var colourNotice: String?

    /// What the white balance is working from right now.
    @Published private(set) var whiteSource = "the camera"

    func saveColourReference() {
        guard let rainbowNow else { return }
        settings.rainbowReference = rainbowNow
        colourNotice = nil
        driftStreak = 0
        showToast("Saved this colour as your reference look", color: .white)
    }

    private func pictureChecked(_ reading: PictureReading) {
        whiteSpotForCheck = settings.whiteFromWhitest && settings.whiteSpot.count == 2
            ? (settings.whiteSpot[0], settings.whiteSpot[1]) : nil
        flagsForCheck = settings.useFlags
        if reading.spotProblem != whiteSpotProblem { whiteSpotProblem = reading.spotProblem }

        // Blown-out highlights: turn the brightness down a step at a time; bring it back (only
        // between takes, so a take never brightens midway) once the highlights are well clear.
        if settings.autoHighlights {
            var trim = autoTrim
            if reading.blownShare > 0.01 {
                trim -= 0.1
            } else if reading.blownShare < 0.002, reading.brightest < 215, phase != .recording {
                trim += 0.05
            }
            trim = min(0, max(-1.5, (trim * 100).rounded() / 100))
            if trim != autoTrim {
                autoTrim = trim
                pushExposure()
            }
        }

        // The ace flag counts once it's been found twice running in the same place, and is
        // forgotten after a few seconds out of view.
        if let at = reading.flagAt, settings.useFlags {
            if let last = lastFlagAt, abs(last.x - at.x) < 0.06, abs(last.y - at.y) < 0.06 { flagStreak += 1 } else { flagStreak = 1 }
            lastFlagAt = at
            flagMisses = 0
            if flagStreak >= 2 { flagSpot = at }
        } else {
            flagMisses += 1
            flagStreak = 0
            if flagMisses >= 5 || !settings.useFlags { flagSpot = nil; lastFlagAt = nil }
        }

        // The rainbow flag: compare its colours with the look she saved.
        rainbowNow = settings.useFlags ? reading.rainbow : nil
        if rainbowInView != (rainbowNow != nil) { rainbowInView = rainbowNow != nil }
        var notice = colourNotice
        if let now = rainbowNow, settings.rainbowReference.count == now.count, !now.isEmpty {
            let reference = settings.rainbowReference
            var difference = 0.0, warmer = 0.0
            for i in stride(from: 0, to: now.count, by: 3) {
                difference += abs(now[i] - reference[i]) + abs(now[i + 1] - reference[i + 1]) + abs(now[i + 2] - reference[i + 2])
                warmer += (now[i] - reference[i]) - (now[i + 2] - reference[i + 2])
            }
            difference /= Double(now.count)
            if difference > 0.03 { driftStreak += 1 } else { driftStreak = 0; notice = nil }
            if driftStreak >= 5 {
                notice = "Colour looks \(warmer > 0 ? "warmer" : "cooler") than your saved look \u{2014} check your lights"
            }
        } else if settings.rainbowReference.isEmpty {
            notice = nil
        }
        if notice != colourNotice { colourNotice = notice }

        // White balance, from the best reference there is: her marked spot, then the ace flag,
        // then the whitest thing in view. Never during a take (colour shouldn't drift mid-take).
        var reference: FlagFinder.RGB?
        var trusted = true
        var source = "the camera"
        if settings.whiteFromWhitest {
            if whiteSpotForCheck != nil {
                reference = reading.spot
                source = "your white spot"
            } else if flagSpot != nil, flagStreak >= 2, let flag = reading.flag {
                reference = flag
                source = "the ace flag"
            } else if flagSpot != nil {
                source = "the ace flag" // seen a moment ago: hold, don't jump to something else
            } else {
                reference = reading.whitest
                trusted = false
                source = "the whitest thing in view"
            }
        }
        if source != whiteSource { whiteSource = source }
        guard phase != .recording, let white = reference, white.r > 0, white.g > 0, white.b > 0 else { return }
        let red = white.g / white.r, blue = white.g / white.b
        // A marked spot or the flag is trusted further than something the app picked itself.
        let limit = trusted ? 1.67 : 1.43
        guard red > 1 / limit, red < limit, blue > 1 / limit, blue < limit else { return }
        guard abs(red - 1) > 0.02 || abs(blue - 1) > 0.02 else { return }
        // Go half way each second, so it settles smoothly.
        camera.adjustWhiteBalance(redScale: Float(red.squareRoot()), blueScale: Float(blue.squareRoot()))
    }

    // MARK: Frames for hand and face reading

    private let visionContext = GPU.context
    /// Smaller copies of 8-bit frames for hand and face reading (camera queue only).
    private let visionScaler = FrameScaler(longest: 1280)

    /// A copy about 1280 px across: for ordinary 8-bit video, scaled by VideoToolbox in the
    /// same format; for HDR, an 8-bit copy drawn on the GPU. Only asked for when hand or face
    /// reading will use it.
    /// Just the `crop` part of the upright picture (Vision coordinates, origin bottom-left), at
    /// most 640 pixels on its longest side, upright, and the whole picture's width over height.
    private func handCrop(_ pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation,
                          crop: CGRect) -> (buffer: CVPixelBuffer, aspect: CGFloat)? {
        let upright = CIImage(cvPixelBuffer: pixelBuffer).oriented(orientation)
        let whole = upright.extent
        guard whole.width > 0, whole.height > 0 else { return nil }
        let part = CGRect(x: whole.minX + crop.minX * whole.width, y: whole.minY + crop.minY * whole.height,
                          width: crop.width * whole.width, height: crop.height * whole.height).integral
        let scale = min(1, 640 / max(part.width, part.height, 1))
        let outW = max(2, Int(part.width * scale)), outH = max(2, Int(part.height * scale))
        var out: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary
        guard CVPixelBufferCreate(nil, outW, outH, kCVPixelFormatType_32BGRA, attributes, &out) == kCVReturnSuccess,
              let out else { return nil }
        let image = upright.cropped(to: part)
            .transformed(by: CGAffineTransform(translationX: -part.minX, y: -part.minY))
            .transformed(by: CGAffineTransform(scaleX: CGFloat(outW) / part.width, y: CGFloat(outH) / part.height))
        visionContext.render(image, to: out, bounds: CGRect(x: 0, y: 0, width: outW, height: outH),
                             colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return (out, whole.width / whole.height)
    }

    private func visionBuffer(_ pixelBuffer: CVPixelBuffer) -> CVPixelBuffer? {
        let format = CVPixelBufferGetPixelFormatType(pixelBuffer)
        if format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange {
            return visionScaler.scaled(pixelBuffer)
        }
        let width = CVPixelBufferGetWidth(pixelBuffer), height = CVPixelBufferGetHeight(pixelBuffer)
        let scale = min(1, 1280 / CGFloat(max(width, 1)))
        let outW = max(2, Int(CGFloat(width) * scale)), outH = max(2, Int(CGFloat(height) * scale))
        var out: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary
        guard CVPixelBufferCreate(nil, outW, outH, kCVPixelFormatType_32BGRA, attributes, &out) == kCVReturnSuccess,
              let out else { return nil }
        let image = CIImage(cvPixelBuffer: pixelBuffer).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        visionContext.render(image, to: out, bounds: CGRect(x: 0, y: 0, width: outW, height: outH),
                             colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return out
    }

    // MARK: Sideways face

    private let faceQueue = DispatchQueue(label: "autokam.face", qos: .utility)
    /// When the Mac last said how her face sits (it looks every second while it gets the live view).
    private var lastMacFace = 0.0
    private var lastFaceCheck = 0.0
    private let _faceBusy = Guarded(false)
    private var faceBusy: Bool {
        get { _faceBusy.value }
        set { _faceBusy.value = newValue }
    }
    private var sidewaysCount = 0
    private var uprightCount = 0

    /// Until this time, look every half second (to confirm or clear quickly).
    private var faceLookCloselyUntil = 0.0

    /// The phone moved or the shape changed: look at her face again now.
    private func lookAtFaceNow() {
        faceLookCloselyUntil = CACurrentMediaTime() + 3
    }

    /// Between takes, every 10 seconds, looks at how her face sits in the picture as it's recorded. When the
    /// phone is turned or moved, the shape changes, or a look finds her face on its side, it
    /// looks a few more times straight away to confirm, then says so.
    /// Whether a face look is due (only while the sideways warning is on).
    private func faceCheckDue() -> Bool {
        guard faceWarningOn, !faceBusy, !takeRunning.value else { return false }
        let now = CACurrentMediaTime()
        // The Mac reads her face from the live view while it's connected.
        if now - lastMacFace < 15 { return false }
        return now - lastFaceCheck > (now < faceLookCloselyUntil ? 0.5 : 10)
    }

    /// Mirror of the setting, read on the camera queue.
    private var faceWarningOn = true
    private let faceRequest: VNDetectFaceRectanglesRequest = {
        let request = VNDetectFaceRectanglesRequest()
        GPU.preferNeuralEngine(request)
        return request
    }()

    private func checkFace(_ pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) {
        guard faceCheckDue() else { return }
        lastFaceCheck = CACurrentMediaTime()
        faceBusy = true
        let request = faceRequest
        faceQueue.async { [weak self] in
            try? VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation, options: [:]).perform([request])
            // The biggest face is hers.
            let face = (request.results ?? []).max { $0.boundingBox.width < $1.boundingBox.width }
            var sideways: Bool?
            if let face, face.confidence > 0.5, let roll = face.roll?.doubleValue {
                let degrees = abs(roll * 180 / .pi)
                sideways = degrees > 55 && degrees < 125
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.faceBusy = false
                self.faceChecked(sideways: sideways)
            }
        }
    }

    private func faceChecked(sideways: Bool?) {
        guard settings.warnSidewaysFace else {
            if sidewaysNotice != nil { sidewaysNotice = nil }
            return
        }
        if sideways == true {
            // Confirm with a few quick looks before saying anything.
            if sidewaysCount == 0 { lookAtFaceNow() }
            sidewaysCount += 1
            uprightCount = 0
        } else {
            uprightCount += 1
            if sideways == false { sidewaysCount = 0 }
        }
        if sidewaysCount >= 3 {
            let shape = recordsLandscape ? "Landscape 16:9" : "Portrait 9:16"
            let fix = phase == .recording ? "This take will be sideways."
                : orientationMode == .auto ? "Turn the phone upright for you."
                : "Turn the phone, or change the shape."
            let text = "Your face is sideways \u{2014} filming \(shape). \(fix)"
            if sidewaysNotice != text { sidewaysNotice = text }
        } else if sidewaysNotice != nil, uprightCount >= 2, sideways == false || uprightCount >= 6 {
            sidewaysNotice = nil
        }
    }

    private func processFrame(_ sampleBuffer: CMSampleBuffer, orientation: CGImagePropertyOrientation) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        // Hand and face reading get an ordinary 8-bit picture (HDR frames are 10-bit). With
        // nothing due, no copy is made.
        var wantsHands = gestures.wantsFrame()
        let wantsFace = faceCheckDue()
        // Hands are read only inside the gesture box (and the product box, when that's looked
        // at too): just that part of the picture is copied for Vision.
        if wantsHands, let crop = gestures.cropArea, let part = handCrop(pixelBuffer, orientation: orientation, crop: crop) {
            gestures.process(part.buffer, orientation: .up, crop: crop, wholeAspect: part.aspect)
            wantsHands = false
        }
        if wantsHands || wantsFace, let seeing = visionBuffer(pixelBuffer) {
            if wantsHands { gestures.process(seeing, orientation: orientation) }
            if wantsFace { checkFace(seeing, orientation: orientation) }
        }
        // The picture check (highlights, white spot, flags, colour) is done before the take;
        // it doesn't run during one.
        if !takeRunning.value { checkPicture(pixelBuffer) }
        // Live view only while the Mac has a use for it (its window is on screen, or it's
        // looking for products); a hidden window gets nothing, so nothing is encoded or sent.
        let macCap = macLiveViewFPS
        if picturesToMac && macCap != 0 && link.hasReadyPeer {
            let link = self.link
            var fps = previewFPS
            if macCap > 0 { fps = min(fps, macCap) }
            // During a take the live view is only for watching: 5 a second is plenty.
            if liveViewDuringTake.value { fps = min(fps, 5) }
            previewEncoder.encode(pixelBuffer, orientation: orientation, mirrored: previewMirrored,
                                  fps: fps, size: previewSize) { jpeg in
                link.sendPreview(jpeg)
            }
        }
    }

    // MARK: Which hand shape does what

    func gesture(for action: GestureAction) -> HandGesture {
        settings.gestureMap[action.rawValue].flatMap(HandGesture.init(rawValue:)) ?? action.standardGesture
    }

    func action(for gesture: HandGesture) -> GestureAction {
        GestureAction.allCases.first { self.gesture(for: $0) == gesture } ?? .start
    }

    /// Gives `action` this hand shape; the action that had it takes the one this had.
    func assign(_ gesture: HandGesture, to action: GestureAction) {
        let previous = self.gesture(for: action)
        guard previous != gesture else { return }
        let other = self.action(for: gesture)
        var map = Dictionary(uniqueKeysWithValues: GestureAction.allCases.map { ($0.rawValue, self.gesture(for: $0).rawValue) })
        map[action.rawValue] = gesture.rawValue
        map[other.rawValue] = previous.rawValue
        settings.gestureMap = map
    }

    func resetGestures() { settings.gestureMap = [:] }

    var gesturesAreStandard: Bool { GestureAction.allCases.allSatisfy { gesture(for: $0) == $0.standardGesture } }

    /// She's watching a take on the phone: a hand in front of the camera does nothing then.
    @Published var watchingTake = false

    /// "Cam next", "cam restart", "cam stop", heard on the Mac: the same as the hand sign.
    private func voiceCommand(_ command: String, take: UUID?, at: Double) {
        let action: GestureAction
        switch command {
        case "next": action = .cut
        case "restart": action = .start
        case "stop": action = .keep
        default: return
        }
        var seenAt = Date()
        if let take {
            // Said during a take: only counts if that take is still going.
            guard phase == .recording, currentTake?.id == take, let start = recordingStart else { return }
            seenAt = start.addingTimeInterval(at)
        } else if phase == .recording {
            return
        }
        handleGesture(gesture(for: action), seenAt: seenAt)
    }

    private func handleGesture(_ gesture: HandGesture, seenAt: Date) {
        if watchingTake && phase != .recording { return }
        // Right after a take starts her hand may still be coming down from the last gesture;
        // don't let that end the new take.
        if phase == .recording, let start = countEndedAt, Date().timeIntervalSince(start) < settings.lockoutSeconds { return }
        let action: String
        switch self.action(for: gesture) {
        case .start:
            switch phase {
            case .idle: action = "Start"; startTake()
            case .recording: action = "Retake"; retake(byHand: true)
            case .countdown: action = "Already counting in"
            }
        case .cut:
            switch phase {
            case .countdown: action = "Already counting in"
            case .recording:
                cut(gestureAt: seenAt, byHand: true)
                action = settings.peaceWaits ? "Kept → Part \(segment), waiting" : "Kept → Part \(segment)"
            case .idle:
                cut(byHand: true)
                action = settings.peaceWaits ? "Part \(segment), waiting" : "Part \(segment)"
            }
        case .keep:
            switch phase {
            case .recording: action = "Kept"; stopTake(good: true, gestureAt: seenAt)
            case .idle: action = "Kept last take"; markLastGood()
            case .countdown: action = "Cancelled"; cancelCountdown()
            }
        }
        showRecognized(gesture, action: action)
    }

    private func showRecognized(_ gesture: HandGesture, action: String) {
        // Heard and seen the instant it registers, so she can drop her hand.
        if settings.confirmBeep { beeper.play(.confirm, volume: settings.beepVolume) }
        flash(.green)
        recognizedWork?.cancel()
        recognized = RecognizedGesture(gesture: gesture, action: action)
        lastGestureForMac = (gesture, Date())
        let work = DispatchWorkItem { [weak self] in self?.recognized = nil }
        recognizedWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }

    private func beep() {
        guard settings.countInBeeps else { return }
        beeper.play(.tick, volume: settings.beepVolume)
    }

    private func handle(_ message: Message, _ payload: Data) {
        switch message {
        case let .session(name, nextTake):
            if name != sessionName {
                sessionName = name
                UserDefaults.standard.set(name, forKey: "sessionName")
                if phase != .recording {
                    nextNumber = max(1, nextTake)
                    setSegment(1)
                } else {
                    // The take being filmed belongs to the session before: the new session's
                    // numbering starts once it stops.
                    sessionStartOwed = nextTake
                }
            } else if nextTake > nextNumber && phase != .recording {
                nextNumber = nextTake
            }
        case let .takeSegment(id, segment, tried):
            // She moved this take on the Mac: the phone's copy follows, and the next try of
            // the part being filmed counts on from every try it now has.
            if var info = store.take(id)?.info, info.segment != segment || info.segmentTake != tried {
                info.segment = segment
                info.segmentTake = tried
                store.update(info)
            }
            if phase != .recording { renumberTries() }
        case let .sessionRenamed(old, new):
            // The same session under a new name: the part, its tries and the take number
            // carry on, and the takes still listed here go by the new name too.
            store.renameSession(old, to: new)
            if sessionName == old {
                sessionName = new
                UserDefaults.standard.set(new, forKey: "sessionName")
            }
        case let .version(revision):
            macRevision = revision
            versionNotice = AppVersion.mismatch(other: revision, otherName: "The Mac", thisName: "this iPhone")
        case let .productGuess(name, confidence):
            // Keep the best answer so far for what she's holding.
            if productBox != nil, confidence >= (productBox?.confidence ?? 0) {
                productBox?.name = name
                productBox?.confidence = confidence
            }
        case .productAt:
            // Products are found on the Mac from the take's file, not live: nothing to draw.
            break
        case .closeUp:
            // No live product finding: the Mac reads the product from the take's file.
            break
        case let .repeatNotice(line):
            showRepeat(line)
        case .voiceCommands, .liveAudioWanted:
            // No separate sound goes to the Mac: it transcribes the take's own file once it
            // arrives. Older Macs still ask; the answer is always no.
            break
        case let .macView(on):
            _macViewOn.value = on
        case let .takeGood(id, good):
            setGood(id, good, fromMac: true)
        case let .voiceAction(command, take, at):
            voiceCommand(command, take: take, at: at)
        case let .pictureReading(reading):
            macPicture.answered()
            pictureChecked(reading)
        case let .face(sideways):
            lastMacFace = CACurrentMediaTime()
            faceChecked(sideways: sideways)
        case let .liveViewWanted(fps):
            macLiveViewFPS = fps.map { max(0, $0) } ?? -1
        case let .notes(text):
            if text != settings.notes {
                notesFromMac = true
                settings.notes = text
                notesFromMac = false
            }
        case let .takeStatus(id, have, saved):
            if saved {
                uploading.remove(id)
                store.markSynced(id, deleteFile: settings.deleteAfterTransfer)
            } else if let take = store.take(id), take.info.finished, !take.fileDeleted,
                      have < take.info.totalBytes, !uploading.contains(id), !heldUploads.contains(id), !uploadGate.paused,
                      !filmingGate.paused {
                upload(id, from: resumePoint(have))
            }
        case let .command(command):
            switch command {
            case .record:
                if phase == .idle { startTake() }
            case .stop:
                if phase == .recording { stopTake(good: false) } else { cancelCountdown() }
            case .retake:
                if phase == .recording { retake() } else if phase == .idle { startTake() }
            case .keep:
                if phase == .recording { stopTake(good: true) } else if phase == .idle { markLastGood() }
            case .markLastGood:
                markLastGood()
            case .cut:
                cut()
            case .back, .playPause, .forward, .partUp, .partDown:
                mediaControl(command)
            case .acknowledge:
                acknowledgeDrops()
            }
        default:
            break
        }
    }

    private func didConnect() {
        guard link.isConnected else { return }
        macPicture.answered() // a newly connected Mac gets the chance to read the picture
        for take in store.takes where !take.synced && take.info.finished && !take.fileDeleted {
            link.send(.takeInfo(take.info))
        }
        // Keep marks changed while the Mac was away, on takes it already has.
        if !marksToSend.isEmpty {
            for id in marksToSend {
                if let take = store.take(id), take.synced { link.send(.takeInfo(take.info)) }
            }
            marksToSend.removeAll()
            saveMarksToSend()
        }
        if let currentTake { link.send(.takeInfo(currentTake)) }
        // A Mac that just connected has no status from this phone yet, even if nothing changed.
        lastSentStatus = nil
        sendStatus()
    }

    private let uploadQueue = DispatchQueue(label: "autokam.upload", qos: .utility)

    // MARK: Sending while filming

    private let live = LiveSend()
    /// How often a finished upload has asked the Mac where to carry on, per take.
    private var statusAsks: [UUID: Int] = [:]
    private var liveTimer: DispatchSourceTimer?

    /// While filming, every 2 seconds, sends the Mac what's been written to the take file since
    /// last time, so the Mac records its own copy as it's made. The phone keeps its file, and
    /// it's only deleted once the Mac has checked the finished movie. Skipped while the phone is
    /// hot (uploads paused) and when turned off in Settings.
    /// `from`: bytes of this take already sent (when it's turned back on partway through).
    private func startLiveSend(_ id: UUID, from: Int64 = 0) {
        stopLiveSend()
        guard settings.sendWhileFilming else { return }
        live.begin(id: id, url: store.fileURL(for: id), from: from)
        let timer = DispatchSource.makeTimerSource(queue: uploadQueue)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        let link = self.link, gate = uploadGate, live = self.live
        timer.setEventHandler {
            guard let current = live.current, link.hasReadyPeer, !gate.paused else { return }
            let (id, url, from) = current
            let size = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value ?? 0
            guard size > from, let handle = try? FileHandle(forReadingFrom: url) else { return }
            defer { try? handle.close() }
            do { try handle.seek(toOffset: UInt64(from)) } catch { return }
            var position = from
            while position < size, live.isCurrent(id), !gate.paused {
                let count = Int(min(Int64(1 << 20), size - position))
                guard let data = autoreleasepool(invoking: { try? handle.read(upToCount: count) }), !data.isEmpty else { break }
                let done = DispatchSemaphore(value: 0)
                var ok = false
                link.sendFileChunk(id: id, offset: position, data: data) { sent in ok = sent; done.signal() }
                if done.wait(timeout: .now() + 20) == .timedOut || !ok { break }
                position += Int64(data.count)
                live.sent(position, for: id)
            }
        }
        liveTimer = timer
        timer.resume()
    }

    /// Stops sending while filming; returns how far it got.
    @discardableResult
    private func stopLiveSend() -> Int64 {
        liveTimer?.cancel()
        liveTimer = nil
        return live.end()
    }

    /// Where to carry on sending a take the Mac has `have` bytes of: a little before that, in
    /// case the end of the file was still changing when those bytes were sent. The Mac takes
    /// bytes it already has and writes over them.
    private func resumePoint(_ have: Int64) -> Int64 {
        guard have > 0 else { return 0 }
        let margin = max(Int64(16 << 20), Int64(bytesPerSecond * 6))
        return max(0, have - margin)
    }

    /// Sends the rest of a finished take from its local file: 1 MB pieces read off the main
    /// thread, with up to four in flight so the network never sits idle. Stops while the
    /// phone is hot; the Mac's next status picks it up where it left off.
    private func upload(_ id: UUID, from offset: Int64) {
        guard !uploading.contains(id), !heldUploads.contains(id), !uploadGate.paused, !filmingGate.paused else { return }
        let url = store.fileURL(for: id)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        uploading.insert(id)
        let link = self.link
        let gate = uploadGate, filming = filmingGate
        uploadQueue.async { [weak self] in
            // Listed as "being sent" only once its turn comes: a take still queued behind
            // another isn't counted as the one that was sending if the app closes.
            DispatchQueue.main.async { self?.markUploading(id, true) }
            defer {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.uploading.remove(id)
                    self.markUploading(id, false)
                    // Not confirmed yet (e.g. the Mac asked for the whole take again while this
                    // was still sending): tell the Mac about the take, and it says where to carry on.
                    if let take = self.store.take(id), !take.synced, take.info.finished, self.link.isConnected,
                       !self.filmingGate.paused, self.statusAsks[id, default: 0] < 3 {
                        self.statusAsks[id, default: 0] += 1
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                            guard let self, let take = self.store.take(id), !take.synced else { return }
                            self.link.send(.takeInfo(take.info))
                        }
                    }
                }
            }
            guard let handle = try? FileHandle(forReadingFrom: url) else { return }
            defer { try? handle.close() }
            // Start at 0 and add the four slots: libdispatch traps if a semaphore is freed while
            // its count is below the value it was created with, which happens with value: 4
            // once the last piece's completion releases it.
            let inFlight = DispatchSemaphore(value: 0)
            for _ in 0 ..< 4 { inFlight.signal() }
            let failedLock = NSLock()
            var failed = false
            var position = offset
            do { try handle.seek(toOffset: UInt64(offset)) } catch { return }
            while true {
                failedLock.lock(); let stop = failed; failedLock.unlock()
                if stop || !link.hasReadyPeer || gate.paused || filming.paused { break }
                guard let data = autoreleasepool(invoking: { try? handle.read(upToCount: 1 << 20) }), !data.isEmpty else { break }
                if inFlight.wait(timeout: .now() + 30) == .timedOut { break }
                link.sendFileChunk(id: id, offset: position, data: data) { ok in
                    if !ok { failedLock.lock(); failed = true; failedLock.unlock() }
                    inFlight.signal()
                }
                position += Int64(data.count)
            }
            // Let the last pieces go out before this take can be picked up again.
            for _ in 0 ..< 4 { _ = inFlight.wait(timeout: .now() + 30) }
        }
    }

    /// After a take stops: takes whose sending waited (or was paused) while filming ask the Mac
    /// where to carry on; its answer starts them. One at a time, after the take just filmed.
    private func resumeWaitingTransfers(except current: UUID) {
        guard link.isConnected, !uploadGate.paused, !filmingGate.paused else { return }
        for take in store.takes where take.id != current && !take.synced && take.info.finished
            && !take.fileDeleted && !uploading.contains(take.id) && !heldUploads.contains(take.id) {
            statusAsks[take.id] = 0
            link.send(.takeInfo(take.info))
        }
    }

    /// How fast filming fills the phone at the current resolution, frame rate and quality.
    private var bytesPerSecond: Double {
        let fps = activeMode?.fps ?? settings.fps
        let width = activeMode?.width ?? (settings.uhd ? 3840 : 1920)
        let video = videoBitrate(width: width, fps: fps)
        return Double(video + 192_000) / 8
    }

    /// HDR is always HEVC, with a fifth more data for the extra range.
    private func videoBitrate(width: Int, fps: Int) -> Int {
        let hdr = activeMode?.hdr ?? false
        let base = settings.quality.bitrate(width: width, fps: fps, hevc: settings.hevc || hdr)
        return hdr ? base * 12 / 10 : base
    }

    private func refreshStorage() {
        guard let free = StorageText.freeBytes(at: URL(fileURLWithPath: NSHomeDirectory())) else { return }
        let rate = bytesPerSecond
        let fresh = PhoneStorage(freeBytes: free, bytesPerSecond: rate,
                                 secondsLeft: StorageText.secondsLeft(free: free, bytesPerSecond: rate))
        if fresh != storage { storage = fresh }
    }

    private func sendStatus() {
        // Free space changes slowly: look every 5 seconds. The load is measured over the same 5.
        if storageTick % 10 == 0 {
            refreshStorage()
            measureLoad()
        }
        storageTick += 1
        guard link.isConnected else { return }
        var countdown: Int?
        if case let .countdown(n) = phase { countdown = n }
        let elapsed = recordingStart.map { Date().timeIntervalSince($0) } ?? 0
        let level = UIDevice.current.batteryLevel
        let status = PhoneStatus(
            load: load,
            recording: phase == .recording,
            takeNumber: currentNumber,
            elapsed: elapsed,
            camera: settings.frontCamera ? "Front" : "Back",
            resolution: activeMode?.label ?? (settings.uhd ? "4K" : "1080p"),
            gesture: gestureProgress?.gesture.rawValue,
            gestureProgress: gestureProgress?.progress ?? 0,
            pendingUploads: store.pendingCount,
            countdown: countdown,
            battery: level >= 0 ? Double(level) : nil,
            micName: meter.micName,
            micExternal: meter.isExternal,
            warning: dropWarning ?? audioWarning ?? cameraNotice,
            segment: segment,
            segmentTake: currentTake?.segmentTake ?? segmentTake,
            lastGesture: lastGestureForMac?.0.rawValue,
            lastGestureAt: lastGestureForMac?.1.timeIntervalSince1970,
            freeBytes: storage?.freeBytes,
            bytesPerSecond: storage?.bytesPerSecond,
            gestureMeanings: gesturesAreStandard ? nil
                : Dictionary(uniqueKeysWithValues: HandGesture.allCases.map { ($0.rawValue, action(for: $0).meaning) }),
            peaceWaits: settings.peaceWaits,
            productZone: settings.showProductBox ? (productArea?.wire ?? [0.2, 0.2, 0.6, 0.6]) : nil,
            framesDropped: dropAlert?.frames
        )
        // Only what changed goes out (and once every 5 seconds regardless, so the Mac knows
        // the phone is still there).
        let now = CACurrentMediaTime()
        guard status != lastSentStatus || now - lastStatusSentAt >= 5 else { return }
        lastSentStatus = status
        lastStatusSentAt = now
        link.send(.status(status))
    }
    private var lastSentStatus: PhoneStatus?
    private var load: PhoneLoad?
    private var loadMark: (wall: Double, cpu: Double)?

    /// The app's own CPU time (all threads) per second of wall time since the last look, from
    /// getrusage, plus how many hand checks and live view pictures ran.
    private func measureLoad() {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return }
        func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        let cpu = seconds(usage.ru_utime) + seconds(usage.ru_stime)
        let wall = CACurrentMediaTime()
        let hands = gestures.takeChecks(), views = previewEncoder.takeMade()
        defer { loadMark = (wall, cpu) }
        guard let mark = loadMark, wall - mark.wall > 1 else { return }
        let span = wall - mark.wall
        let heat: Int
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: heat = 0
        case .fair: heat = 1
        case .serious: heat = 2
        case .critical: heat = 3
        @unknown default: heat = 0
        }
        load = PhoneLoad(cpu: ((cpu - mark.cpu) / span * 1000).rounded() / 10, heat: heat,
                         handChecks: (Double(hands) / span * 10).rounded() / 10,
                         liveViews: (Double(views) / span * 10).rounded() / 10,
                         stabilization: camera.activeStabilization)
    }
    private var lastStatusSentAt = 0.0

    private func flash(_ color: Color) {
        flashColor = color
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.flashColor = nil
        }
    }

    func showToast(_ text: String, color: Color) {
        toastWork?.cancel()
        toast = Toast(text: text, color: color)
        let work = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }
}

/// A flag the upload queue reads while the main thread sets it.
/// The take being sent while filming, shared with the upload queue.
final class LiveSend: @unchecked Sendable {
    private let lock = NSLock()
    private var id: UUID?
    private var url: URL?
    private var position: Int64 = 0

    func begin(id: UUID, url: URL, from: Int64 = 0) {
        lock.lock(); self.id = id; self.url = url; position = max(0, from); lock.unlock()
    }

    var current: (UUID, URL, Int64)? {
        lock.lock(); defer { lock.unlock() }
        guard let id, let url else { return nil }
        return (id, url, position)
    }

    func isCurrent(_ id: UUID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return self.id == id
    }

    func sent(_ to: Int64, for id: UUID) {
        lock.lock(); if self.id == id { position = max(position, to) }; lock.unlock()
    }

    /// Stops and returns how many bytes were sent.
    func end() -> Int64 {
        lock.lock(); defer { lock.unlock() }
        let sent = position
        id = nil; url = nil; position = 0
        return sent
    }
}

final class UploadGate: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var paused: Bool {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}

/// A value the camera queue reads while the main thread writes it.
final class Guarded<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
    /// Puts `new` in and returns what was there, in one step.
    func exchange(_ new: Value) -> Value {
        lock.lock(); defer { lock.unlock() }
        let old = stored
        stored = new
        return old
    }
}

/// Counts what's been sent to the Mac without an answer, from any queue.
final class MacAnswers {
    private let lock = NSLock()
    private var unanswered = 0
    /// Whether to send the next one (fewer than `limit` still unanswered); counts it if so.
    func ask(limit: Int = 3) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard unanswered < limit else { return false }
        unanswered += 1
        return true
    }
    func answered() {
        lock.lock(); unanswered = 0; lock.unlock()
    }
}
#endif
