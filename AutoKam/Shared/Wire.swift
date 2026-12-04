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
    case openPalm, fist, thumbsUp, peace

    var emoji: String {
        switch self {
        case .openPalm: return "✋"
        case .fist: return "✊"
        case .thumbsUp: return "👍"
        case .peace: return "✌️"
        }
    }

    var meaning: String {
        switch self {
        case .openPalm: return "Start / goofed — redo this segment"
        case .fist: return "Cut — keep it and count in the next segment"
        case .thumbsUp: return "Keep this take and stop"
        case .peace: return "Stop (not kept)"
        }
    }
}

/// What a gesture does. Which hand shape does which is hers to choose (Settings → Gestures).
enum GestureAction: String, Codable, CaseIterable, Identifiable {
    case start, cut, keep, stop
    var id: String { rawValue }

    /// The hand shape that does this unless she changes it.
    var standardGesture: HandGesture {
        switch self {
        case .start: return .openPalm
        case .cut: return .fist
        case .keep: return .thumbsUp
        case .stop: return .peace
        }
    }

    var title: String {
        switch self {
        case .start: return "Start / redo"
        case .cut: return "Cut to the next segment"
        case .keep: return "Keep and stop"
        case .stop: return "Stop (not kept)"
        }
    }

    var meaning: String {
        switch self {
        case .start: return "Start / goofed \u{2014} redo this segment"
        case .cut: return "Cut \u{2014} keep it and count in the next segment"
        case .keep: return "Keep this take and stop"
        case .stop: return "Stop (not kept)"
        }
    }

    /// What happens on the phone.
    var onPhone: String {
        switch self {
        case .start: return "Not filming: starts a take (after the count-in). While filming: scraps this try and starts the same segment again."
        case .cut: return "Ends this segment as a keeper, then counts you in for the next segment. The gesture itself is trimmed off the end."
        case .keep: return "Stops filming and marks the take as a keeper. When not filming, it marks the last take as a keeper."
        case .stop: return "Stops filming without marking the take as a keeper. During a count-in, it cancels."
        }
    }

    /// What she then sees in Final Cut.
    var inFinalCut: String {
        switch self {
        case .start: return "Every try lands in the session\u{2019}s event, tagged with its segment (\u{201C}Seg 02\u{201D}). In the rough cut, the tries of a segment are an audition: the kept (otherwise latest) try plays, and the others wait inside it, so you can swap one in (select it, press Y)."
        case .cut: return "The clip is marked Favorite (green line) and tagged with its segment. The rough cut gets the next segment placed right after it on the timeline, so segments run in order: Seg 01, Seg 02, Seg 03\u{2026}"
        case .keep: return "The clip is marked Favorite, so filtering the event to Favorites shows only your keepers. A trimmed copy also goes in the Good Takes folder, and it\u{2019}s the try that plays in the rough cut."
        case .stop: return "The clip still arrives in the event, but with no Favorite mark. In the rough cut it stays inside its segment\u{2019}s audition, so you can still swap it in."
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

    var displayName: String {
        if let segment, let segmentTake {
            return String(format: "Seg %02d - Take %02d", segment, segmentTake)
        }
        return String(format: "Take %03d", number)
    }
}

struct PhoneStatus: Codable, Hashable {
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
    /// Where the product box is, in the upright picture: x, y, width, height (0–1, top-left).
    var productZone: [Double]? = nil
}

enum RemoteCommand: String, Codable {
    case record, stop, retake, keep, markLastGood, cut
}

enum Message: Codable {
    case hello(name: String, role: String, version: Int)
    /// Mac → iPhone: the session (folder) new takes go into and the next free take number.
    case session(name: String, nextTake: Int)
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
