#if os(iOS)
import Foundation
import Vision
import QuartzCore
import CoreVideo
import ImageIO

/// How picky the recognizer is. Medium is the default.
///
/// Fingers are judged by how bent their joints are, which doesn't change when the hand is
/// tilted, near or far, so a close-enough gesture still counts.
struct GestureTuning {
    var hold: Double           // seconds the pose must be held
    var jointConfidence: Float // how sure Vision must be about each joint
    var straight: CGFloat      // a joint this open (degrees) counts as straight
    var bent: CGFloat          // a joint this closed (degrees) counts as folded
    var maxTilt: CGFloat       // how far from vertical the hand may lean (degrees)
    var stillness: CGFloat     // how far the hand may drift during the hold (hand lengths)
    var minFrames: Int

    static let high = GestureTuning(hold: 0.3, jointConfidence: 0.2, straight: 140, bent: 130,
                                    maxTilt: 75, stillness: 0.9, minFrames: 3)
    static let medium = GestureTuning(hold: 0.4, jointConfidence: 0.25, straight: 148, bent: 122,
                                      maxTilt: 65, stillness: 0.7, minFrames: 4)
    /// For the gesture corner: as loose as it gets, since only a hand in the corner is read.
    static let corner = GestureTuning(hold: 1.0, jointConfidence: 0.12, straight: 128, bent: 140,
                                      maxTilt: 85, stillness: 1.3, minFrames: 3)
    static let low = GestureTuning(hold: 0.6, jointConfidence: 0.35, straight: 158, bent: 110,
                                   maxTilt: 50, stillness: 0.5, minFrames: 6)
}

struct GestureProgress: Equatable {
    var gesture: HandGesture
    var progress: Double
}

/// Looks for ✋ / ✌️ / 👍 held for `holdDuration` seconds, checking 2 to 4 times a second
/// on the phone itself. Callbacks arrive on the main queue.
final class GestureDetector {
    var enabled = true
    /// Thresholds and hold time (Settings → Gestures → Sensitivity).
    var tuning = GestureTuning.medium
    var onProgress: ((GestureProgress?) -> Void)?
    /// What the phone sees per finger, for the on-screen gesture debug readout. Main queue.
    var onDebug: ((String) -> Void)?
    var debug = false
    /// The gesture and when it first appeared (used to trim it off a kept take).
    var onGesture: ((HandGesture, Date) -> Void)?

    private let queue = DispatchQueue(label: "autokam.vision", qos: .userInteractive)
    private let request: VNDetectHumanHandPoseRequest = {
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 2
        GPU.preferNeuralEngine(request)
        return request
    }()
    private let lock = NSLock()
    private var busy = false
    private var lastRun: CFTimeInterval = 0

    // Vision queue state
    private var current: HandGesture?
    private var since: CFTimeInterval = 0
    private var firstSeen = Date()
    private var misses = 0
    private var cooldownUntil: CFTimeInterval = 0

    /// Gestures she's switched off in Settings. Set on the main queue and read on the vision
    /// queue, so it's guarded by `lock`.
    var disabled: Set<HandGesture> {
        get { lock.lock(); defer { lock.unlock() }; return _disabled }
        set { lock.lock(); _disabled = newValue; lock.unlock() }
    }
    private var _disabled: Set<HandGesture> = []
    /// Notice a hand holding something up to the camera (and ignore gestures meanwhile).
    var detectShowing = true
    /// Gestures need both hands making the same shape at once. One hand on its own (holding
    /// something, talking) can't trigger anything.
    var requireBothHands = true
    /// Seconds after a gesture fires before another can start.
    var cooldown: Double = 1.5
    /// How long a hand holding something up must be steady before focus moves to it, and how
    /// long after the hand leaves before focus goes back.
    var objectHold: Double = 0.5
    var objectRelease: Double = 0.7
    /// When set, a one-hand gesture only counts inside this part of the frame (upright picture,
    /// 0–1, y up). Hands anywhere else are ignored.
    var zone: CGRect?
    /// When set, only something held up inside this part of the frame counts as a product
    /// (upright picture, 0–1, y up). Products and hands elsewhere (shelves behind her) are ignored.
    var productZone: CGRect?
    /// Seconds between hand checks while a hand is in view (4 a second). A sign is held for a
    /// second or more, so this sees it several times. Raised while the phone is hot.
    var minInterval: Double = 0.25
    /// Seconds between hand checks while no hand has been seen for a while (once a second): a
    /// hand coming into view is caught within a second, inside the couple of seconds a sign is held.
    var idleInterval: Double = 1.0
    /// Hand checks run since the last `takeChecks()` (guarded by `lock`).
    private var checks = 0
    func takeChecks() -> Int {
        lock.lock(); defer { lock.unlock() }
        let n = checks
        checks = 0
        return n
    }
    /// When a hand was last seen (guarded by `lock`).
    private var anyHandAt: CFTimeInterval = 0

