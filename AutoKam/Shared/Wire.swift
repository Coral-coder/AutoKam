import Foundation
import CoreGraphics
import Network

/// Bonjour service the Mac advertises and the iPhone looks for.
enum AutoKamService {
    static let type = "_autokam._tcp"
    static let protocolVersion = 1

    /// TCP with keepalive, allowed over peer-to-peer Wi-Fi so the iPhone and Mac
    /// can find each other even without a shared network.
    static func tcpParameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 3
        tcp.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.includePeerToPeer = true
        return parameters
    }
}

enum HandGesture: String, Codable, CaseIterable {
    case openPalm, peace, thumbsUp

    var emoji: String {
        switch self {
        case .openPalm: return "✋"
        case .peace: return "✌️"
        case .thumbsUp: return "👍"
        }
    }

    var meaning: String {
        switch self {
        case .openPalm: return "Start / goofed \u{2014} redo this part"
        case .peace: return "Good \u{2014} on to the next part"
        case .thumbsUp: return "Keep this take and stop"
        }
    }
}

/// What a gesture does. Which hand shape does which is hers to choose (Settings → Gestures).
/// Stopping without keeping has no hand sign: the record button and the Mac's Stop do that.
enum GestureAction: String, Codable, CaseIterable, Identifiable {
    case start, cut, keep
    var id: String { rawValue }

    /// The hand shape that does this unless she changes it.
    var standardGesture: HandGesture {
        switch self {
        case .start: return .openPalm
        case .cut: return .peace
        case .keep: return .thumbsUp
        }
    }

    var title: String {
        switch self {
        case .start: return "Start / redo"
        case .cut: return "Next part"
        case .keep: return "Keep and stop"
        }
    }

    var meaning: String {
        switch self {
        case .start: return "Start / goofed \u{2014} redo this part"
        case .cut: return "Good \u{2014} on to the next part"
        case .keep: return "Keep this take and stop"
        }
    }

    /// What happens on the phone.
    var onPhone: String {
        switch self {
        case .start: return "Not filming: starts a take (after the count-in). While filming: scraps this try and starts the same part again."
        case .cut: return "Ends this part as a keeper. Then, depending on Settings, it either counts you in for the next part or stops and waits for your open hand. The gesture itself is trimmed off the end."
        case .keep: return "Stops filming and marks the take as a keeper. When not filming, it marks the last take as a keeper."
        }
    }

    /// What she then sees in Final Cut.
    var inFinalCut: String {
        switch self {
        case .start: return "Every try lands in the session\u{2019}s event, tagged with its segment (\u{201C}Seg 02\u{201D}). In the rough cut, the tries of a segment are an audition: the kept (otherwise latest) try plays, and the others wait inside it, so you can swap one in (select it, press Y)."
        case .cut: return "The clip is marked Favorite (green line) and tagged with its segment. The rough cut gets the next segment placed right after it on the timeline, so segments run in order: Seg 01, Seg 02, Seg 03\u{2026}"
        case .keep: return "The clip is marked Favorite, so filtering the event to Favorites shows only your keepers. A trimmed copy also goes in the Good Takes folder, and it\u{2019}s the try that plays in the rough cut."
        }
    }
}

/// Everything both sides know about one take. The iPhone is the source of truth.
struct TakeInfo: Codable, Identifiable, Hashable {
    var id: UUID
    var number: Int
    var session: String
    var createdAt: Date
    var finished: Bool
    var totalBytes: Int64
    var duration: Double
    var good: Bool
    /// Seconds into the take where the "keep" gesture began; the good copy is cut there.
    var trimEnd: Double?
    /// The part of the video this take belongs to, and which try at it this is.
    var segment: Int? = nil
    var segmentTake: Int? = nil
    /// Where the gesture box was, in the recorded picture: x, y, width, height (0–1, top-left).
    var zone: [Double]? = nil
    /// The app closed (crash, iOS, overheating) before this take was stopped. Whatever was
    /// written is kept.
    var interrupted: Bool? = nil
    /// The file can't be opened as a movie (an interrupted take recorded by an older build).
    /// Kept anyway, never imported into Final Cut.
    var damaged: Bool? = nil
    /// Where the product box was, in the recorded picture: x, y, width, height (0–1, top-left).
    var productZone: [Double]? = nil
    /// A video she dragged onto the Mac (not filmed by AutoKam): its own file name.
    var importedName: String? = nil

    var displayName: String {
        if let importedName { return importedName }
        if let segment, let segmentTake {
            return String(format: "Seg %02d - Take %02d", segment, segmentTake)
        }
        return String(format: "Take %03d", number)
    }
}