    private func interval(_ now: CFTimeInterval) -> Double {
        now - anyHandAt > 1.5 ? max(minInterval, idleInterval) : minInterval
    }

    /// Whether the next frame would be read (so no copy is made for nothing).
    func wantsFrame() -> Bool {
        guard enabled else { return false }
        let now = CACurrentMediaTime()
        lock.lock(); defer { lock.unlock() }
        return !busy && now - lastRun >= interval(now)
    }
    /// Whether a hand is in the gesture corner right now. Main queue.
    var onHandInZone: ((Bool) -> Void)?
    private var lastHandInZone = false
    /// Where a shown object is, in upright frame coordinates (0–1, origin top-left), or nil
    /// once the hand has gone. Main queue.
    var onShowing: ((CGPoint?) -> Void)?

    // Showing an object (vision queue)
    private var showingActive = false
    private var showingSince: CFTimeInterval = 0
    private var showingAnchor: CGPoint?
    private var lastHandSeen: CFTimeInterval = 0
    private var lastShownPoint: CGPoint?

    /// A hand joint in the whole picture (Vision coordinates: 0–1, origin bottom-left).
    private struct Joint {
        var location: CGPoint
        var confidence: Float
    }
    private typealias Joints = [VNHumanHandPoseObservation.JointName: Joint]

    /// The part of the picture hands need to be read in: the gesture corner (with some room),
    /// joined with the product box when showing something is looked for there. nil: the whole
    /// picture (both-hands mode, no corner, or no product box). Vision coordinates.
    var cropArea: CGRect? {
        guard !requireBothHands, let zone else { return nil }
        var area = zone.insetBy(dx: -0.06, dy: -0.06)
        if detectShowing {
            guard let productZone else { return nil }
            area = area.union(productZone.insetBy(dx: -0.04, dy: -0.04))
        }
        area = area.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !area.isNull, area.width > 0.05, area.height > 0.05, area.width * area.height < 0.8 else { return nil }
        return area
    }

    private struct Sighting {
        var gesture: HandGesture
        var wrist: CGPoint
        var scale: CGFloat
    }
    private var anchor: CGPoint?       // where the hand was when this hold began
    private var frames = 0             // detections in this hold

    /// `crop`: the picture is only that part of the whole (Vision coordinates), and
    /// `wholeAspect` is the whole picture's width over height; points are put back in the whole.
    func process(_ pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation,
                 crop: CGRect? = nil, wholeAspect: CGFloat? = nil) {
        guard enabled else { return }
        let now = CACurrentMediaTime()
        lock.lock()
        if busy || now - lastRun < interval(now) {
            lock.unlock()
            return
        }
        busy = true
        lastRun = now
        checks += 1
        lock.unlock()

        // Vision reports points in the upright picture, so use its proportions.
        let sideways = orientation == .right || orientation == .left
        let width = CGFloat(sideways ? CVPixelBufferGetHeight(pixelBuffer) : CVPixelBufferGetWidth(pixelBuffer))
        let height = CGFloat(sideways ? CVPixelBufferGetWidth(pixelBuffer) : CVPixelBufferGetHeight(pixelBuffer))
        queue.async { [self] in
            let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation, options: [:])
            var found: Sighting?
            var shown: (point: CGPoint, scale: CGFloat)?
            var handSeen = false
            var debugLines: [String] = []
            let aspect = wholeAspect ?? (height > 0 ? width / height : 1)
            if (try? handler.perform([request])) != nil, let observations = request.results {
                let hands: [(joints: Joints, confidence: Float)] = observations.compactMap { observation in
                    guard let points = try? observation.recognizedPoints(.all) else { return nil }
                    var joints: Joints = [:]
                    for (name, point) in points {
                        var at = point.location
                        if let crop { at = CGPoint(x: crop.minX + at.x * crop.width, y: crop.minY + at.y * crop.height) }
                        joints[name] = Joint(location: at, confidence: point.confidence)
                    }
                    return (joints, observation.confidence)
                }
                var sightings: [Sighting] = []
                var anyInZone = false
                let zone = requireBothHands ? nil : self.zone
                for (hand, confidence) in hands where confidence >= 0.2 {
                    handSeen = true
                    let t = tuning
                    let inZone = zone.map { Self.hand(hand, isIn: $0) } ?? true
                    if inZone && zone != nil { anyInZone = true }
                    if debug {
                        let place = zone == nil ? "" : (inZone ? "  [in corner]" : "  [outside corner]")
                        debugLines.append(Self.describe(hand, confidence: confidence, aspect: aspect, t: t) + place)
                    }
                    if inZone, let sighting = Self.classify(hand, aspect: aspect, t: t) {
                        if !disabled.contains(sighting.gesture) { sightings.append(sighting) }
                    } else if shown == nil, let object = Self.showingObject(hand, aspect: aspect),
                              Self.inProductZone(object.point, aspect: aspect, zone: productZone) {
                        shown = object
                    }
                }
                found = requireBothHands ? Self.bothHands(sightings) : sightings.first
                if anyInZone != lastHandInZone {
                    lastHandInZone = anyInZone
                    DispatchQueue.main.async { self.onHandInZone?(anyInZone) }
                }
            } else if lastHandInZone {
                lastHandInZone = false
                DispatchQueue.main.async { self.onHandInZone?(false) }
            }
            if debug {
                let text = debugLines.isEmpty ? "no hand" : debugLines.joined(separator: "\n")
                DispatchQueue.main.async { self.onDebug?(text) }
            }
            let now = CACurrentMediaTime()
            updateShowing(shown, handSeen: handSeen, aspect: aspect, now: now)
            // While she's holding something up, nothing that hand does is a gesture.
            update(showingActive ? nil : found, now: now)
            lock.lock()
            busy = false
            if handSeen || current != nil { anyHandAt = now }
            lock.unlock()
        }
    }

    private func hold(for gesture: HandGesture) -> Double {
        tuning.hold
    }

    private func reset() {
        current = nil
        anchor = nil
        frames = 0
    }

    private func update(_ sighting: Sighting?, now: CFTimeInterval) {
        if now < cooldownUntil {
            reset()
            report(nil)
            return
        }
        guard let sighting else {
            // One missed check (a quarter second) is forgiven; more and the hold starts over.
            if current != nil, misses < 1 {
                misses += 1
                return
            }
            misses = 0
            reset()
            report(nil)
            return
        }
        misses = 0
        // A hand that's moving (talking, waving) isn't making a gesture: it has to stay put.
        if sighting.gesture != current || anchor.map({ Hand.d($0, sighting.wrist) > sighting.scale * tuning.stillness }) ?? true {
            current = sighting.gesture
            anchor = sighting.wrist
            since = now
            firstSeen = Date()
            frames = 0
        }
        frames += 1
        let progress = min(1, (now - since) / hold(for: sighting.gesture))
        if progress >= 1 && frames >= framesNeeded {
            let seenAt = firstSeen
            let gesture = sighting.gesture
            reset()
            cooldownUntil = now + cooldown
            report(nil)
            DispatchQueue.main.async { self.onGesture?(gesture, seenAt) }
        } else {
            report(GestureProgress(gesture: sighting.gesture, progress: min(progress, 0.95)))
        }
    }

    private func updateShowing(_ shown: (point: CGPoint, scale: CGFloat)?, handSeen: Bool, aspect: CGFloat, now: CFTimeInterval) {
        guard detectShowing else {
            if showingActive { showingActive = false; reportShowing(nil) }
            return
        }
        if handSeen { lastHandSeen = now }
        if let shown {
            if showingActive {
                // Follow the object if it moves.
                if let last = lastShownPoint, Hand.d(last, shown.point) > 0.04 {
                    lastShownPoint = shown.point
                    reportShowing(shown.point, aspect: aspect)
                }
            } else if let anchor = showingAnchor, Hand.d(anchor, shown.point) < shown.scale * 0.5 {
                if now - showingSince > objectHold {
                    showingActive = true
                    lastShownPoint = shown.point
                    reset()
                    report(nil)
                    reportShowing(shown.point, aspect: aspect)
                }
            } else {
                showingAnchor = shown.point
                showingSince = now
            }
        } else if !showingActive {
            showingAnchor = nil
        }
        // Done showing once the hand has left the frame.
        if showingActive && now - lastHandSeen > objectRelease {
            showingActive = false
            showingAnchor = nil
            lastShownPoint = nil
            reportShowing(nil)
        }
    }

    /// Converts from square coordinates (y up) to frame coordinates (0–1, origin top-left).
    private func reportShowing(_ point: CGPoint?, aspect: CGFloat = 1) {
        let framePoint = point.map { CGPoint(x: $0.x / max(aspect, 0.01), y: 1 - $0.y) }
        DispatchQueue.main.async { self.onShowing?(framePoint) }
    }

    /// The frames setting, but never more than the checks that fit in the hold (so a slower
    /// check rate doesn't make her hold longer), and at least two.
    private var framesNeeded: Int {
        let fit = Int((tuning.hold / max(minInterval, 0.01)).rounded(.down)) + 1
        return max(2, min(tuning.minFrames, fit))
    }

    private var lastReported: GestureProgress?
    private var reportedOnce = false

    /// Only changes go to the main queue.
    private func report(_ progress: GestureProgress?) {
        if reportedOnce && progress == lastReported { return }
        reportedOnce = true
        lastReported = progress
        DispatchQueue.main.async { self.onProgress?(progress) }
    }

    // MARK: - Classification

    private enum Finger: Equatable { case straight, folded, between, unseen }

    /// One hand's joints in square coordinates (x scaled by the aspect ratio), y pointing up.
    private struct Hand {
        let points: Joints
        let aspect: CGFloat
        let t: GestureTuning

        static func d(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

        /// A joint's position if Vision is reasonably sure of it.
        func p(_ joint: VNHumanHandPoseObservation.JointName, _ minimum: Float? = nil) -> CGPoint? {
            guard let point = points[joint], point.confidence >= (minimum ?? t.jointConfidence) else { return nil }
            return CGPoint(x: point.location.x * aspect, y: point.location.y)
        }

        /// Angle at `b` between `a` and `c`, in degrees: 180 is a straight line.
        static func angle(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGFloat {
            let v1 = CGPoint(x: a.x - b.x, y: a.y - b.y), v2 = CGPoint(x: c.x - b.x, y: c.y - b.y)
            let len = hypot(v1.x, v1.y) * hypot(v2.x, v2.y)
            guard len > 0 else { return 180 }
            let cosine = max(-1, min(1, (v1.x * v2.x + v1.y * v2.y) / len))
            return acos(cosine) * 180 / .pi
        }

        var wrist: CGPoint? { p(.wrist) }
        var middleMCP: CGPoint? { p(.middleMCP) }
        var scale: CGFloat? {
            guard let wrist, let middleMCP else { return nil }
            return Self.d(wrist, middleMCP)
        }

        /// How far the hand leans from vertical (wrist to middle knuckle), in degrees.
        var tilt: CGFloat? {
            guard let wrist, let middleMCP else { return nil }
            let dx = middleMCP.x - wrist.x, dy = middleMCP.y - wrist.y
            return abs(atan2(dx, dy) * 180 / .pi)
        }

        func finger(_ mcp: VNHumanHandPoseObservation.JointName, _ pip: VNHumanHandPoseObservation.JointName,
                    _ dip: VNHumanHandPoseObservation.JointName, _ tip: VNHumanHandPoseObservation.JointName) -> Finger {
            guard let wrist, let m = p(mcp), let pi = p(pip) else { return .unseen }
            // With the fingers folded the tips are hidden; their rough positions are still useful.
            guard let di = p(dip, 0.05), let ti = p(tip, 0.05) else { return .unseen }
            let atPIP = Self.angle(m, pi, di)
            let atDIP = Self.angle(pi, di, ti)
            let tipOut = Self.d(wrist, ti) > Self.d(wrist, pi)
            if atPIP >= t.straight && atDIP >= t.straight - 25 && tipOut { return .straight }
            if atPIP <= t.bent || !tipOut { return .folded }
            return .between
        }

        var index: Finger { finger(.indexMCP, .indexPIP, .indexDIP, .indexTip) }
        var middle: Finger { finger(.middleMCP, .middlePIP, .middleDIP, .middleTip) }
        var ring: Finger { finger(.ringMCP, .ringPIP, .ringDIP, .ringTip) }
        var little: Finger { finger(.littleMCP, .littlePIP, .littleDIP, .littleTip) }

        /// Thumb straight and away from the hand.
        var thumbOut: Bool {
            guard let cmc = p(.thumbCMC, 0.1), let mp = p(.thumbMP), let ip = p(.thumbIP), let tip = p(.thumbTip),
                  let indexMCP = p(.indexMCP), let scale else { return false }
            return Self.angle(mp, ip, tip) >= t.straight - 15
                && Self.angle(cmc, mp, ip) >= t.straight - 25
                && Self.d(tip, indexMCP) > scale * 0.45
        }

        /// Thumb pointing up (within 40° of vertical) and above the rest of the hand.
        var thumbPointsUp: Bool {
            guard let mp = p(.thumbMP), let tip = p(.thumbTip), let scale else { return false }
            let dx = tip.x - mp.x, dy = tip.y - mp.y
            guard dy > scale * 0.3, abs(atan2(dx, dy) * 180 / .pi) < 40 else { return false }
            let others: [VNHumanHandPoseObservation.JointName] = [.indexTip, .middleTip, .ringTip, .littleTip, .indexPIP, .middlePIP, .wrist]
            return others.compactMap { p($0, 0.05) }.allSatisfy { tip.y > $0.y }
        }
    }

    private static func classify(_ points: Joints, aspect: CGFloat, t: GestureTuning) -> Sighting? {
        let h = Hand(points: points, aspect: aspect, t: t)
        guard let wrist = h.wrist, let scale = h.scale, scale > 0.02, let tilt = h.tilt else { return nil }
        let fingers = [h.index, h.middle, h.ring, h.little]
        let folded = fingers.allSatisfy { $0 == .folded }

        // 👍 fist with the thumb straight and pointing up (the hand itself may be sideways).
        if folded && h.thumbOut && h.thumbPointsUp {
            return Sighting(gesture: .thumbsUp, wrist: wrist, scale: scale)
        }
        // The other gestures are shown with the hand held up, leaning no more than maxTilt.
        guard tilt <= t.maxTilt else { return nil }

        // ✋ all four fingers straight and the thumb out.
        if fingers.allSatisfy({ $0 == .straight }) && h.thumbOut {
            return Sighting(gesture: .openPalm, wrist: wrist, scale: scale)
        }
        // ✌️ index and middle straight and apart, ring and little folded.
        if h.index == .straight && h.middle == .straight && h.ring == .folded && h.little == .folded,
           let a = h.p(.indexTip), let b = h.p(.middleTip), Hand.d(a, b) > scale * 0.25 {
            return Sighting(gesture: .peace, wrist: wrist, scale: scale)
        }
        // A plain fist is no sign any more (a hand holding a product looks like one).
        return nil
    }

    /// The hand is in the gesture corner: its middle, wrist or middle knuckle is inside the box
    /// (with a little slack at the edges), so a hand only partly in the box still counts.
    private static func hand(_ points: Joints, isIn zone: CGRect) -> Bool {
        let box = zone.insetBy(dx: -0.04, dy: -0.04)
        let seen = points.values.filter { $0.confidence >= 0.1 }
        guard !seen.isEmpty else { return false }
        let center = CGPoint(x: seen.map(\.location.x).reduce(0, +) / CGFloat(seen.count),
                             y: seen.map(\.location.y).reduce(0, +) / CGFloat(seen.count))
        if box.contains(center) { return true }
        for joint in [VNHumanHandPoseObservation.JointName.wrist, .middleMCP] {
            if let p = points[joint], p.confidence >= 0.1, box.contains(p.location) { return true }
        }
        return false
    }

    /// Two separate hands showing the same gesture. Reported at the point between them.
    private static func bothHands(_ sightings: [Sighting]) -> Sighting? {
        guard sightings.count >= 2 else { return nil }
        let a = sightings[0], b = sightings[1]
        let scale = max(a.scale, b.scale)
        // Really two hands, not one hand seen twice.
        guard a.gesture == b.gesture, Hand.d(a.wrist, b.wrist) > scale * 1.2 else { return nil }
        let middle = CGPoint(x: (a.wrist.x + b.wrist.x) / 2, y: (a.wrist.y + b.wrist.y) / 2)
        return Sighting(gesture: a.gesture, wrist: middle, scale: scale)
    }

    /// A one-line readout of what the phone sees, for Settings → Gestures → Show what it sees.
    private static func describe(_ points: Joints, confidence: Float, aspect: CGFloat, t: GestureTuning) -> String {
        let h = Hand(points: points, aspect: aspect, t: t)
        func mark(_ f: Finger) -> String {
            switch f {
            case .straight: return "up"
            case .folded: return "fold"
            case .between: return "half"
            case .unseen: return "?"
            }
        }
        let tilt = h.tilt.map { String(format: "%.0f°", $0) } ?? "?"
        let result = classify(points, aspect: aspect, t: t).map { $0.gesture.emoji } ?? "—"
        return "I \(mark(h.index))  M \(mark(h.middle))  R \(mark(h.ring))  L \(mark(h.little))  "
            + "thumb \(h.thumbOut ? (h.thumbPointsUp ? "up" : "out") : "in")  tilt \(tilt)  "
            + String(format: "conf %.2f", confidence) + "  → \(result)"
    }

    /// A shown object's point (square coordinates, y up) is inside the product box, with a little
    /// slack at the edges. No box means anywhere counts.
    private static func inProductZone(_ point: CGPoint, aspect: CGFloat, zone: CGRect?) -> Bool {
        guard let zone else { return true }
        let raw = CGPoint(x: point.x / max(aspect, 0.01), y: point.y)
        return zone.insetBy(dx: -0.03, dy: -0.03).contains(raw)
    }

    private static func showingObject(_ points: Joints, aspect: CGFloat) -> (point: CGPoint, scale: CGFloat)? {
        guard points.count >= 15 else { return nil }
        let all = Array(points.values)
        let hidden = all.filter { $0.confidence < 0.3 }.count
        guard hidden >= 5 else { return nil } // a clear, uncovered hand isn't showing anything
        func sq(_ p: Joint) -> CGPoint { CGPoint(x: p.location.x * aspect, y: p.location.y) }
        guard let wrist = points[.wrist], wrist.confidence >= 0.3 else { return nil }
        let knuckles = [VNHumanHandPoseObservation.JointName.indexMCP, .middleMCP, .ringMCP, .littleMCP]
            .compactMap { points[$0] }
        guard knuckles.count == 4 else { return nil }
        let center = CGPoint(x: all.map { sq($0).x }.reduce(0, +) / CGFloat(all.count),
                             y: all.map { sq($0).y }.reduce(0, +) / CGFloat(all.count))
        let scale = Hand.d(sq(wrist), sq(knuckles[1]))
        // Close enough to be presenting something, held up, and not just poking in at the edge.
        let raw = CGPoint(x: center.x / max(aspect, 0.01), y: center.y)
        guard scale > 0.05, sq(knuckles[1]).y > sq(wrist).y,
              raw.x > 0.08, raw.x < 0.92, raw.y > 0.08, raw.y < 0.92 else { return nil }
        return (center, scale)
    }

}
#endif