/// What the phone is actually doing, measured on the phone over the last 5 seconds.
struct PhoneLoad: Codable, Hashable {
    /// CPU time AutoKam itself used, as a percentage of one core (can pass 100 with several
    /// cores busy). Work iOS does for the camera outside the app isn't in it.
    var cpu: Double
    /// iOS's thermal state: 0 normal, 1 fair, 2 serious, 3 critical.
    var heat: Int
    /// Hand checks and live view pictures per second.
    var handChecks: Double
    var liveViews: Double
    /// The stabilization the camera is actually using for the recorded picture (the app asks
    /// for "auto"; Apple: auto picks a mode "based on the format and frame rate in use").
    var stabilization: String? = nil
}

struct PhoneStatus: Codable, Hashable {
    var load: PhoneLoad? = nil
    var recording: Bool
    var takeNumber: Int
    var elapsed: Double
    var camera: String
    var resolution: String
    var gesture: String?
    var gestureProgress: Double
    var pendingUploads: Int
    var countdown: Int?
    var battery: Double?
    var micName: String? = nil
    var micExternal: Bool? = nil
    var warning: String? = nil
    var segment: Int? = nil
    var segmentTake: Int? = nil
    /// The last gesture that fired, and when (seconds since 1970).
    var lastGesture: String? = nil
    var lastGestureAt: Double? = nil
    /// Free space on the phone, and how fast filming uses it at the current quality.
    var freeBytes: Int64? = nil
    var bytesPerSecond: Double? = nil
    /// What each hand shape does right now (gesture → meaning), when she has changed them.
    var gestureMeanings: [String: String]? = nil
    /// ✌️ stops and waits for ✋ after the next part (nil from older phones: it keeps going).
    var peaceWaits: Bool? = nil
    /// Where the product box is, in the upright picture: x, y, width, height (0–1, top-left).
    var productZone: [Double]? = nil
    /// The last take lost this many frames (it wasn't stopped for it). Shown until she says OK
    /// on the phone or the Mac, or the next take starts. nil: no such notice.
    var framesDropped: Int? = nil
}

enum RemoteCommand: String, Codable {
    case record, stop, retake, keep, markLastGood, cut
    /// Media controls (back, play/pause, forward). The phone decides what each does from what
    /// it's doing at that moment (see PhoneMediaControls.swift). Older phones ignore them.
    case back, playPause, forward
    /// Arrow keys: next and previous part, only while stopped.
    case partUp, partDown
    /// The Mac's OK on the lost-frames notice.
    case acknowledge
}

enum Message: Codable {
    case hello(name: String, role: String, version: Int)
    /// Mac → iPhone: the session (folder) new takes go into and the next free take number.
    case session(name: String, nextTake: Int)
    /// Mac → iPhone: she moved a take to another segment on the Mac (right-click > Set
    /// Segment); it's now try `segmentTake` of `segment`. The phone numbers its next tries from
    /// there. Sent again for every moved take when a phone connects.
    case takeSegment(id: UUID, segment: Int, segmentTake: Int)
    /// Mac → iPhone: a session was renamed (not switched). Sent before `session` with the new
    /// name, so the phone keeps its part and take numbers.
    case sessionRenamed(old: String, new: String)
    /// iPhone → Mac: a take was created or changed.
    case takeInfo(TakeInfo)
    /// iPhone → Mac: bytes of a take's file at `offset` (payload).
    case chunk(id: UUID, offset: Int64)
    /// Mac → iPhone: how many contiguous bytes the Mac has, and whether the take is saved.
    case takeStatus(id: UUID, have: Int64, saved: Bool)
    case status(PhoneStatus)
    /// iPhone → Mac: a small JPEG of the camera view (payload).
    case preview
    /// iPhone → Mac: a close-up (JPEG payload) of something she held up to the camera,
    /// `at` seconds into the take.
    case productShot(id: UUID, at: Double)
    /// Mac → iPhone: what the Mac makes of the last close-up. `name` nil = can't tell yet.
    case productGuess(name: String?, confidence: Double)
    case command(RemoteCommand)
    /// Mac → iPhone: which AutoKam the Mac runs (see AppVersion.revision).
    case version(revision: Int)
    /// iPhone → Mac: she's holding something up at `point` (x, y in the upright picture,
    /// 0–1, top-left), or has put it away (nil). Read from the hand the phone already watches.
    case showing(point: [Double]?)
    /// Mac → iPhone: where the product is in the picture (x, y, width, height, 0–1, top-left),
    /// found on the Mac from the live view; nil when there's nothing there any more.
    case productAt(rect: [Double]?)
    /// Mac → iPhone: send a sharp close-up of this part of the picture (as a productShot).
    case closeUp(rect: [Double])
    /// iPhone → Mac: her voice while filming take `id`, as 16-bit mono PCM at `rate` Hz
    /// (payload), for the Mac to listen for a repeated line.
    case liveAudio(id: UUID, rate: Int)
    /// Mac → iPhone: she seems to have stopped and said the same line again.
    case repeatNotice(line: String)
    /// Either way: her notes to read while filming, one part per paragraph (a blank line
    /// between parts). Whoever edits last wins; the Mac sends its copy when a phone connects.
    case notes(text: String)
    /// Mac → iPhone: listen for "cam next / restart / stop" (true), so send sound between takes
    /// too, as liveAudio for `VoiceCommand.idle`.
    case voiceCommands(on: Bool)
    /// Mac → iPhone: she said "cam <command>" ("next", "restart" or "stop"), `at` seconds into
    /// take `take` (nil: between takes).
    case voiceAction(command: String, take: UUID?, at: Double)
    /// iPhone → Mac: a small copy of the picture (payload: `width` × `height` pixels, 4 bytes
    /// each in blue, green, red, alpha order, rows packed), every 2 seconds, for the Mac to read
    /// with PictureCheck. `marked`: her white spot (x, y, 0–1), `flags`: look for the flags.
    case pictureSample(width: Int, height: Int, marked: [Double]?, flags: Bool)
    /// Mac → iPhone: what the last picture copy showed (the phone sets exposure and white
    /// balance from it).
    case pictureReading(PictureReading)
    /// Mac → iPhone: whether her face is on its side in the picture as it's recorded (nil: no
    /// face seen), read from the live view about once a second and sent when the answer
    /// changes, and at least every 10 seconds (the phone gives up on the Mac after 15).
    case face(sideways: Bool?)
    /// Mac → iPhone: how much live view it wants. nil: whatever the iPhone is set to (its
    /// window is on screen); 0: none (window hidden, nothing reads it); otherwise at most that
    /// many pictures a second. Older phones ignore it and keep sending.
    case liveViewWanted(fps: Double?)
    /// Mac → iPhone: she kept (true) or un-kept (false) take `id` on the Mac. Older phones
    /// ignore it.
    case takeGood(id: UUID, good: Bool)
    /// Mac → iPhone: whether the Mac wants her sound while filming (liveAudio). It does only
    /// while repeat-notice listening or voice commands are on. Older phones ignore it.
    case liveAudioWanted(on: Bool)
    /// Mac → iPhone: Mac View on (true) or off (false). Off: the phone sends the Mac no pictures
    /// at all (no live view, no picture copies, no close-ups). Older phones ignore it.
    case macView(on: Bool)
}

enum VoiceCommand {
    /// The stream id for sound sent between takes.
    static let idle = UUID(uuidString: "00000000-0000-0000-0000-00000000CA11")!

    /// Her captions without the commands she said to the camera.
    static func strip(_ text: String) -> String {
        let pattern = "(?i)\\b(cam|camera|kam)[,.]?\\s+(next|restart|start|redo|stop)\\b[.,!?]?"
        return text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
            .replacingOccurrences(of: "  +", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }
}

/// Her filming notes, split into parts: part 1 is the first paragraph, and so on.
enum FilmingNotes {
    static func parts(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .split(whereSeparator: { $0.trimmingCharacters(in: .whitespaces).isEmpty })
            .map { $0.joined(separator: "\n") }
    }
}

extension CGRect {
    /// x, y, width, height as sent between the apps.
    init?(wire: [Double]?) {
        guard let v = wire, v.count == 4, v.allSatisfy(\.isFinite) else { return nil }
        self.init(x: v[0], y: v[1], width: v[2], height: v[3])
    }
    var wire: [Double] { [Double(minX), Double(minY), Double(width), Double(height)] }
}

extension Data {
    func readUInt32(at offset: Int) -> UInt32 {
        let i = startIndex + offset
        return (UInt32(self[i]) << 24) | (UInt32(self[i + 1]) << 16) | (UInt32(self[i + 2]) << 8) | UInt32(self[i + 3])
    }

    mutating func appendUInt32(_ value: UInt32) {
        append(UInt8((value >> 24) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8(value & 0xFF))
    }
}
