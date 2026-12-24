#if os(macOS)
import SwiftUI
import AppKit
import AVFoundation
import Network
import ImageIO
import UniformTypeIdentifiers
import Vision

struct ReceivedTake: Identifiable, Codable, Hashable {
    var info: TakeInfo
    var have: Int64 = 0
    var saved = false
    var partialPath: String
    var finalPath: String?
    var goodPath: String?
    var problem: String?
    var captions: [Transcriber.Line]? = nil
    var product: ProductInfo? = nil
    var productNote: String? = nil
    /// A product photo she dropped in (copied into the session's Product Photos folder).
    var photoPath: String? = nil
    /// Close-ups the phone took when she held something up (seconds into the take).
    var shots: [ProductShot]? = nil
    /// Where this take is split into parts (seconds into the take), from Split into Parts.
    /// Only the rough cut uses them; the file itself is never cut. nil or empty: one part.
    var splits: [Double]? = nil
    /// How long the picture runs, measured on this Mac from the filed movie. Kept when the
    /// phone sends the take's details again.
    var measuredDuration: Double? = nil
    /// She set this take's segment on the Mac (right-click > Set Segment). Its segment and try
    /// number stay as she set them when the phone sends the take's details again.
    var segmentSetOnMac: Bool? = nil

    var id: UUID { info.id }
    var transcript: String? { captions.map { $0.map(\.text).joined(separator: " ") } }
    var progress: Double {
        guard info.totalBytes > 0 else { return 0 }
        return min(1, Double(have) / Double(info.totalBytes))
    }
}

struct ProductShot: Codable, Hashable {
    var path: String
    var at: Double
}

/// A session folder on this Mac, and how much of it Final Cut has its own copy of.
struct ProjectSummary: Identifiable, Hashable {
    var name: String
    var folder: URL
    var bytes: Int64
    var takeCount: Int
    /// Files AutoKam sent to Final Cut from this project.
    var sentCount: Int
    /// …of which the library holds its own copy.
    var copiedCount: Int
    /// Every take is in the library as its own copy, so this folder can go.
    var safeToDelete: Bool
    var isCurrent: Bool
    var id: String { name }
    /// Sent files Final Cut still uses from this folder (they'd go offline in Final Cut).
    var linkedCount: Int { sentCount - copiedCount }
}

/// Listens for the iPhone, writes takes as they stream in, and files them:
///   <folder>/<session>/All Takes/Take 001.mov
///   <folder>/<session>/Good Takes/Take 001.mov   (👍 takes, with the gesture cut off)
final class ReceiverModel: ObservableObject {
    @Published private(set) var takes: [ReceivedTake] = []
    @Published private(set) var phoneName: String?
    /// The iPhone runs a different AutoKam than this Mac.
    @Published private(set) var versionWarning: String?
    /// A newer AutoKam is out.
    @Published private(set) var updateAvailable = false
    private var updateTimer: Timer?
    @Published private(set) var phoneStatus: PhoneStatus?
    @Published private(set) var preview: NSImage?
    @Published private(set) var listening = false
    @Published private(set) var listenerError: String?
    @Published private(set) var sessionName: String
    @Published private(set) var rootURL: URL

    // Final Cut Pro
    // Both off by default: each one opens Final Cut's import window again. "Send rough cut now"
    // sends the whole session as one file instead. (New keys, so everyone starts off.)
    @Published var fcpImportTakes: Bool { didSet { UserDefaults.standard.set(fcpImportTakes, forKey: "fcpImportEachTake") } }
    @Published var fcpAutoTimeline: Bool { didSet { UserDefaults.standard.set(fcpAutoTimeline, forKey: "fcpRebuildOnKeep") } }
    /// A rough cut is on its way to Final Cut; more clicks are ignored until it's there.
    @Published private(set) var roughCutSending = false
    @Published private(set) var fcpLibrary: URL?
    /// Final Cut copies each take into the library on import (so AutoKam's copy can be deleted).
    @Published var fcpCopyMedia: Bool { didSet { UserDefaults.standard.set(fcpCopyMedia, forKey: "fcpCopyMedia") } }
    @Published private(set) var projects: [ProjectSummary] = []
    /// A project now fully in the Final Cut library — ask whether to delete AutoKam's copy.
    @Published var offerDelete: ProjectSummary?
    @Published private(set) var fcpStatus: String?
    @Published var captionTakes: Bool { didSet { UserDefaults.standard.set(captionTakes, forKey: "captionTakes") } }
    /// Write a caption file (.srt) next to each video. Off by default: captions still drive search,
    /// splits, chapters and repeat notices, but no .srt lands beside the videos.
    /// Put a chapter marker at the start of each part in the rough cut (and list them in
    /// "Chapters and ad breaks.txt"). Off unless she turns it on.
    @Published var chapterMarkers: Bool { didSet { UserDefaults.standard.set(chapterMarkers, forKey: "chapterMarkers") } }
    /// How product photos (standard, SDR pictures) go into an HDR rough cut: converted to HDR
    /// by Final Cut (the default), or left as they are.
    @Published var photoHDR: FinalCut.PhotoHDR { didSet { UserDefaults.standard.set(photoHDR.rawValue, forKey: "photoHDR") } }
    /// Where the product card goes in the picture (0-1, from the top left), set in Settings >
    /// Final Cut, where she moves and scales it. The whole card fits inside, from its top-left
    /// corner, never cut or cropped.
    @Published var overlayBox: CGRect { didSet { Self.saveBox(overlayBox, "overlayBox") } }
    /// Her default (Dec 23): the left third, a small margin from the left and top edges
    /// (2% of the frame's height on both, for a 16:9 frame), to two thirds of the height.
    static let defaultOverlayBox = CGRect(x: 0.02 * 9 / 16, y: 0.02, width: 1.0 / 3 - 0.02 * 9 / 16, height: 2.0 / 3 - 0.02)

    private static func saveBox(_ box: CGRect, _ key: String) {
        UserDefaults.standard.set([box.minX, box.minY, box.width, box.height].map { Double($0) }, forKey: key)
    }

    private static func loadBox(_ key: String) -> CGRect {
        guard let v = UserDefaults.standard.array(forKey: key) as? [Double], v.count == 4, v[2] > 0.01, v[3] > 0.01 else {
            return defaultOverlayBox
        }
        return CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
    }

    func resetOverlayBox() {
        overlayBox = Self.defaultOverlayBox
    }

    /// A frame from the latest take (for drawing the boxes over). nil with no take on this Mac.
    func latestFrame() async -> CGImage? {
        guard let path = takes.filter({ $0.saved && $0.finalPath != nil }).max(by: { $0.info.createdAt < $1.info.createdAt })?.finalPath
        else { return nil }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: path)))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)
        return try? await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image
    }
    @Published var writeCaptionFiles: Bool {
        didSet {
            UserDefaults.standard.set(writeCaptionFiles, forKey: "writeCaptionFiles")
            if writeCaptionFiles && !oldValue { for take in takes { writeCaptionFiles(for: take) } }
        }
    }
    @Published var captionEngine: Transcriber.Engine { didSet { UserDefaults.standard.set(captionEngine.rawValue, forKey: "captionEngine") } }
    @Published private(set) var captionStatus: String?
    private var captioning = Set<UUID>()
    private var lookingUp = Set<UUID>()
    /// The newest product lookup per take. An older one still running, or one she has since
    /// overruled by typing the product in herself, doesn't write its answer.
    private var lookupRun: [UUID: Int] = [:]
    @Published var lookUpProducts: Bool {
        didSet { UserDefaults.standard.set(lookUpProducts, forKey: "lookUpProducts") }
    }
    /// Mac View: the iPhone's live picture in this window. Off: nothing is shown and the phone
    /// sends no pictures at all (no live view, no picture copies, no close-ups).
    @Published var macView: Bool {
        didSet {
            UserDefaults.standard.set(macView, forKey: "macView")
            if !macView { preview = nil }
            if macView != oldValue { broadcast(.macView(on: macView)) }
            updateLiveViewWanted()
        }
    }
    /// Shop sites searched for ingredient lists, in order.
    @Published var shopDomains: [String] { didSet { UserDefaults.standard.set(shopDomains, forKey: "shopDomains") } }
    /// Listen while she films for a line said twice after a pause, and tell her on the phone.
    /// Her notes to read on the phone while filming, one paragraph per part.
    @Published var notes: String {
        didSet {
            UserDefaults.standard.set(notes, forKey: "filmingNotes")
            guard !notesFromPhone else { return }
            notesSendWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.broadcast(.notes(text: self.notes))
            }
            notesSendWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
        }
    }
    private var notesFromPhone = false
    private var notesSendWork: DispatchWorkItem?
    @Published var noticeRepeats: Bool {
        didSet {
            UserDefaults.standard.set(noticeRepeats, forKey: "noticeRepeats")
        }
    }
    /// The last line she seemed to say twice (shown here for a few seconds).
    @Published private(set) var repeatNote: String?
    private var repeatNoteWork: DispatchWorkItem?
    /// Reads the phone's picture and her face for it, so the phone only films, focuses and
    /// reads her hand signs.
    private let phoneWork = PhoneWork()
    /// When she held something up in each take (seconds in), from the phone's hand reading.
    /// The product is found from those frames of the take's file once it arrives.
    private var shownAt: [UUID: [Double]] = [:]
    /// The take being filmed right now, if any.
    private var filmingTake: UUID?
    private var roughCutWaiting: String?
    /// Something changed (a keep landed) while a rough cut was on its way: this session's rough
    /// cut is sent again once that one is there.
    private var roughCutAgain: String?
    let fcpInstalled = FinalCut.isInstalled
    /// False only when this Mac's Final Cut is known to be too old to convert photos to HDR.
    let fcpConvertsPhotos = FinalCut.readsColorConform
    private var displayAwake: NSObjectProtocol?
    private var appObservers: [NSObjectProtocol] = []

    private var listener: NWListener?
    private var peers: [PeerConnection] = []
    /// Each phone's main connection (its hello says a role other than "files"). The phone also
    /// opens a second connection only for take files; commands and settings never go there, or
    /// the phone would get each one twice.
    private var phonePeers: [PeerConnection] = []
    private var handles: [UUID: FileHandle] = [:]
    private var finalizing = Set<UUID>()
    private var filingGood = Set<UUID>()
    private var activity: NSObjectProtocol?
    private var scopedURL: URL?
    /// Folders she chose before (older AutoKam folders, sessions opened from elsewhere): kept
    /// open so the clips in them still play and send.
    private var extraScopedURLs: [URL] = []
    /// Sessions that live somewhere other than the AutoKam folder (opened with Open Session…,
    /// or left behind in an AutoKam folder she used before). New takes for them go there too.
    private var sessionFolders: [String: URL] = [:]
    /// Old session name → new one, so takes the phone still has under the old name land in
    /// the renamed folder.
    private var renamedSessions: [String: String] = UserDefaults.standard.dictionary(forKey: "renamedSessions") as? [String: String] ?? [:]
    private var sessionFileWork: DispatchWorkItem?
    private let sessionFileQueue = DispatchQueue(label: "AutoKam.sessionFiles", qos: .utility)
    /// What each session file last held (by folder), so unchanged files aren't rewritten.
    private var lastSessionFile: [String: Data] = [:]

    /// The real home folder (NSHomeDirectory() points into the sandbox container).
    static let homeDirectory: String = getpwuid(getuid()).flatMap { String(validatingUTF8: $0.pointee.pw_dir) } ?? NSHomeDirectory()

    private static let defaultRoot: URL = {
        URL(fileURLWithPath: homeDirectory).appendingPathComponent("Movies/AutoKam", isDirectory: true)
    }()

    private var storeURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = support.appendingPathComponent("AutoKam", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("takes.json")
    }

    init() {
        let defaults = UserDefaults.standard
        fcpImportTakes = defaults.object(forKey: "fcpImportEachTake") as? Bool ?? false
        fcpCopyMedia = defaults.object(forKey: "fcpCopyMedia") as? Bool ?? true
        fcpAutoTimeline = defaults.object(forKey: "fcpRebuildOnKeep") as? Bool ?? false
        captionTakes = defaults.object(forKey: "captionTakes") as? Bool ?? true
        writeCaptionFiles = defaults.object(forKey: "writeCaptionFiles") as? Bool ?? false
        chapterMarkers = defaults.object(forKey: "chapterMarkers") as? Bool ?? false
        // Her rule (Dec 23): photos go in at 100% HLG. 75% was the old default, so a Mac on it
        // moves to 100% once; a later pick in Settings stands.
        if !defaults.bool(forKey: "photoHDR100"), defaults.string(forKey: "photoHDR") == FinalCut.PhotoHDR.standard.rawValue {
            defaults.set(FinalCut.PhotoHDR.bright.rawValue, forKey: "photoHDR")
        }
        defaults.set(true, forKey: "photoHDR100")
        photoHDR = FinalCut.PhotoHDR(rawValue: defaults.string(forKey: "photoHDR") ?? "") ?? .bright
        // A new setting: build 40's two separate boxes (photoBox, ingredientsBox) don't carry over.
        overlayBox = Self.loadBox("overlayBox")
        // Dec 2026: chapter markers and .srt caption files off on every Mac once, also where
        // they'd been turned on. She can turn them back on in Settings.
        if !defaults.bool(forKey: "chaptersAndCaptionFilesOffDec2026") {
            defaults.set(true, forKey: "chaptersAndCaptionFilesOffDec2026")
            chapterMarkers = false
            writeCaptionFiles = false
            defaults.set(false, forKey: "chapterMarkers")
            defaults.set(false, forKey: "writeCaptionFiles")
        }
        captionEngine = Transcriber.Engine(rawValue: defaults.string(forKey: "captionEngine") ?? "") ?? .whisper
        lookUpProducts = defaults.object(forKey: "lookUpProducts") as? Bool ?? true
        shopDomains = defaults.stringArray(forKey: "shopDomains") ?? ProductFinder.defaultDomains
        noticeRepeats = defaults.object(forKey: "noticeRepeats") as? Bool ?? true
        macView = defaults.object(forKey: "macView") as? Bool ?? true
        notes = defaults.string(forKey: "filmingNotes") ?? ""
        if let bookmark = defaults.data(forKey: "fcpLibraryBookmark") {
            var stale = false
            fcpLibrary = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale)
        }
        sessionName = defaults.string(forKey: "sessionName") ?? Self.newSessionName()
        rootURL = Self.defaultRoot
        if let bookmark = defaults.data(forKey: "rootBookmark") {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope,
                                  relativeTo: nil, bookmarkDataIsStale: &stale) {
                if url.startAccessingSecurityScopedResource() { scopedURL = url }
                rootURL = url
            }
        }
        openPastFolders()
        loadTakes()
        mergeSessionFiles()
        // Sessions from before session files get theirs now.
        scheduleSessionFiles()
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep],
                                                         reason: "Receiving takes from iPhone")
        startListening()
        keepDisplayAwakeWhileInFront()
        watchWindowShowing()
    }

    /// While AutoKam is the frontmost app the display doesn't sleep.
    private func keepDisplayAwakeWhileInFront() {
        let center = NotificationCenter.default
        appObservers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.displayAwake == nil else { return }
            self.displayAwake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated],
                                                                      reason: "AutoKam is in front")
        })
        appObservers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, let token = self.displayAwake else { return }
            ProcessInfo.processInfo.endActivity(token)
            self.displayAwake = nil
        })
    }

    // MARK: - How much live view the phone sends

    /// Whether an AutoKam window is on screen (not hidden, minimized or covered).
    private var windowShowing = true
    private var sentLiveView: Double?? = .none

    /// nil: the phone's own setting (the window is on screen and Mac View is on). Otherwise
    /// none: products are found from the take's file, not the live view.
    private var liveViewWanted: Double? {
        macView && windowShowing ? nil : 0
    }

    private func updateLiveViewWanted() {
        let wanted = liveViewWanted
        if case let .some(sent) = sentLiveView, sent == wanted { return }
        sentLiveView = .some(wanted)
        broadcast(.liveViewWanted(fps: wanted))
    }

    private func watchWindowShowing() {
        let center = NotificationCenter.default
        let names: [Notification.Name] = [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                                          NSWindow.didDeminiaturizeNotification, NSApplication.didHideNotification,
                                          NSApplication.didUnhideNotification, NSWindow.willCloseNotification]
        for name in names {
            appObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // Closing takes effect after the notification.
                DispatchQueue.main.async { self?.checkWindowShowing() }
            })
        }
    }

    private func checkWindowShowing() {
        let showing = !NSApp.isHidden && NSApp.windows.contains { window in
            window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
                && !(window is NSPanel) && window.styleMask.contains(.titled)
        }
        guard showing != windowShowing else { return }
        windowShowing = showing
        updateLiveViewWanted()
    }

    // MARK: - Final Cut Pro

    func chooseFinalCutLibrary() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.treatsFilePackagesAsDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Use This Library"
        panel.message = "Choose the Final Cut Pro library (.fcpbundle) takes should go into."
        panel.directoryURL = URL(fileURLWithPath: Self.homeDirectory).appendingPathComponent("Movies")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard url.pathExtension == "fcpbundle" else {
            fcpStatus = "That isn't a Final Cut library (.fcpbundle)."
            return
        }
        if let bookmark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(bookmark, forKey: "fcpLibraryBookmark")
        }
        fcpLibrary = url
        fcpStatus = "Takes will go into \(url.deletingPathExtension().lastPathComponent)."
        flushImports() // anything that was waiting goes in now
    }

    /// How long the photo and its ingredients stay up (the list's length before; the photo had 4 s).
    private static let overlaySeconds = 8.0

    private func finalCutClip(_ take: ReceivedTake, useGoodCopy: Bool) -> FinalCut.Clip? {
        guard let path = useGoodCopy ? (take.goodPath ?? take.finalPath) : take.finalPath else { return nil }
        // Her layout (Dec 23): one card, the product on the left and its whole ingredient list
        // beside it, from when she mentions the product, in the box set in Settings. A photo
        // that's already a finished card goes in as it is.
        let area = overlayBox
        let mention = take.product?.mentionAt ?? 0
        // Her ask (Dec 23): a clip can have as many pictures as she puts on it.
        let paths = photoPaths(on: take)
        var photos: [FinalCut.Photo] = []
        for photoPath in paths {
            let original = URL(fileURLWithPath: photoPath)
            let held = heldPhotos.first { Self.samePath($0.path, original) }
            // One picture: as before. Several: each with its own product's list (the take's
            // own list only for the picture of that product).
            let ownList = held?.ingredients.flatMap { $0.isEmpty ? nil : $0 }
            let takeList = take.product.flatMap { $0.ingredients.isEmpty ? nil : $0.ingredients }
            let isTakeProduct = held.map { $0.name == take.product?.name } ?? true
            let list = paths.count == 1 ? (takeList ?? ownList) : (ownList ?? (isTakeProduct ? takeList : nil))
            let folder = sessionDirectory(for: take.info.session).appendingPathComponent("Product Cards", isDirectory: true)
            let still = ProductCard.still(for: original, ingredients: list, isCard: held?.isCard == true, folder: folder)
            // Her rule (Dec 23): it pops in at each place its name is said in this clip that's
            // picked (by itself when it's the only place, or by her). None: it stays on the clip
            // but doesn't show. (A picture put on before Photos kept its list
            // has no name: it shows from when the take's product comes up, as before.)
            let starts = held.map { shownTimes(of: $0, on: take) } ?? [mention]
            for start in starts {
                photos.append(FinalCut.Photo(url: still, start: start, duration: Self.overlaySeconds, box: area))
            }
        }
        var overlay: FinalCut.Overlay?
        // With no photo, the list goes in the same box as text.
        if paths.isEmpty, let product = take.product, !product.ingredients.isEmpty {
            overlay = FinalCut.Overlay(title: product.name, text: product.ingredients,
                                       start: mention, duration: Self.overlaySeconds, box: area)
        }
        return FinalCut.Clip(url: URL(fileURLWithPath: path), name: take.info.displayName,
                             uid: take.id.uuidString + (useGoodCopy && take.goodPath != nil ? "-good" : ""),
                             segment: take.info.segment, good: take.info.good, captions: take.captions ?? [],
                             overlay: overlay, photos: photos)
    }

    /// Every saved take of a session grouped by segment (segments in order, takes oldest to
    /// latest). Kept takes use their trimmed copy.
    /// `only`: just these takes (Append from last send).
    private func roughCutSegments(for session: String, only: Set<UUID>? = nil) -> [[FinalCut.Clip]] {
        let saved = takes.filter { $0.info.session == session && $0.saved && $0.finalPath != nil && $0.info.damaged != true
            && (only?.contains($0.id) ?? true) }
            .sorted { $0.info.createdAt < $1.info.createdAt }
        var bySegment: [Int: [ReceivedTake]] = [:]
        var loose: [[ReceivedTake]] = []
        for take in saved {
            if let segment = take.info.segment {
                bySegment[segment, default: []].append(take)
            } else {
                loose.append([take])
            }
        }
        let parts = FilmingNotes.parts(notes)
        let markers = chapterMarkers
        func chapter(_ n: Int) -> String? {
            guard markers else { return nil }
            guard n >= 1, n <= parts.count else { return "Part \(n)" }
            let line = parts[n - 1].components(separatedBy: "\n").first?.trimmingCharacters(in: .whitespaces) ?? ""
            guard !line.isEmpty else { return "Part \(n)" }
            if line.count <= 50 { return line }
            let cut = line.prefix(50)
            return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "…"
        }
        var result: [[FinalCut.Clip]] = []
        var nextPart = 1
        /// A take split into parts: one clip per part, each starting the next chapter.
        func splitParts(_ clip: FinalCut.Clip, at points: [Double], segment: Int) -> [FinalCut.Clip] {
            let bounds: [Double] = [0] + points
            var pieces: [FinalCut.Clip] = []
            for k in bounds.indices {
                var piece = clip
                piece.from = bounds[k] == 0 ? nil : bounds[k]
                piece.to = k + 1 < bounds.count ? bounds[k + 1] : nil
                piece.chapter = chapter(max(segment, nextPart))
                nextPart = max(segment, nextPart) + 1
                pieces.append(piece)
            }
            return pieces
        }
        for segment in bySegment.keys.sorted() {
            let group = bySegment[segment] ?? []
            // A take split into parts: each part is its own section (the other takes of that
            // segment stay together as before).
            if let split = group.last(where: { !($0.splits ?? []).isEmpty }),
               let clip = finalCutClip(split, useGoodCopy: split.info.good) {
                var rest = group.filter { $0.id != split.id }.compactMap { finalCutClip($0, useGoodCopy: $0.info.good) }
                for (k, piece) in splitParts(clip, at: split.splits ?? [], segment: segment).enumerated() {
                    // The split take's first part goes last in its section: Final Cut gets the
                    // last kept take, otherwise the last one, as the pick, and the parts that
                    // follow are this take's. The other tries carry the same chapter.
                    if k == 0 { for i in rest.indices { rest[i].chapter = piece.chapter } }
                    result.append(k == 0 && !rest.isEmpty ? rest + [piece] : [piece])
                }
                continue
            }
            var clips = group.compactMap { finalCutClip($0, useGoodCopy: $0.info.good) }
            guard !clips.isEmpty else { continue }
            for i in clips.indices { clips[i].chapter = chapter(max(segment, nextPart)) }
            nextPart = max(segment, nextPart) + 1
            result.append(clips)
        }
        for group in loose {
            guard let take = group.first, let clip = finalCutClip(take, useGoodCopy: take.info.good) else { continue }
            let points = take.splits ?? []
            guard !points.isEmpty else { result.append([clip]); continue }
            for piece in splitParts(clip, at: points, segment: 0) { result.append([piece]) }
        }
        // Her rule (Dec 23): nothing trims a take's start by speech. Each take starts at the top
        // of its file, which is the moment the count ended.
        return result
    }

    /// "Chapters and ad breaks.txt" in the session folder: the rough cut's chapter and ad-break
    /// markers as times, for YouTube Studio. They're rough-cut times; after editing, the same
    /// markers in Final Cut's timeline index show where they ended up.
    private static func writeMarks(_ marks: FinalCut.TimelineMarks, cut: String, to folder: URL) {
        func time(_ t: Double) -> String {
            let s = Int(t.rounded(.down))
            return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
        }
        var text = "\(cut)\n\nThese times are for the rough cut as AutoKam sent it. After you edit, read the same markers in Final Cut (Timeline Index, Tags) for the new times.\n"
        if !marks.chapters.isEmpty {
            text += "\nChapters (paste into the YouTube description; the first must be 0:00):\n"
            for c in marks.chapters { text += "\(time(c.at)) \(c.name)\n" }
        }
        if !marks.adBreaks.isEmpty {
            text += "\nPossible ad breaks (YouTube Studio > Monetization > Ad breaks; mid-roll ads are for monetized videos of 8 minutes or more):\n"
            for a in marks.adBreaks { text += "\(time(a.at))  \(a.why.replacingOccurrences(of: "Ad break? ", with: ""))\n" }
        }
        try? text.write(to: folder.appendingPathComponent("Chapters and ad breaks.txt"), atomically: true, encoding: .utf8)
    }

    // MARK: - Split into parts (trial)

    /// Suggests where a long take divides into parts, from the pauses in its captions: as many
    /// parts as her notes have when there are notes, otherwise at the clear pauses. Nothing is
    /// cut; only the rough cut uses it, and Undo Split puts it back.
    @discardableResult
    func splitIntoParts(_ take: ReceivedTake) -> String {
        guard let i = index(take.id) else { return "" }
        guard let lines = takes[i].captions, lines.count >= 2 else {
            fcpStatus = "Split into Parts needs the take's captions first (Captions on, then wait for them)."
            return fcpStatus ?? ""
        }
        let end = takes[i].info.good ? (takes[i].info.trimEnd ?? takes[i].info.duration) : takes[i].info.duration
        let sorted = lines.sorted { $0.start < $1.start }
        // Each pause: where the next line starts (just before she speaks), and how long it was.
        let pauses = zip(sorted, sorted.dropFirst()).compactMap { a, b -> (at: Double, gap: Double)? in
            let gap = b.start - a.end
            let at = max(a.end, b.start - 0.25)
            return gap >= 1.2 && at > 10 && at < end - 10 ? (at, gap) : nil
        }
        let wanted = FilmingNotes.parts(notes).count
        let byLength = pauses.sorted { $0.gap > $1.gap }
        var chosen: [Double] = []
        if wanted >= 2 {
            for p in byLength where chosen.count < wanted - 1 && !chosen.contains(where: { abs($0 - p.at) < 20 }) {
                chosen.append(p.at)
            }
        } else {
            for p in byLength where p.gap >= 2.5 && !chosen.contains(where: { abs($0 - p.at) < 45 }) {
                chosen.append(p.at)
            }
        }
        guard !chosen.isEmpty else {
            fcpStatus = "No clear pauses in \(take.info.displayName), so it stays one part."
            return fcpStatus ?? ""
        }
        takes[i].splits = chosen.sorted()
        persist()
        fcpStatus = "\(take.info.displayName) splits into \(chosen.count + 1) parts in the rough cut. The file isn't cut, and Undo Split puts it back."
        return fcpStatus ?? ""
    }

    func undoSplit(_ take: ReceivedTake) {
        guard let i = index(take.id) else { return }
        takes[i].splits = nil
        persist()
    }

    /// Times a failed transcription is tried before the take is left without words.
    private static let captionTries = 3

    /// Transcribes a take on this Mac, stores the caption lines and writes an .srt next to it.
    /// The words are only for timing the product photo and matching photos to takes; nothing
    /// is cut by them. A failed try is tried again (`captionTries` in all).
    private func caption(_ id: UUID, attempt: Int = 1) {
        guard captionTakes, let take = takes.first(where: { $0.id == id }), take.captions == nil,
              let path = take.finalPath else {
            // No captions to make (they're off): the product lookup reads the take's pictures,
            // so it still runs. It checks its own switch and that the take has a file.
            findProduct(id)
            matchHeldPhotos()
            return
        }
        captioning.insert(id)
        let url = URL(fileURLWithPath: path)
        Task {
            let engine = await MainActor.run { self.captionEngine }
            let heard = await Transcriber.transcribe(url, engine: engine) { message in
                Task { @MainActor in self.captionStatus = message }
            }
            // "Cam next" and the like are for the camera, not the captions.
            let lines = heard?.compactMap { line -> Transcriber.Line? in
                var line = line
                line.text = VoiceCommand.strip(line.text)
                return line.text.isEmpty ? nil : line
            }
            await MainActor.run {
                let name = self.takes.first(where: { $0.id == id })?.info.displayName ?? "A take"
                if heard == nil, attempt < Self.captionTries {
                    // It failed (not "no words"): try again shortly. The take stays waiting.
                    self.captionStatus = "Couldn't read the words in \(name) (try \(attempt) of \(Self.captionTries)). Trying again."
                    DispatchQueue.main.asyncAfter(deadline: .now() + 20 * Double(attempt)) { [weak self] in
                        self?.captioning.remove(id)
                        self?.caption(id, attempt: attempt + 1)
                    }
                    return
                }
                if heard == nil {
                    self.captionStatus = "Couldn't read the words in \(name) after \(Self.captionTries) tries, so no picture's name can be heard in it and none show there."
                }
                self.captioning.remove(id)
                if let j = self.index(id) {
                    self.takes[j].captions = lines ?? []
                    self.writeCaptionFiles(for: self.takes[j])
                    self.persist()
                    self.checkRepeats(self.takes[j])
                }
                self.findProduct(id)
                self.matchHeldPhotos()
                self.sendWaitingRoughCut()
            }
        }
    }

    /// A line she said again after a pause, found in the take's captions once its file has
    /// arrived (nothing listens live). Shown here and on the phone for a few seconds.
    private func checkRepeats(_ take: ReceivedTake) {
        guard noticeRepeats, let lines = take.captions, lines.count >= 2 else { return }
        var words: [String] = []
        var marks: [Int] = []
        var lastEnd: Double?
        for line in lines {
            // A new line after at least 0.7 s of quiet: where she may have started over.
            if let end = lastEnd, line.start - end >= 0.7 { marks.append(words.count) }
            words += line.text.split(separator: " ").map(String.init)
            lastEnd = line.end
        }
        guard let line = marks.lazy.compactMap({ RepeatListener.repeated(words, from: $0) }).first else { return }
        let name = take.info.displayName
        broadcast(.repeatNotice(line: line))
        repeatNoteWork?.cancel()
        repeatNote = "\(name) has a line said twice: \u{201C}\(line)\u{201D}"
        let work = DispatchWorkItem { [weak self] in self?.repeatNote = nil }
        repeatNoteWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }

    /// The .srt files next to a take's video (and its trimmed copy), only when that setting is on.
    private func writeCaptionFiles(for take: ReceivedTake) {
        guard writeCaptionFiles, let lines = take.captions, !lines.isEmpty else { return }
        if let path = take.finalPath {
            let srt = URL(fileURLWithPath: path).deletingPathExtension().appendingPathExtension("srt")
            if !FileManager.default.fileExists(atPath: srt.path) {
                try? Transcriber.srt(lines).write(to: srt, atomically: true, encoding: .utf8)
            }
        }
        if let goodPath = take.goodPath {
            let srt = URL(fileURLWithPath: goodPath).deletingPathExtension().appendingPathExtension("srt")
            let end = take.info.trimEnd ?? .infinity
            let kept = lines.filter { $0.start < end }.map { Transcriber.Line(start: $0.start, end: min($0.end, end), text: $0.text) }
            if !kept.isEmpty, !FileManager.default.fileExists(atPath: srt.path) {
                try? Transcriber.srt(kept).write(to: srt, atomically: true, encoding: .utf8)
            }
        }
    }

    /// Captions or a product lookup still running for this take.
    private func isBusy(_ id: UUID) -> Bool { captioning.contains(id) || lookingUp.contains(id) }

    private func sendWaitingRoughCut() {
        if let session = roughCutWaiting,
           !takes.contains(where: { $0.info.session == session && isBusy($0.id) }) {
            roughCutWaiting = nil
            sendRoughCut(session: session)
        }
    }

    // MARK: - Products and ingredients

    /// Works out which product the take is about and looks up its ingredients.
    private func findProduct(_ id: UUID, name: String? = nil, upc: String? = nil) {
        guard let i = index(id), let path = takes[i].finalPath else { return }
        guard name != nil || upc != nil || (lookUpProducts && takes[i].product == nil) else { return }
        lookingUp.insert(id)
        lookupRun[id, default: 0] += 1
        let run = lookupRun[id]
        // Looking the same product up again (by name or UPC) keeps where she mentions it.
        let mentioned = takes[i].product?.mentionAt
        takes[i].productNote = upc != nil ? "Looking up UPC \(upc!)…" : name == nil ? "Looking for the product…" : "Looking up \(name!)…"
        let url = URL(fileURLWithPath: path)
        let transcript = takes[i].captions ?? []
        let domains = shopDomains
        let moments = shownAt[id] ?? []
        let zone = takes[i].info.productZone.flatMap { z in z.count == 4 ? CGRect(x: z[0], y: z[1], width: z[2], height: z[3]) : nil }
        let older = (takes[i].shots ?? []).compactMap { ProductFinder.sighting(fromJPEG: URL(fileURLWithPath: $0.path), at: $0.at) }
        Task {
            // Frames from the take's own file, a second after each time she held something up
            // (none: identify() picks frames where she names the product).
            var shots = older
            if shots.isEmpty {
                for moment in moments.prefix(3) {
                    if let frame = await ProductFinder.frame(of: url, at: moment + 1.0, zone: zone) { shots.append(frame) }
                }
            }
            let keys = SearchKeys.load()
            var found: ProductFinder.Identified?
            var note: String?
            if let upc {
                if let hit = await ProductFinder.lookUpBarcode(upc) {
                    found = ProductFinder.Identified(name: hit.name, at: mentioned ?? transcript.first?.start ?? 0, pages: hit.page.map { [$0] } ?? [],
                                                     ingredients: hit.ingredients, source: hit.page?.absoluteString, upc: hit.upc)
                } else {
                    note = "No product found for UPC \(upc)"
                }
            } else if let name {
                found = ProductFinder.Identified(name: name, at: mentioned ?? transcript.first?.start ?? 0, pages: [])
            } else {
                found = await ProductFinder.identify(transcript: transcript, sightings: shots, movie: url, keys: keys, zone: zone)
            }
            var info: ProductInfo?
            if let found, let ingredients = found.ingredients, !ingredients.isEmpty {
                info = ProductInfo(name: found.name, ingredients: ingredients, source: found.source, mentionAt: found.at)
                note = found.source.flatMap { URL(string: $0)?.host }.map { "Ingredients from \($0)" }
            } else if let found {
                if var hit = await ProductFinder.lookUp(found.name, domains: domains, keys: keys, hintPages: found.pages) {
                    hit.mentionAt = found.at
                    info = hit
                    note = hit.source.flatMap { URL(string: $0)?.host }.map { "Ingredients from \($0)" }
                } else {
                    info = ProductInfo(name: found.name, ingredients: "", source: nil, mentionAt: found.at)
                    note = "Ingredients not found — Edit to add them"
                }
            }
            info?.upc = found?.upc
            if let code = found?.upc, let text = note { note = "UPC \(code) · \(text)" }
            let keepOld = upc != nil && info == nil // a UPC that found nothing leaves the product as it was
            let result = info
            let message = note
            await MainActor.run {
                // A newer lookup for this take, or a product she typed in herself since, wins:
                // this answer is dropped.
                guard self.lookupRun[id] == run else { return }
                self.lookingUp.remove(id)
                if let j = self.index(id) {
                    if !keepOld { self.takes[j].product = result }
                    self.takes[j].productNote = message
                    self.persist()
                }
                // A photo held for this product can go on the take now, and give it the
                // ingredients the take's own lookup didn't find.
                self.matchHeldPhotos()
                if let photo = self.heldPhotos.first(where: { $0.takes.contains(id) }) { self.giveIngredients(photo, to: id) }
                self.sendWaitingRoughCut()
            }
        }
    }

    /// Look the product up again, optionally under a name she typed.
    func lookUpAgain(_ take: ReceivedTake, name: String?) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        findProduct(take.id, name: (trimmed?.isEmpty ?? true) ? take.product?.name : trimmed)
    }

    /// Look a product up by the number under its barcode.
    func lookUpUPC(_ take: ReceivedTake, code: String) {
        let digits = code.filter(\.isNumber)
        guard digits.count >= 8 else { return }
        findProduct(take.id, upc: digits)
    }

    /// She edited the product name or ingredients by hand.
    func setProduct(_ take: ReceivedTake, name: String, ingredients: String) {
        guard let i = index(take.id) else { return }
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if n.isEmpty && ingredients.isEmpty {
            takes[i].product = nil
            takes[i].productNote = nil
        } else {
            var product = takes[i].product ?? ProductInfo(name: n, ingredients: "", source: nil, mentionAt: nil)
            product.name = n
            product.ingredients = ingredients.trimmingCharacters(in: .whitespacesAndNewlines)
            takes[i].product = product
            takes[i].productNote = "Edited by hand"
        }
        // A lookup still running for this take would write over what she just typed: drop it.
        let wasLookingUp = lookingUp.remove(take.id) != nil
        if wasLookingUp { lookupRun[take.id, default: 0] += 1 }
        persist()
        if wasLookingUp { sendWaitingRoughCut() }
    }

    // MARK: - Product photos

    @Published private(set) var photoNote: String?

    /// Photos dropped in for any session, held until their take is filmed. Kept on disk.
    @Published private(set) var heldPhotos: [HeldPhoto] = {
        guard let data = UserDefaults.standard.data(forKey: "heldPhotos"),
              let saved = try? JSONDecoder().decode([HeldPhoto].self, from: data) else { return [] }
        return saved
    }()
    /// Goes up each time photos are dropped, so the screen opens the photo window.
    @Published private(set) var photoWindowRequest = 0
    /// The take shown in the Preview window.
    @Published var previewTake: UUID?
    /// Her picture library (Dec 23): kept on disk, carried to every video.
    @Published private(set) var library: [LibraryPicture] = {
        guard let data = UserDefaults.standard.data(forKey: "pictureLibrary"),
              let saved = try? JSONDecoder().decode([LibraryPicture].self, from: data) else { return [] }
        return saved
    }()

    private func saveLibrary() {
        if let data = try? JSONEncoder().encode(library) { UserDefaults.standard.set(data, forKey: "pictureLibrary") }
    }

    /// The library's folder, inside the app's own storage.
    private static var libraryFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Picture Library", isDirectory: true)
    }

    /// Saves one of a session's pictures to the library with her keywords (the picture's name
    /// is one). Its ingredients go with it. The session's picture becomes the library's.
    @discardableResult
    func saveToLibrary(_ photoID: UUID, keywords: [String]) -> UUID? {
        guard let i = heldIndex(photoID) else { return nil }
        let photo = heldPhotos[i]
        if let id = photo.libraryID, let j = library.firstIndex(where: { $0.id == id }) {
            library[j].keywords = Self.cleanKeywords(keywords)
            saveLibrary()
            return id
        }
        try? FileManager.default.createDirectory(at: Self.libraryFolder, withIntermediateDirectories: true)
        let source = URL(fileURLWithPath: photo.path)
        let copy = Self.uniqueURL(in: Self.libraryFolder, name: source.deletingPathExtension().lastPathComponent,
                                  ext: source.pathExtension.lowercased())
        guard (try? FileManager.default.copyItem(at: source, to: copy)) != nil else { return nil }
        let item = LibraryPicture(path: copy.path, name: photo.name, keywords: Self.cleanKeywords(keywords),
                                  ingredients: photo.ingredients, ingredientsSource: photo.ingredientsSource,
                                  upc: photo.upc, isCard: photo.isCard)
        library.append(item)
        saveLibrary()
        heldPhotos[i].libraryID = item.id
        heldPhotos[i].keywords = item.keywords.filter { $0 != photo.name }
        saveHeldPhotos()
        matchHeldPhotos()
        return item.id
    }

    /// Her library window (Dec 24): pictures dropped there go into the library. Each is read
    /// the same way as one dropped into Photos (barcode, label, card), and its ingredients are
    /// looked up when its product is named. Not identified: its name is the file's name.
    func addToLibrary(_ urls: [URL]) {
        try? FileManager.default.createDirectory(at: Self.libraryFolder, withIntermediateDirectories: true)
        let pictures = urls.filter { ProductCard.isPicture($0) }
        let refused = urls.filter { !pictures.contains($0) }.map(\.lastPathComponent)
        if !refused.isEmpty { libraryNote = "This Mac can't open \(refused.joined(separator: ", ")) as a picture." }
        for url in pictures {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let copy = Self.uniqueURL(in: Self.libraryFolder, name: url.deletingPathExtension().lastPathComponent,
                                      ext: url.pathExtension.lowercased())
            guard (try? FileManager.default.copyItem(at: url, to: copy)) != nil else {
                libraryNote = "Couldn't copy \(url.lastPathComponent) into the library."
                continue
            }
            let item = LibraryPicture(path: copy.path, name: url.deletingPathExtension().lastPathComponent)
            library.append(item)
            saveLibrary()
            identifyLibrary(item.id)
        }
    }

    /// Ids of library pictures still being read or looked up.
    @Published private(set) var libraryReading: Set<UUID> = []
    @Published var libraryNote: String?

    private func identifyLibrary(_ id: UUID) {
        guard let item = library.first(where: { $0.id == id }) else { return }
        libraryReading.insert(id)
        let url = URL(fileURLWithPath: item.path)
        let domains = shopDomains
        Task {
            let result = await ProductFinder.identifyPhoto(url)
            var list = result.ingredients
            var source = result.source
            if let name = result.name, list == nil || list?.isEmpty == true, !result.isCard,
               let info = await ProductFinder.lookUp(name, domains: domains, keys: SearchKeys.load()) {
                let found = info.ingredients.trimmingCharacters(in: .whitespacesAndNewlines)
                if !found.isEmpty { list = found; source = info.source }
            }
            await MainActor.run {
                self.libraryReading.remove(id)
                guard let j = self.library.firstIndex(where: { $0.id == id }) else { return }
                // A name she typed while it was being read stays.
                if let name = result.name, self.library[j].name == item.name { self.library[j].name = name }
                if self.library[j].ingredients == nil, let list, !list.isEmpty {
                    self.library[j].ingredients = list
                    self.library[j].ingredientsSource = source
                }
                self.library[j].upc = result.upc ?? self.library[j].upc
                self.library[j].isCard = result.isCard
                self.saveLibrary()
                self.matchHeldPhotos()
            }
        }
    }

    /// Her name for a library picture (one of its triggers). Videos that already have it keep
    /// theirs; new videos get this one.
    func renameLibrary(_ id: UUID, to text: String) {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let j = library.firstIndex(where: { $0.id == id }), library[j].name != name else { return }
        library[j].name = name
        saveLibrary()
        matchHeldPhotos()
    }

    /// Her keywords for a library picture, typed with commas between them.
    func setLibraryKeywords(_ id: UUID, to text: String) {
        guard let j = library.firstIndex(where: { $0.id == id }) else { return }
        let words = Self.cleanKeywords(text.components(separatedBy: ","))
        guard words != library[j].keywords else { return }
        library[j].keywords = words
        saveLibrary()
        matchHeldPhotos()
    }

    /// Takes a picture out of the library (videos that already have it keep their copy).
    func removeFromLibrary(_ id: UUID) {
        guard let j = library.firstIndex(where: { $0.id == id }) else { return }
        let item = library.remove(at: j)
        try? FileManager.default.removeItem(atPath: item.path)
        saveLibrary()
    }

    private static func cleanKeywords(_ words: [String]) -> [String] {
        var seen: [String] = []
        for word in words.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !word.isEmpty && !seen.contains(word) {
            seen.append(word)
        }
        return seen
    }

    /// A library picture joins a session's photos (a copy in its Product Photos folder) once
    /// one of its keywords is said in one of the session's takes, so the grid and the send
    /// pop-up only show the ones that come up. Not where she took it out.
    private func bringInLibrary() {
        guard !library.isEmpty else { return }
        let sessions = Set(takes.filter { $0.saved && $0.info.damaged != true }.map(\.info.session))
        var added = false
        for item in library {
            for session in sessions where !item.removedFrom.contains(session)
                && !heldPhotos.contains(where: { $0.libraryID == item.id && $0.session == session }) {
                let said = takes.contains { $0.info.session == session && $0.saved && $0.info.damaged != true
                    && !Self.saidTimes(item.triggers, in: $0).isEmpty }
                guard said, let copied = copyHeldPhoto(URL(fileURLWithPath: item.path), session: session) else { continue }
                var photo = HeldPhoto(session: session, path: copied.path, fileName: item.name, name: item.name,
                                      words: Array(ProductFinder.photoWords(item.name)))
                photo.found = .typed
                photo.libraryID = item.id
                photo.keywords = item.keywords.filter { $0 != item.name }
                photo.ingredients = item.ingredients
                photo.ingredientsSource = item.ingredientsSource
                photo.upc = item.upc
                photo.isCard = item.isCard
                heldPhotos.append(photo)
                added = true
            }
        }
        if added { saveHeldPhotos() }
    }

    private func saveHeldPhotos() {
        if let data = try? JSONEncoder().encode(heldPhotos) { UserDefaults.standard.set(data, forKey: "heldPhotos") }
    }

    /// This session's held photos, in the order they were dropped.
    var sessionHeldPhotos: [HeldPhoto] { heldPhotos.filter { $0.session == sessionName } }

    /// Videos she drags in (filmed before, or anywhere else) become takes of this session, the
    /// same as filmed ones: listed in the take list, listened to for photo timing and matching,
    /// matched to her photos and sent to Final Cut whole. A copy goes into the session's All
    /// Takes folder; her file is never changed, trimmed or converted.
    func importVideos(_ urls: [URL]) {
        let session = sessionName
        let allDir = sessionDirectory(for: session).appendingPathComponent("All Takes", isDirectory: true)
        try? FileManager.default.createDirectory(at: allDir, withIntermediateDirectories: true)
        var added = 0
        for url in urls {
            let name = url.deletingPathExtension().lastPathComponent
            let destination = Self.uniqueURL(in: allDir, name: name, ext: url.pathExtension.isEmpty ? "mov" : url.pathExtension)
            guard (try? FileManager.default.copyItem(at: url, to: destination)) != nil else { continue }
            let size = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?.int64Value ?? 0
            var info = TakeInfo(id: UUID(), number: 0, session: session, createdAt: Date(), finished: true,
                                totalBytes: size, duration: 0, good: false, trimEnd: nil)
            info.importedName = destination.deletingPathExtension().lastPathComponent
            var take = ReceivedTake(info: info, partialPath: destination.path)
            take.have = size
            take.saved = true
            take.finalPath = destination.path
            takes.append(take)
            added += 1
            let id = info.id
            Task {
                let check = await Remux.inspect(destination)
                await MainActor.run {
                    guard let j = self.index(id) else { return }
                    if check.duration > 0 {
                        self.takes[j].info.duration = check.duration
                        self.takes[j].measuredDuration = check.duration
                    } else {
                        self.takes[j].info.damaged = true
                        self.takes[j].problem = "This Mac can't play this video. The copy is kept in All Takes."
                        self.persist()
                        return
                    }
                    if !check.hasAudio { self.takes[j].problem = "No sound in this video" }
                    self.persist()
                    self.sendTakeToFinalCut(id)
                    self.caption(id)
                }
            }
        }
        persist()
        photoNote = added == 0 ? "Couldn't copy the video" : "\(added) video\(added == 1 ? "" : "s") added as takes"
    }

    /// Photos dragged in. Dropped on a take, they go on that take. Dropped anywhere else (also
    /// before anything is filmed), each is held for the session: it's identified and its
    /// ingredients looked up straight away, and it goes on the take whose product or words
    /// match once that take is on this Mac.
    func addPhotos(_ urls: [URL], to take: ReceivedTake? = nil) {
        // Videos dropped in (old ones she filmed before) become takes of this session.
        let videos = urls.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .movie) == true }
        if !videos.isEmpty { importVideos(videos) }
        let rest = urls.filter { !videos.contains($0) }
        guard !rest.isEmpty else { return }
        // Any picture this Mac can open, whatever its format (read by what the file holds).
        let images = rest.filter { ProductCard.isPicture($0) }
        let refused = rest.filter { !images.contains($0) }.map(\.lastPathComponent)
        guard !images.isEmpty else {
            photoNote = "This Mac can't open \(refused.joined(separator: ", ")) as a picture or a video."
            return
        }
        if !refused.isEmpty { photoNote = "This Mac can't open \(refused.joined(separator: ", ")) as a picture." }
        if let take {
            var placed = false
            for url in images {
                // One of the held photos, dragged from the photo window.
                if let held = heldPhotos.first(where: { Self.samePath($0.path, url) }) {
                    attach(held.id, to: take.id)
                    placed = true
                    continue
                }
                guard let copied = copyHeldPhoto(url, session: take.info.session) else { continue }
                let name = url.deletingPathExtension().lastPathComponent
                let photo = HeldPhoto(session: take.info.session, path: copied.path, fileName: name, name: name,
                                      words: Array(ProductFinder.photoWords(name)))
                heldPhotos.append(photo)
                attach(photo.id, to: take.id)
                identifyHeld(photo.id)
                placed = true
            }
            saveHeldPhotos()
            photoNote = placed ? "Photo on \(take.info.displayName)" : "Couldn't copy the photo"
            if placed && fcpAutoTimeline { sendRoughCut() }
            return
        }
        let session = sessionName
        var added = 0
        for url in images {
            // Dragged back in from the photo window: already held.
            if heldPhotos.contains(where: { Self.samePath($0.path, url) }) { continue }
            guard let copied = copyHeldPhoto(url, session: session) else { continue }
            let name = url.deletingPathExtension().lastPathComponent
            let photo = HeldPhoto(session: session, path: copied.path, fileName: name, name: name,
                                  words: Array(ProductFinder.photoWords(name)))
            heldPhotos.append(photo)
            identifyHeld(photo.id)
            added += 1
        }
        saveHeldPhotos()
        photoNote = added == 0 ? "Couldn't copy the photos" : "\(added) photo\(added == 1 ? "" : "s") added. Each goes on its take once that's filmed."
        photoWindowRequest += 1
    }

    /// Takes the photo off the take. That take won't get it back by itself.
    func removePhoto(_ path: String, from take: ReceivedTake) {
        guard let i = index(take.id) else { return }
        if let held = heldPhotos.first(where: { $0.path == path }) {
            setPhoto(held.id, on: take.id, false)
            return
        }
        if takes[i].photoPath == path { takes[i].photoPath = nil }
        persist()
    }

    /// The pictures on a take, in the order they went on it.
    func photoPaths(on take: ReceivedTake) -> [String] {
        var paths = heldPhotos.filter { $0.takes.contains(take.id) }.map(\.path)
        // A picture put on before Photos kept its list.
        if let old = take.photoPath, !paths.contains(old), !heldPhotos.contains(where: { $0.path == old }),
           FileManager.default.fileExists(atPath: old) { paths.insert(old, at: 0) }
        return paths
    }

    /// The session's takes a picture can go on, oldest first.
    func clips(for photo: HeldPhoto) -> [ReceivedTake] {
        takes.filter { $0.info.session == photo.session && $0.info.damaged != true }
            .sorted { $0.info.createdAt < $1.info.createdAt }
    }

    /// The picture put on a clip by hand (dropped on it), or taken off it (it never comes back
    /// there by itself). On a clip, it shows where its name is said and that place is picked.
    func setPhoto(_ photoID: UUID, on takeID: UUID, _ on: Bool) {
        guard let i = heldIndex(photoID), index(takeID) != nil else { return }
        if heldPhotos[i].byHand == nil { heldPhotos[i].byHand = heldPhotos[i].takes }
        if on {
            if !heldPhotos[i].takes.contains(takeID) { heldPhotos[i].takes.append(takeID) }
            if !(heldPhotos[i].byHand ?? []).contains(takeID) { heldPhotos[i].byHand?.append(takeID) }
            heldPhotos[i].notOn.removeAll { $0 == takeID }
        } else {
            heldPhotos[i].takes.removeAll { $0 == takeID }
            heldPhotos[i].byHand?.removeAll { $0 == takeID }
            heldPhotos[i].picks?.removeAll { $0.take == takeID }
            if !heldPhotos[i].notOn.contains(takeID) { heldPhotos[i].notOn.append(takeID) }
        }
        syncPhotoPath(takeID)
        saveHeldPhotos()
        persist()
        if on { giveIngredients(heldPhotos[i], to: takeID) }
        matchHeldPhotos()
    }

    /// Every place the picture's name, as it stands, is said in the session's takes, in order.
    /// Her rule (Dec 24, "Use the take I kept"): of a segment's tries, only the one she kept
    /// counts, so retakes saying the same name never make her pick. With none kept yet, the
    /// segment's latest try counts, the same try the rough cut uses.
    func places(for photo: HeldPhoto) -> [HeldPhoto.Spot] {
        let session = takes.filter { $0.info.session == photo.session && $0.saved && $0.info.damaged != true }
            .sorted { $0.info.createdAt < $1.info.createdAt }
        var bySegment: [Int: [ReceivedTake]] = [:]
        for take in session { if let segment = take.info.segment { bySegment[segment, default: []].append(take) } }
        let counted = session.filter { take in
            guard let segment = take.info.segment, let tries = bySegment[segment], tries.count > 1 else { return true }
            return (tries.last(where: { $0.info.good }) ?? tries.last)?.id == take.id
        }
        return counted.filter { !photo.notOn.contains($0.id) }
            .flatMap { take in Self.saidTimes(photo.triggers, in: take).map { HeldPhoto.Spot(take: take.id, at: $0) } }
    }

    /// Her checkbox in Photos for one place its name is said.
    func setSpot(_ photoID: UUID, _ spot: HeldPhoto.Spot, _ on: Bool) {
        guard let i = heldIndex(photoID) else { return }
        var picks = heldPhotos[i].picks ?? []
        var unpicked = heldPhotos[i].unpicked ?? []
        if on {
            if !picks.contains(spot) { picks.append(spot) }
            unpicked.removeAll { $0 == spot }
        } else {
            picks.removeAll { $0 == spot }
            if !unpicked.contains(spot) { unpicked.append(spot) }
        }
        heldPhotos[i].picks = picks
        heldPhotos[i].unpicked = unpicked
        saveHeldPhotos()
        matchHeldPhotos()
    }

    /// Said in more than one place and none picked yet: it waits for her to pick.
    func waitsForPick(_ photo: HeldPhoto) -> Bool {
        let all = places(for: photo)
        return all.count > 1 && !all.contains { (photo.picks ?? []).contains($0) }
    }

    /// The take's own photo field follows its pictures (the first one), for older parts of
    /// the app that read one.
    private func syncPhotoPath(_ takeID: UUID) {
        guard let j = index(takeID) else { return }
        let paths = heldPhotos.filter { $0.takes.contains(takeID) }.map(\.path)
        if let old = takes[j].photoPath, paths.contains(old) { return }
        if let old = takes[j].photoPath, !heldPhotos.contains(where: { $0.path == old }), paths.isEmpty { return }
        takes[j].photoPath = paths.first
    }

    /// A copy in the session's Product Photos folder (so Final Cut can always reach it).
    private func copyHeldPhoto(_ url: URL, session: String) -> URL? {
        let folder = sessionDirectory(for: session).appendingPathComponent("Product Photos", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = Self.uniqueURL(in: folder, name: url.deletingPathExtension().lastPathComponent,
                                         ext: url.pathExtension.lowercased())
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return (try? FileManager.default.copyItem(at: url, to: destination)) != nil ? destination : nil
    }

    private func heldIndex(_ id: UUID) -> Int? { heldPhotos.firstIndex { $0.id == id } }

    private static func samePath(_ path: String, _ url: URL) -> Bool {
        URL(fileURLWithPath: path).standardizedFileURL.path == url.standardizedFileURL.path
    }

    /// Reads the photo (barcode, then label against the product databases), then looks up
    /// the ingredients when the product is sure, then tries to match it to a take.
    private func identifyHeld(_ id: UUID) {
        guard let i = heldIndex(id) else { return }
        if heldPhotos[i].found != .typed { heldPhotos[i].found = .looking }
        let url = URL(fileURLWithPath: heldPhotos[i].path)
        Task {
            let result = await ProductFinder.identifyPhoto(url)
            await MainActor.run {
                guard let j = self.heldIndex(id) else { return }
                var photo = self.heldPhotos[j]
                photo.words = Array(Set(photo.words).union(result.words))
                photo.upc = result.upc ?? photo.upc
                photo.isCard = result.isCard
                // A card's own printed list is the list, named or not (what she typed stays).
                if result.isCard, let list = result.ingredients, photo.ingredientsSource != "typed" {
                    photo.ingredients = list
                    photo.ingredientsSource = result.source
                }
                if photo.found != .typed {
                    // She named it while it was being read: her name stays.
                    if let name = result.name {
                        if name != photo.name { photo.picks = nil; photo.unpicked = nil }
                        photo.name = name
                        photo.found = result.found
                        photo.maybe = nil
                        if let list = result.ingredients {
                            photo.ingredients = list
                            photo.ingredientsSource = result.source
                        }
                    } else {
                        photo.found = .notFound
                        photo.maybe = result.maybe
                    }
                }
                self.heldPhotos[j] = photo
                self.saveHeldPhotos()
                if photo.nameIsProduct && photo.ingredients == nil && !photo.ingredientsLooking { self.lookUpHeldIngredients(id) }
                if !result.isCard, result.name == nil, photo.found == .notFound {
                    self.photoNote = "\(photo.fileName): no product name could be read on it. Name it in Photos."
                }
                for take in photo.takes { self.giveIngredients(photo, to: take) }
                self.matchHeldPhotos()
            }
        }
    }

    /// The ingredients for the photo's product: the brand's site, other sites, then the FDA
    /// label. Not found: left empty, never filled in.
    private func lookUpHeldIngredients(_ id: UUID) {
        guard let i = heldIndex(id), heldPhotos[i].nameIsProduct else { return }
        let name = heldPhotos[i].name
        heldPhotos[i].ingredientsLooking = true
        let domains = shopDomains
        Task {
            let info = await ProductFinder.lookUp(name, domains: domains, keys: SearchKeys.load())
            await MainActor.run {
                // Renamed since: the lookup for the new name wins.
                guard let j = self.heldIndex(id), self.heldPhotos[j].name == name else { return }
                self.heldPhotos[j].ingredientsLooking = false
                let list = info?.ingredients.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                self.heldPhotos[j].ingredients = list.isEmpty ? nil : list
                self.heldPhotos[j].ingredientsSource = list.isEmpty ? nil : info?.source
                self.saveHeldPhotos()
                let photo = self.heldPhotos[j]
                for take in photo.takes { self.giveIngredients(photo, to: take) }
            }
        }
    }

    /// She named the product (or corrected it): it's looked up again under that name.
    /// `confirm`: she pressed Return, so an unchanged name counts as hers too (the file name
    /// as the product's name).
    func renameHeld(_ id: UUID, to text: String, confirm: Bool = true) {
        guard let i = heldIndex(id) else { return }
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if name == heldPhotos[i].name && (!confirm || heldPhotos[i].found == .typed) { return }
        if name != heldPhotos[i].name {
            // A new trigger: where it goes is worked out again from the new name (only the
            // new name: a library picture's keywords stop counting in this session).
            heldPhotos[i].picks = nil
            heldPhotos[i].unpicked = nil
            heldPhotos[i].keywords = nil
        }
        heldPhotos[i].name = name
        heldPhotos[i].found = .typed
        heldPhotos[i].maybe = nil
        heldPhotos[i].ingredients = nil
        heldPhotos[i].ingredientsSource = nil
        heldPhotos[i].words = Array(Set(heldPhotos[i].words).union(ProductFinder.photoWords(name)))
        saveHeldPhotos()
        lookUpHeldIngredients(id)
        let photo = heldPhotos[i]
        for take in photo.takes { giveIngredients(photo, to: take) }
        matchHeldPhotos()
    }

    /// She typed ingredients for the photo's product herself.
    func setHeldIngredients(_ id: UUID, to text: String) {
        guard let i = heldIndex(id) else { return }
        let list = text.trimmingCharacters(in: .whitespacesAndNewlines)
        heldPhotos[i].ingredients = list.isEmpty ? nil : list
        heldPhotos[i].ingredientsSource = list.isEmpty ? nil : "typed"
        heldPhotos[i].ingredientsLooking = false
        saveHeldPhotos()
        let photo = heldPhotos[i]
        for take in photo.takes { giveIngredients(photo, to: take) }
    }

    /// Takes the photo out of the session's photos (and off any take). Its copy stays in the
    /// session's Product Photos folder.
    func removeHeld(_ id: UUID) {
        guard let i = heldIndex(id) else { return }
        let photo = heldPhotos.remove(at: i)
        if let id = photo.libraryID, let j = library.firstIndex(where: { $0.id == id }),
           !library[j].removedFrom.contains(photo.session) {
            library[j].removedFrom.append(photo.session)
            saveLibrary()
        }
        for take in photo.takes {
            if let j = index(take), takes[j].photoPath == photo.path { takes[j].photoPath = nil }
            syncPhotoPath(take)
        }
        saveHeldPhotos()
        persist()
    }

    /// Puts the photo on the take, by hand (dropped on it). Other pictures on it stay.
    func attach(_ photoID: UUID, to takeID: UUID) {
        setPhoto(photoID, on: takeID, true)
    }

    /// Her rule (Dec 23): where the picture's name, as it stands, is said in exactly one place,
    /// it goes there by itself. Said in more than one place (several clips, or several times
    /// in one), nothing goes by itself: she checks the places in Photos. Her picks stay when new
    /// takes arrive; a new place comes in unchecked. A new name starts this over.
    private func matchHeldPhotos() {
        bringInLibrary()
        var placed = false
        var dirty = false
        for i in heldPhotos.indices where heldPhotos[i].found != .looking {
            let before = heldPhotos[i]
            var photo = before
            // Saved before places existed: the clips it was on count as put there by hand.
            if photo.byHand == nil { photo.byHand = photo.takes }
            let all = places(for: photo)
            var picks = photo.picks ?? []
            if all.count == 1, !picks.contains(all[0]), !(photo.unpicked ?? []).contains(all[0]) {
                picks.append(all[0])
            }
            let shown = Set(all.filter { picks.contains($0) }.map(\.take))
            let hand = Set(photo.byHand ?? [])
            var on = photo.takes.filter { shown.contains($0) || hand.contains($0) }
            for spot in all where shown.contains(spot.take) && !on.contains(spot.take) { on.append(spot.take) }
            photo.takes = on
            photo.picks = picks
            photo.auto = nil
            guard photo != before else { continue }
            let changed = Set(on).symmetricDifference(before.takes)
            heldPhotos[i] = photo
            for id in changed { syncPhotoPath(id) }
            for id in on where !before.takes.contains(id) { giveIngredients(heldPhotos[i], to: id) }
            dirty = true
            if !changed.isEmpty { placed = true }
        }
        if dirty {
            saveHeldPhotos()
            persist()
        }
        if placed {
            photoNote = "Photos went on their takes. See Photos."
            if fcpAutoTimeline { sendRoughCut() }
        }
    }

    /// The photo's product and ingredients go to the take when the take has none of its own
    /// (or what it has came from a photo). A list that wasn't found stays empty.
    private func giveIngredients(_ photo: HeldPhoto, to id: UUID) {
        guard photo.nameIsProduct || photo.isCard == true, let j = index(id), !lookingUp.contains(id) else { return }
        let current = takes[j].product
        let fromPhoto = takes[j].productNote?.hasPrefix("From the photo") == true
        guard current == nil || current!.ingredients.isEmpty || fromPhoto else { return }
        guard let list = photo.ingredients else { return }
        var product = ProductInfo(name: photo.name, ingredients: list, source: photo.ingredientsSource,
                                  mentionAt: current?.mentionAt ?? Self.mention(of: photo, in: takes[j]))
        product.upc = photo.upc ?? current?.upc
        // The take's own product name stays when it found one.
        if let current, !fromPhoto, !current.name.isEmpty { product.name = current.name }
        // A card that wasn't identified: its file name isn't a product name.
        if !photo.nameIsProduct { product.name = current?.name ?? "" }
        takes[j].product = product
        takes[j].productNote = "From the photo · ingredients from \(photo.sourceLabel ?? "the web")"
        persist()
    }

    /// Her rule (Dec 23): a picture's name is its trigger. Where its name, as it stands, is
    /// first said in the take, word for word: the moment its first word is said (takes heard
    /// before word times were kept: the start of the caption line it's said in). nil:
    /// not said (or the take has no words yet). An earlier name, or other words read off the
    /// picture, never count.
    static func nameSaid(_ name: String, in take: ReceivedTake) -> Double? {
        nameSaidTimes(name, in: take).first
    }

    /// Every place it's said in the take.
    static func nameSaidTimes(_ name: String, in take: ReceivedTake) -> [Double] {
        let wanted = spokenWords(name)
        guard !wanted.isEmpty, let lines = take.captions, !lines.isEmpty else { return [] }
        var heard: [(word: String, at: Double)] = []
        for line in lines {
            if let words = line.words, !words.isEmpty {
                // Her ask (Dec 23): where the word itself is said.
                for word in words { for part in spokenWords(word.text) { heard.append((part, word.start)) } }
            } else {
                for word in spokenWords(line.text) { heard.append((word, line.start)) }
            }
        }
        guard heard.count >= wanted.count else { return [] }
        var times: [Double] = []
        for i in 0...(heard.count - wanted.count)
        where (0..<wanted.count).allSatisfy({ heard[i + $0].word == wanted[$0] }) {
            let at = (heard[i].at * 100).rounded() / 100
            if times.last != at { times.append(at) }
        }
        return times
    }

    /// Words as they're compared: no case, accents or punctuation.
    private static func spokenWords(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }

    private static func mention(of photo: HeldPhoto, in take: ReceivedTake) -> Double? {
        saidTimes(photo.triggers, in: take).first
    }

    /// Every place any of these is said in the take, in time order.
    static func saidTimes(_ triggers: [String], in take: ReceivedTake) -> [Double] {
        Array(Set(triggers.flatMap { nameSaidTimes($0, in: take) })).sorted()
    }

    /// Where the picture pops in on the take: the places picked there (none: it doesn't show).
    func shownTimes(of photo: HeldPhoto, on take: ReceivedTake) -> [Double] {
        Self.saidTimes(photo.triggers, in: take).filter { (photo.picks ?? []).contains(HeldPhoto.Spot(take: take.id, at: $0)) }
    }

    /// The pictures on the take that don't show on it (name not said there, or not picked there).
    func unsaidPhotos(on take: ReceivedTake) -> [HeldPhoto] {
        heldPhotos.filter { $0.takes.contains(take.id) && shownTimes(of: $0, on: take).isEmpty }
    }

    func addDomain(_ raw: String) {
        var domain = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["https://", "http://", "www."] where domain.hasPrefix(prefix) { domain.removeFirst(prefix.count) }
        if let slash = domain.firstIndex(of: "/") { domain = String(domain[..<slash]) }
        guard domain.contains("."), !shopDomains.contains(domain) else { return }
        shopDomains.append(domain)
    }

    func removeDomain(_ domain: String) {
        shopDomains.removeAll { $0 == domain }
    }

    func moveDomain(from source: IndexSet, to destination: Int) {
        shopDomains.move(fromOffsets: source, toOffset: destination)
    }

    /// Takes waiting to go to Final Cut, by session — sent together a moment after the last one
    /// arrives (or once a library is chosen), so Final Cut gets one import instead of many.
    private var pendingImports: [String: [UUID]] = [:]
    private var importWork: DispatchWorkItem?
    /// A rough cut waiting for a library to be chosen.
    private var roughCutNeedsLibrary: String?

    /// No Final Cut library chosen yet, so imports are on hold (Final Cut would ask every time).
    var fcpNeedsLibrary: Bool { fcpInstalled && fcpLibrary == nil && (!pendingImports.isEmpty || roughCutNeedsLibrary != nil) }

    private func sendTakeToFinalCut(_ id: UUID) {
        guard fcpInstalled, fcpImportTakes, let take = takes.first(where: { $0.id == id }) else { return }
        pendingImports[take.info.session, default: []].append(id)
        guard fcpLibrary != nil else {
            fcpStatus = "Choose your Final Cut library — \(pendingImports.values.reduce(0) { $0 + $1.count }) take(s) are waiting to import."
            objectWillChange.send()
            return
        }
        importWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flushImports() }
        importWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }

    private func flushImports() {
        guard let library = fcpLibrary else { return }
        var batches = pendingImports
        pendingImports = [:]
        // A rough cut waiting for the library brings its session's takes with it, in one file.
        if let session = roughCutNeedsLibrary { batches[session] = nil }
        let copy = fcpCopyMedia
        for (session, ids) in batches {
            let clips = ids.compactMap { id in takes.first { $0.id == id }.flatMap { finalCutClip($0, useGoodCopy: false) } }
            guard !clips.isEmpty else { continue }
            let folder = sessionDirectory(for: session).appendingPathComponent(".finalcut", isDirectory: true)
            Task {
                let ok = await FinalCut.send(event: session, clips: clips, timeline: nil, library: library, writeTo: folder, copyMedia: copy)
                await MainActor.run {
                    if ok { self.watchForLibraryCopies(session) }
                    self.fcpStatus = ok ? "\(clips.count) take\(clips.count == 1 ? "" : "s") imported into \(library.deletingPathExtension().lastPathComponent) → \(session)"
                                        : "Couldn't send takes to Final Cut"
                }
            }
        }
        if let session = roughCutNeedsLibrary {
            roughCutNeedsLibrary = nil
            sendRoughCut(session: session)
        }
    }

    /// Builds the session's rough cut in Final Cut: every take and the timeline in ONE file, so
    /// Final Cut asks once. A new project version each time; an earlier one, and her edits in it,
    /// are never touched. `append`: only the takes that are new or changed since the last send,
    /// as a small project of their own ("Added"), for her to paste onto her edited one. Final
    /// Cut's XML import can't add to a project that's already in the library.
    func sendRoughCut(session: String? = nil, append: Bool = false) {
        let session = session ?? sessionName
        if append, roughCutSending { fcpStatus = "The rough cut is still on its way to Final Cut. Try again in a moment."; return }
        guard fcpInstalled else { fcpStatus = "Final Cut Pro isn't installed on this Mac."; return }
        guard !roughCutSending else {
            // Don't lose what just changed: a fresh rough cut follows the one on its way.
            roughCutAgain = session
            fcpStatus = "The rough cut is on its way to Final Cut. A new one with the latest takes follows."
            return
        }
        let changed = append ? changedSinceLastSend(session) : nil
        if let changed, changed.isEmpty { fcpStatus = "Nothing new or changed since the last send."; return }
        let segments = roughCutSegments(for: session, only: changed)
        guard !segments.isEmpty else { fcpStatus = append ? "Nothing new or changed since the last send." : "No takes in this session yet."; return }
        // Wait for captions still being made for these takes, so the rough cut arrives captioned.
        let waiting = takes.filter { $0.info.session == session && isBusy($0.id) }
        if !waiting.isEmpty {
            if append { fcpStatus = "Captions are still being made. Try Append again once they're done."; return }
            if roughCutWaiting == session { return } // already waiting; one rough cut follows
            roughCutWaiting = session
            fcpStatus = "Captioning, then sending the rough cut…"
            return
        }
        guard fcpLibrary != nil else {
            roughCutNeedsLibrary = session
            fcpStatus = "Choose your Final Cut library, then the rough cut goes straight in."
            objectWillChange.send()
            return
        }
        let folder = sessionDirectory(for: session).appendingPathComponent(".finalcut", isDirectory: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "HH.mm.ss"
        let name = "\(session) — \(append ? "Added" : "Rough Cut") \(formatter.string(from: Date()))"
        let library = fcpLibrary
        let copy = fcpCopyMedia
        let photos = photoHDR
        // The takes are all in this file, so nothing waits to be imported separately.
        pendingImports[session] = nil
        if pendingImports.isEmpty { importWork?.cancel() }
        roughCutSending = true
        // What goes in, as it is now: remembered once Final Cut has it.
        let sending = Dictionary(uniqueKeysWithValues: takes.filter { $0.info.session == session && $0.saved && $0.finalPath != nil
            && $0.info.damaged != true && (changed?.contains($0.id) ?? true) }.map { ($0.id.uuidString, sentState($0)) })
        Task {
            // The chapter and ad-break list is for the whole rough cut, so an append leaves it alone.
            let ok = await FinalCut.send(event: session, clips: [], timeline: (name, segments), library: library,
                                         writeTo: folder, copyMedia: copy, photoHDR: photos) { marks in
                if !append { Self.writeMarks(marks, cut: name, to: folder.deletingLastPathComponent()) }
            }
            let count = segments.reduce(0) { $0 + $1.count }
            await MainActor.run {
                self.roughCutSending = false
                if ok {
                    self.roughCutSent.insert(session)
                    self.recordSend(session, sending, append: append)
                    self.watchForLibraryCopies(session)
                }
                if ok && append {
                    self.fcpStatus = "Added to Final Cut as \u{201C}\(name)\u{201D}: \(count) take\(count == 1 ? "" : "s"). Paste it onto the end of your edited project."
                } else {
                    self.fcpStatus = ok ? "Rough cut sent to Final Cut: \(segments.count) segment\(segments.count == 1 ? "" : "s"), \(count) take\(count == 1 ? "" : "s")" : "Couldn't send the rough cut to Final Cut"
                }
                if let again = self.roughCutAgain {
                    self.roughCutAgain = nil
                    self.sendRoughCut(session: again)
                }
            }
        }
    }

    // MARK: - What the last send had

    /// One take as it went to Final Cut. A take counts as changed when any of this differs.
    struct SentTake: Codable, Hashable {
        var segment: Int?
        var segmentTake: Int?
        var good: Bool
        var trimEnd: Double?
        var splits: [Double]?
        var file: String?
        var photo: String?
        var product: String?
    }

    private func sentState(_ take: ReceivedTake) -> SentTake {
        let pictures = photoPaths(on: take)
        return SentTake(segment: take.info.segment, segmentTake: take.info.segmentTake, good: take.info.good,
                 trimEnd: take.info.trimEnd, splits: take.splits,
                 file: take.info.good ? (take.goodPath ?? take.finalPath) : take.finalPath,
                 photo: pictures.isEmpty ? nil : pictures.joined(separator: "\n"), product: take.productNote)
    }

    /// Per session: each take that has gone to Final Cut, as it was then (take id → state).
    /// Kept on disk, so Resend and Append still know after the Mac app restarts.
    @Published private(set) var lastSends: [String: [String: SentTake]] = {
        guard let data = UserDefaults.standard.data(forKey: "roughCutLastSends"),
              let saved = try? JSONDecoder().decode([String: [String: SentTake]].self, from: data) else { return [:] }
        return saved
    }()

    private func recordSend(_ session: String, _ sent: [String: SentTake], append: Bool) {
        lastSends[session] = append ? (lastSends[session] ?? [:]).merging(sent) { _, new in new } : sent
        if let data = try? JSONEncoder().encode(lastSends) { UserDefaults.standard.set(data, forKey: "roughCutLastSends") }
    }

    /// The session already went to Final Cut at least once (the button then reads Resend).
    func roughCutWasSent(_ session: String? = nil) -> Bool { !(lastSends[session ?? sessionName] ?? [:]).isEmpty }

    /// Saved takes that are new or changed since what went to Final Cut. nil: nothing was sent yet.
    func changedSinceLastSend(_ session: String? = nil) -> Set<UUID>? {
        let session = session ?? sessionName
        guard let sent = lastSends[session], !sent.isEmpty else { return nil }
        let ready = takes.filter { $0.info.session == session && $0.saved && $0.finalPath != nil && $0.info.damaged != true }
        return Set(ready.filter { sent[$0.id.uuidString] != sentState($0) }.map(\.id))
    }

    // MARK: - Before the rough cut goes (the send pop-up)

    /// What the rough cut will hold, for the pop-up before it's sent.
    struct SendCheck {
        var takes = 0
        /// Takes with a photo: take name, photo name.
        var photos: [(take: String, photo: String)] = []
        /// Takes in the rough cut with no photo.
        var noPhoto: [String] = []
        /// This session's photos that aren't on any take.
        var waiting: [String] = []
        /// Things to fix first.
        var issues: [String] = []
    }

    func sendCheck() -> SendCheck {
        let session = sessionName
        var check = SendCheck()
        let inCut = takes.filter { $0.info.session == session && $0.saved && $0.finalPath != nil && $0.info.damaged != true }
            .sorted { $0.info.createdAt < $1.info.createdAt }
        check.takes = inCut.count
        for take in inCut {
            let paths = photoPaths(on: take)
            if !paths.isEmpty {
                let names = paths.map { path in
                    heldPhotos.first { $0.path == path }?.name ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
                }
                check.photos.append((take.info.displayName, names.joined(separator: ", ")))
            } else {
                check.noPhoto.append(take.info.displayName)
            }
        }
        check.waiting = sessionHeldPhotos.filter { $0.takes.isEmpty }.map(\.name)
        for take in inCut where !isBusy(take.id) {
            for photo in unsaidPhotos(on: take) {
                if !waitsForPick(photo) {
                    check.issues.append("\(photo.name) on \(take.info.displayName): \"\(photo.name)\" isn't said there or that place isn't checked, so it won't show there.")
                }
            }
        }
        for photo in sessionHeldPhotos where waitsForPick(photo) {
            check.issues.append("\(photo.name): \"\(photo.name)\" is said in \(places(for: photo).count) places. Check where it goes in Photos (Places…).")
        }
        if inCut.isEmpty { check.issues.append("No takes have arrived on this Mac yet.") }
        let arriving = takes.filter { $0.info.session == session && !$0.saved && $0.info.damaged != true }.count
        if arriving > 0 { check.issues.append("\(arriving) take\(arriving == 1 ? " is" : "s are") still arriving from the iPhone and won't be in it.") }
        let busy = inCut.filter { isBusy($0.id) }.count
        if busy > 0 { check.issues.append("\(busy) take\(busy == 1 ? " is" : "s are") still being listened to or looked up. The rough cut waits for them.") }
        for take in inCut where !isBusy(take.id) {
            if take.product == nil {
                check.issues.append("\(take.info.displayName): no product found.")
            } else if take.product?.ingredients.isEmpty == true {
                check.issues.append("\(take.info.displayName): no ingredients for \(take.product!.name).")
            }
        }
        for photo in sessionHeldPhotos {
            if photo.found == .looking { check.issues.append("\(photo.name): still being read.") }
            else if photo.found == .notFound { check.issues.append("\(photo.name): product not identified. Give it a name in Photos.") }
            else if photo.ingredientsLooking { check.issues.append("\(photo.name): ingredients still being looked up.") }
            else if photo.ingredients == nil { check.issues.append("\(photo.name): no ingredients found.") }
        }
        if fcpLibrary == nil { check.issues.append("No Final Cut library chosen yet. You'll be asked to choose one before it goes.") }
        return check
    }

    // MARK: - Import photos (after the rough cut went)

    /// Per session: photos already sent to Final Cut on their own with Import photos (file
    /// paths), so the button only offers the ones that haven't gone. Kept on disk.
    @Published private(set) var importedPhotos: [String: [String]] =
        UserDefaults.standard.dictionary(forKey: "importedPhotos") as? [String: [String]] ?? [:]
    @Published private(set) var photosImporting = false

    private func saveImportedPhotos() { UserDefaults.standard.set(importedPhotos, forKey: "importedPhotos") }

    /// Photos on the session's takes that haven't reached Final Cut: not in the last send and not
    /// imported on their own. Empty until the rough cut has gone once.
    func photosSinceRoughCut(_ session: String? = nil) -> [String] {
        let session = session ?? sessionName
        guard let sent = lastSends[session], !sent.isEmpty else { return [] }
        let done = Set(importedPhotos[session] ?? [])
        var photos: [String] = []
        for take in takes where take.info.session == session {
            let went = Set((sent[take.id.uuidString]?.photo ?? "").components(separatedBy: "\n"))
            for photo in photoPaths(on: take) where !went.contains(photo) && !done.contains(photo)
                && !photos.contains(photo) && FileManager.default.fileExists(atPath: photo) {
                photos.append(photo)
            }
        }
        return photos
    }

    /// Sends only the photos from `photosSinceRoughCut` to Final Cut, into the session's event,
    /// with the same SDR to HDR setting as the rough cut. No takes, no project, nothing else.
    func importPhotos() {
        let session = sessionName
        guard fcpInstalled else { fcpStatus = "Final Cut Pro isn't installed on this Mac."; return }
        guard !photosImporting else { return }
        let paths = photosSinceRoughCut(session)
        guard !paths.isEmpty else { fcpStatus = "No new photos since the rough cut."; return }
        let takeFiles = takes.filter { $0.info.session == session && $0.info.damaged != true }
            .compactMap { $0.finalPath }.map { URL(fileURLWithPath: $0) }
        let folder = sessionDirectory(for: session).appendingPathComponent(".finalcut", isDirectory: true)
        let library = fcpLibrary
        let copy = fcpCopyMedia
        let hdr = photoHDR
        // The same picture the rough cut uses: her card as it is, a plain photo drawn into
        // the card with its ingredients, any format Final Cut doesn't take as a PNG copy.
        let cards = sessionDirectory(for: session).appendingPathComponent("Product Cards", isDirectory: true)
        let stills = paths.map { path -> URL in
            let url = URL(fileURLWithPath: path)
            let held = heldPhotos.first { Self.samePath($0.path, url) }
            return ProductCard.still(for: url, ingredients: held?.ingredients, isCard: held?.isCard == true, folder: cards)
        }
        photosImporting = true
        Task {
            let ok = await FinalCut.sendPhotos(event: session, photos: stills,
                                               takes: takeFiles, library: library, writeTo: folder,
                                               copyMedia: copy, photoHDR: hdr)
            await MainActor.run {
                self.photosImporting = false
                if ok {
                    self.importedPhotos[session, default: []].append(contentsOf: paths)
                    self.saveImportedPhotos()
                }
                self.fcpStatus = ok ? "\(paths.count) photo\(paths.count == 1 ? "" : "s") imported into Final Cut → \(session)"
                                    : "Couldn't send the photos to Final Cut"
            }
        }
    }

    // MARK: - Append from last send (drag tile)

    /// The new and changed takes since the last send, ready to drag onto the project that's open
    /// in Final Cut as one compound clip. Made ahead of time, because a drag has to hand its
    /// data over the moment it's dropped.
    struct AppendDrag {
        var session: String
        var name: String
        var xml: Data
        var count: Int
        var takes: [String: SentTake]
    }

    @Published private(set) var appendDrag: AppendDrag?
    /// Why there's no tile right now (nothing new, captions still being made, …).
    @Published private(set) var appendNote: String?

    /// Changes whenever the tile has to be made again.
    var appendKey: String {
        let session = sessionName
        guard let changed = changedSinceLastSend(session) else { return session + "|never" }
        let busy = takes.contains { changed.contains($0.id) && isBusy($0.id) }
        // Each changed take together with what would go in for it now, so a take that was
        // already changed and changes again gets a new tile too.
        let states = takes.filter { changed.contains($0.id) }
            .map { $0.id.uuidString + ":" + String(sentState($0).hashValue) }.sorted()
        return session + "|" + states.joined(separator: ",") + (busy ? "|busy" : "")
            + (chapterMarkers ? "|ch" : "") + "|" + photoHDR.rawValue + "|\(overlayBox)"
    }

    /// On the main thread, like everything else that reads the takes; only the reading of the
    /// take files happens off it.
    @MainActor func prepareAppendDrag() async {
        let key = appendKey
        let session = sessionName
        guard let changed = changedSinceLastSend(session) else {
            await MainActor.run { appendDrag = nil; appendNote = nil }
            return
        }
        guard !changed.isEmpty else {
            await MainActor.run { appendDrag = nil; appendNote = "Nothing new or changed since the last send." }
            return
        }
        if takes.contains(where: { changed.contains($0.id) && isBusy($0.id) }) {
            await MainActor.run { appendDrag = nil; appendNote = "Captions are still being made for the new takes. The tile shows up once they're done." }
            return
        }
        let segments = roughCutSegments(for: session, only: changed)
        let count = segments.reduce(0) { $0 + $1.count }
        let sending = Dictionary(uniqueKeysWithValues: takes.filter { changed.contains($0.id) }.map { ($0.id.uuidString, sentState($0)) })
        let formatter = DateFormatter()
        formatter.dateFormat = "HH.mm.ss"
        let name = "\(session) Added \(formatter.string(from: Date()))"
        let xml = await FinalCut.document(event: session, clips: [], timeline: (name, segments), library: nil,
                                          copyMedia: false, photoHDR: photoHDR, compound: true)
        await MainActor.run {
            // Something changed while it was being made: a newer one follows.
            guard key == self.appendKey else { return }
            if let xml {
                self.appendDrag = AppendDrag(session: session, name: name, xml: Data(xml.utf8), count: count, takes: sending)
                self.appendNote = nil
            } else {
                self.appendDrag = nil
                self.appendNote = "Couldn't read the new takes' files."
            }
        }
    }

    /// The tile was dropped somewhere that took it: those takes count as sent.
    func appendDragDropped(_ drag: AppendDrag) {
        recordSend(drag.session, drag.takes, append: true)
        roughCutSent.insert(drag.session)
        fcpStatus = "Dragged \(drag.count) take\(drag.count == 1 ? "" : "s") to Final Cut as \u{201C}\(drag.name)\u{201D}."
        appendDrag = nil
    }

    // MARK: - Set a take's segment

    /// Segments she can move a take to: 1 up to one past the highest in the session.
    func segmentChoices(for take: ReceivedTake) -> [Int] {
        let highest = takes.filter { $0.info.session == take.info.session }.compactMap(\.info.segment).max() ?? 1
        return Array(1...max(highest + 1, (take.info.segment ?? 0) + 1))
    }

    /// Moves a take to another segment (e.g. a take filmed as another try that was really the
    /// next part). It becomes the last try of that segment. Keeper marks and splits stay with the
    /// take, and the rough cut groups by the new segment. The file on disk keeps its name.
    func setSegment(_ take: ReceivedTake, to segment: Int) {
        guard let i = index(take.id), segment >= 1, takes[i].info.segment != segment else { return }
        let tries = takes.filter { $0.id != take.id && $0.info.session == take.info.session && $0.info.segment == segment }
        let next = (tries.compactMap(\.info.segmentTake).max() ?? 0) + 1
        takes[i].info.segment = segment
        takes[i].info.segmentTake = next
        takes[i].segmentSetOnMac = true
        persist()
        // The phone numbers its next tries from its own list of takes: it has to hear of this,
        // or its next try of that segment gets the same number (phones away now hear it when
        // they connect).
        broadcast(.takeSegment(id: take.id, segment: segment, segmentTake: next))
        // A moved try changes which tries share a segment, so where pictures go is checked again.
        matchHeldPhotos()
        fcpStatus = "\(takes[i].info.displayName) is now in segment \(segment). The rough cut follows it on the next send."
    }

    // MARK: - User actions

    var sessionTakes: [ReceivedTake] {
        takes.filter { $0.info.session == sessionName }
    }

    func setSession(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != sessionName else { return }
        sessionName = trimmed
        UserDefaults.standard.set(trimmed, forKey: "sessionName")
        // A name in use as a session again is no longer an old name for a renamed one: takes
        // filmed under it from here on stay in it.
        if renamedSessions.removeValue(forKey: trimmed) != nil {
            UserDefaults.standard.set(renamedSessions, forKey: "renamedSessions")
        }
        broadcast(.session(name: trimmed, nextTake: nextTakeNumber(for: trimmed)))
    }

    func newSession() {
        let previous = sessionName
        setSession(Self.newSessionName())
        watchForLibraryCopies(previous)
    }

    // MARK: - Projects (session folders) and freeing space

    private var roughCutSent = Set<String>()
    private var watchingCopies = Set<String>()

    /// Looks through the AutoKam folder: each session, its size, and what Final Cut has copied.
    func refreshProjects() {
        let root = rootURL
        let library = fcpLibrary
        let current = sessionName
        let snapshot = takes
        Task.detached(priority: .utility) {
            let summaries = Self.summarize(root: root, library: library, current: current, takes: snapshot)
            await MainActor.run { self.projects = summaries }
        }
    }

    private static func summarize(root: URL, library: URL?, current: String, takes: [ReceivedTake],
                                              only: String? = nil) -> [ProjectSummary] {
        let fm = FileManager.default
        let folders = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                                                     options: [.skipsHiddenFiles])) ?? [])
            .filter { url in
                let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                return v?.isDirectory == true && v?.isPackage != true && url.pathExtension != "fcpbundle"
            }
            .filter { only == nil || $0.lastPathComponent == only }
        return folders.map { folder in
            let name = folder.lastPathComponent
            let prefix = folder.standardizedFileURL.path + "/"
            var bytes: Int64 = 0
            if let walker = fm.enumerator(at: folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey]) {
                for case let url as URL in walker {
                    let v = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
                    if v?.isRegularFile == true { bytes += Int64(v?.totalFileAllocatedSize ?? 0) }
                }
            }
            let sent = FinalCut.sentMedia(in: folder.appendingPathComponent(".finalcut", isDirectory: true))
                .filter { $0.path.hasPrefix(prefix) && fm.fileExists(atPath: $0.path) }
            let copied = library.map { FinalCut.copiesInLibrary(of: sent, library: $0) } ?? []
            let sessionTakes = takes.filter { $0.info.session == name || $0.finalPath?.hasPrefix(prefix) == true }
            let takeFiles = sessionTakes.compactMap { $0.finalPath }.map { URL(fileURLWithPath: $0).standardizedFileURL }
                .filter { fm.fileExists(atPath: $0.path) }
            let allSaved = sessionTakes.allSatisfy(\.saved)
            let safe = allSaved && !takeFiles.isEmpty && takeFiles.allSatisfy(copied.contains) && sent.allSatisfy(copied.contains)
            return ProjectSummary(name: name, folder: folder, bytes: bytes, takeCount: sessionTakes.count,
                                  sentCount: sent.count, copiedCount: copied.count, safeToDelete: safe,
                                  isCurrent: name == current)
        }
        .sorted { $0.name > $1.name }
    }

    /// After an import, Final Cut copies the files in the background. Check every so often, and
    /// once the whole project is in the library offer to delete AutoKam's copy — when the shoot
    /// is over (a rough cut was sent, or she moved on to a new session).
    private func watchForLibraryCopies(_ session: String) {
        guard fcpCopyMedia, fcpLibrary != nil, !watchingCopies.contains(session),
              !(UserDefaults.standard.stringArray(forKey: "deleteOffered") ?? []).contains(session) else { return }
        watchingCopies.insert(session)
        Task { [weak self] in
            for _ in 0..<120 {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard let self else { return }
                let (root, library, current, snapshot, ended, folder) = await MainActor.run {
                    (self.rootURL, self.fcpLibrary, self.sessionName, self.takes,
                     self.roughCutSent.contains(session) || self.sessionName != session,
                     self.folderName(for: session))
                }
                guard let library else { break }
                let busy = await MainActor.run { snapshot.contains { $0.info.session == session && self.isBusy($0.id) } }
                guard ended, !busy else { continue }
                guard let summary = Self.summarize(root: root, library: library, current: current, takes: snapshot,
                                                   only: folder).first else { break }
                if summary.safeToDelete {
                    await MainActor.run {
                        var offered = UserDefaults.standard.stringArray(forKey: "deleteOffered") ?? []
                        offered.append(session)
                        UserDefaults.standard.set(offered, forKey: "deleteOffered")
                        if self.offerDelete == nil { self.offerDelete = summary }
                    }
                    break
                }
            }
            await MainActor.run { self?.watchingCopies.remove(session) }
        }
    }

    private func folderName(for session: String) -> String { sessionDirectory(for: session).lastPathComponent }

    /// Deletes a project's folder in the AutoKam folder, for good. Never anything in a Final Cut
    /// library: the folder must sit directly in the AutoKam folder and contain no library.
    @discardableResult
    func deleteProject(_ project: ProjectSummary) -> String? {
        let fm = FileManager.default
        let root = rootURL.standardizedFileURL.resolvingSymlinksInPath()
        let folder = project.folder.standardizedFileURL.resolvingSymlinksInPath()
        guard folder.deletingLastPathComponent().path == root.path, folder.path != root.path,
              !folder.lastPathComponent.hasPrefix(".") else {
            return "That folder isn't a project in the AutoKam folder, so it wasn't deleted."
        }
        if let library = fcpLibrary?.standardizedFileURL.resolvingSymlinksInPath(),
           library.path.hasPrefix(folder.path + "/") || library.path == folder.path || folder.path.hasPrefix(library.path + "/") {
            return "Your Final Cut library is inside this folder, so nothing was deleted."
        }
        if let walker = fm.enumerator(at: folder, includingPropertiesForKeys: nil) {
            for case let url as URL in walker where url.pathExtension == "fcpbundle" {
                return "This folder holds a Final Cut library (\(url.lastPathComponent)), so nothing was deleted."
            }
        }
        let name = project.name
        let inFolder = { (t: ReceivedTake) in
            t.info.session == name || t.partialPath.hasPrefix(folder.path + "/") || t.finalPath?.hasPrefix(folder.path + "/") == true
        }
        if takes.contains(where: { inFolder($0) && !$0.saved }) {
            return "A take in this project is still coming in from the phone. Try again when it's saved."
        }
        if takes.contains(where: { inFolder($0) && isBusy($0.id) }) {
            return "Captions or a product lookup are still running for this project. Try again in a moment."
        }
        // The offer and the Projects list were worked out earlier. Takes may have come in since,
        // and "all copied into Final Cut" may no longer hold: look again before anything goes.
        let listedPrefix = project.folder.standardizedFileURL.path + "/"
        let now = takes.filter { $0.info.session == name || $0.finalPath?.hasPrefix(listedPrefix) == true }.count
        if now != project.takeCount {
            refreshProjects()
            return "This project has changed since it was checked: \(project.takeCount) take\(project.takeCount == 1 ? "" : "s") then, \(now) now. Nothing was deleted."
        }
        if project.safeToDelete {
            let fresh = Self.summarize(root: rootURL, library: fcpLibrary, current: sessionName, takes: takes,
                                       only: project.folder.lastPathComponent).first
            if fresh?.safeToDelete != true {
                refreshProjects()
                return "Not everything in this project is copied into your Final Cut library any more, so nothing was deleted."
            }
        }
        do {
            try fm.removeItem(at: folder)
        } catch {
            return "Couldn't delete it: \(error.localizedDescription)"
        }
        for id in takes.filter(inFolder).map(\.id) { handles[id]?.closeFile(); handles[id] = nil }
        takes.removeAll(where: inFolder)
        pendingImports[name] = nil
        if project.isCurrent || name == folderName(for: sessionName) { setSession(Self.newSessionName()) }
        persist()
        refreshProjects()
        fcpStatus = "Deleted \(name) from this Mac (\(ByteCountFormatter.string(fromByteCount: project.bytes, countStyle: .file)) freed). Final Cut was not touched."
        return nil
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Use This Folder"
        panel.message = "Choose where AutoKam saves your takes."
        panel.directoryURL = rootURL
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard url.standardizedFileURL != rootURL.standardizedFileURL else { return }
        // Keep the folder she's leaving reachable: its takes stay in the list and still play.
        rememberFolder(rootURL, key: "pastRootBookmarks")
        if let bookmark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(bookmark, forKey: "rootBookmark")
        }
        if let old = scopedURL { extraScopedURLs.append(old) }
        scopedURL = url.startAccessingSecurityScopedResource() ? url : nil
        rootURL = url
        let found = mergeSessionFiles()
        refreshProjects()
        fcpStatus = found > 0
            ? "Found \(found) take\(found == 1 ? "" : "s") in the session files in this folder."
            : "New takes now go to \(url.lastPathComponent). Your earlier takes are still listed under Everything."
    }

    func openSessionFolder() {
        let dir = sessionDirectory(for: sessionName)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    func openGoodFolder() {
        let dir = sessionDirectory(for: sessionName).appendingPathComponent("Good Takes", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    func reveal(_ take: ReceivedTake) {
        let path = take.goodPath ?? take.finalPath ?? take.partialPath
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func open(_ take: ReceivedTake) {
        guard let path = take.finalPath else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    func toggleGood(_ take: ReceivedTake) {
        guard let i = index(take.id) else { return }
        takes[i].info.good.toggle()
        if !takes[i].info.good { takes[i].info.trimEnd = nil }
        // Tell the phone, so its copy agrees and doesn't undo this when it sends the take again.
        broadcast(.takeGood(id: take.id, good: takes[i].info.good))
        applyGood(take.id)
        persist()
    }

    func forget(_ take: ReceivedTake) {
        takes.removeAll { $0.id == take.id }
        persist()
    }

    /// One press, one command: it goes to each phone's main connection only (broadcast skips
    /// the files connections).
    func send(_ command: RemoteCommand) {
        broadcast(.command(command))
    }

    var hasPhone: Bool { !phonePeers.isEmpty && phoneName != nil }

    // MARK: - Listening

    // MARK: - Updates

    func checkForUpdate() {
        guard AppVersion.revision > 0 else { return }
        Task { [weak self] in
            guard let latest = await AppVersion.latestRevision() else { return }
            await MainActor.run { self?.updateAvailable = latest > AppVersion.revision }
        }
    }

    /// TestFlight if that's where this copy came from, otherwise the download page.
    func openUpdate() {
        NSWorkspace.shared.open(AppVersion.fromTestFlight ? AppVersion.testFlightURL : AppVersion.downloadURL)
    }

    private func startListening() {
        if updateTimer == nil {
            checkForUpdate()
            updateTimer = Timer.scheduledTimer(withTimeInterval: 4 * 3600, repeats: true) { [weak self] _ in self?.checkForUpdate() }
        }
        do {
            let listener = try NWListener(using: AutoKamService.tcpParameters())
            listener.service = NWListener.Service(type: AutoKamService.type)
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.listening = true
                    self.listenerError = nil
                case let .failed(error):
                    self.listening = false
                    self.listenerError = error.localizedDescription
                    self.listener?.cancel()
                    self.listener = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.startListening() }
                case .cancelled:
                    self.listening = false
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            self.listener = listener
            listener.start(queue: .main)
        } catch {
            listenerError = error.localizedDescription
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.startListening() }
        }
    }

    private func accept(_ connection: NWConnection) {
        let peer = PeerConnection(connection)
        peers.append(peer)
        peer.onMessage = { [weak self, weak peer] message, payload in
            guard let self, let peer else { return }
            self.handle(message, payload, from: peer)
        }
        peer.onClose = { [weak self, weak peer] in
            guard let self else { return }
            self.peers.removeAll { $0 === peer || $0.isClosed }
            self.phonePeers.removeAll { $0 === peer || $0.isClosed }
            if self.phonePeers.isEmpty {
                self.phoneName = nil
                self.phoneStatus = nil
                self.preview = nil
            }
            if self.peers.isEmpty { self.closeAllHandles() }
        }
        peer.start()
    }

    /// To every phone, once each: never to a files connection, because the phone reads
    /// messages from both of its connections and would act on each one twice.
    private func broadcast(_ message: Message) {
        for peer in phonePeers { peer.send(message) }
    }

    private func handle(_ message: Message, _ payload: Data, from peer: PeerConnection) {
        switch message {
        case let .hello(name, role, version):
            // The phone opens a second connection just for take files. Nothing but replies about
            // take files goes there.
            guard role != "files" else { return }
            if !phonePeers.contains(where: { $0 === peer }) { phonePeers.append(peer) }
            phoneName = name
            // Phones from before versions were compared say 1 here.
            versionWarning = AppVersion.mismatch(other: version <= 1 ? 0 : version, otherName: "Your iPhone", thisName: "this Mac")
            peer.send(.version(revision: AppVersion.revision))
            // A phone that was away while this session was renamed still has the old name: tell
            // it first, so it doesn't take the new name for a new session.
            for (old, new) in renamedSessions where new == sessionName && old != new {
                peer.send(.sessionRenamed(old: old, new: new))
            }
            // Takes moved to another segment on the Mac, before the session, so the phone's
            // part and try numbers count from them.
            for take in takes where take.segmentSetOnMac == true {
                if let segment = take.info.segment, let tried = take.info.segmentTake {
                    peer.send(.takeSegment(id: take.id, segment: segment, segmentTake: tried))
                }
            }
            peer.send(.session(name: sessionName, nextTake: nextTakeNumber(for: sessionName)))
            // The Mac's notes are the main copy; an empty box leaves the phone's alone.
            if !notes.isEmpty { peer.send(.notes(text: notes)) }
            peer.send(.macView(on: macView))
            peer.send(.liveViewWanted(fps: liveViewWanted))
        case let .takeInfo(info):
            if info.finished {
                if filmingTake == info.id { filmingTake = nil }
            } else {
                filmingTake = info.id
            }
            receive(info, from: peer)
        case let .chunk(id, offset):
            receiveChunk(id, offset: offset, data: payload, from: peer)
        case let .status(status):
            phoneStatus = status
        case .preview:
            // Mac View off: nothing is shown or read (a phone that hasn't heard yet may still send).
            guard macView else { break }
            if let image = NSImage(data: payload) { preview = image }
            phoneWork.face(in: payload, for: peer)
        case let .notes(text):
            if text != notes {
                notesFromPhone = true
                notes = text
                notesFromPhone = false
            }
        case let .showing(point):
            // She held something up: remember when, so the product is read from those frames
            // of the take's file once it arrives. Nothing is identified live.
            guard point != nil, let take = filmingTake, let status = phoneStatus, status.recording else { break }
            var moments = shownAt[take] ?? []
            if moments.last.map({ status.elapsed - $0 > 3 }) ?? true, moments.count < 6 {
                moments.append(status.elapsed)
                shownAt[take] = moments
            }
        case let .pictureSample(width, height, marked, flags):
            guard macView else { break }
            phoneWork.picture(payload, width: width, height: height, marked: marked, flags: flags, for: peer)
        default:
            break
        }
    }

    // MARK: - Takes

    private func index(_ id: UUID) -> Int? {
        takes.firstIndex { $0.id == id }
    }

    private func receive(_ incoming: TakeInfo, from peer: PeerConnection) {
        if let i = index(incoming.id) {
            var info = incoming
            info.session = takes[i].info.session
            // What the Mac found out itself stays: a file it couldn't play is still damaged,
            // and the length it measured beats the phone's.
            if takes[i].info.damaged == true { info.damaged = true }
            if let measured = takes[i].measuredDuration { info.duration = measured }
            if takes[i].segmentSetOnMac == true {
                info.segment = takes[i].info.segment
                info.segmentTake = takes[i].info.segmentTake
            }
            let goodChanged = takes[i].info.good != info.good || takes[i].info.trimEnd != info.trimEnd
            takes[i].info = info
            if takes[i].saved {
                if info.damaged == true, takes[i].problem == nil {
                    takes[i].problem = "Cut off on the iPhone (the app closed or the recording failed) and can't be played. The file is kept in All Takes."
                }
                if goodChanged { applyGood(info.id) }
                peer.send(.takeStatus(id: info.id, have: takes[i].have, saved: true))
                persist()
                return
            }
        } else {
            var info = incoming
            if info.session.isEmpty { info.session = sessionName }
            if let renamed = renamedSessions[info.session] { info.session = renamed }
            let incomingDir = sessionDirectory(for: info.session).appendingPathComponent(".incoming", isDirectory: true)
            try? FileManager.default.createDirectory(at: incomingDir, withIntermediateDirectories: true)
            let partial = incomingDir.appendingPathComponent(info.id.uuidString + ".mov")
            FileManager.default.createFile(atPath: partial.path, contents: nil)
            var take = ReceivedTake(info: info, partialPath: partial.path)
            takes.insert(take, at: 0)
        }
        guard let i = index(incoming.id) else { return }
        if !FileManager.default.fileExists(atPath: takes[i].partialPath) {
            let url = URL(fileURLWithPath: takes[i].partialPath)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            takes[i].have = 0
        }
        if takes[i].info.finished {
            if takes[i].have >= takes[i].info.totalBytes {
                finalize(incoming.id)
            } else {
                peer.send(.takeStatus(id: incoming.id, have: takes[i].have, saved: false))
            }
        }
        persist()
    }

    private func receiveChunk(_ id: UUID, offset: Int64, data: Data, from peer: PeerConnection) {
        guard let i = index(id), !takes[i].saved, !finalizing.contains(id) else { return }
        // Only accept bytes that continue (or overlap) what we have; a gap is filled later.
        guard offset <= takes[i].have else { return }
        guard let handle = handle(for: takes[i]) else { return }
        do {
            try handle.seek(toOffset: UInt64(offset))
            try handle.write(contentsOf: data)
        } catch {
            takes[i].problem = "Couldn't write: \(error.localizedDescription)"
            return
        }
        takes[i].have = max(takes[i].have, offset + Int64(data.count))
        if takes[i].info.finished && takes[i].have >= takes[i].info.totalBytes {
            finalize(id)
        }
    }

    private func handle(for take: ReceivedTake) -> FileHandle? {
        if let existing = handles[take.id] { return existing }
        guard let handle = try? FileHandle(forWritingTo: URL(fileURLWithPath: take.partialPath)) else { return nil }
        handles[take.id] = handle
        return handle
    }

    private func closeHandle(_ id: UUID) {
        if let handle = handles.removeValue(forKey: id) { try? handle.close() }
    }

    private func closeAllHandles() {
        for handle in handles.values { try? handle.close() }
        handles.removeAll()
    }

    /// The iPhone sends a complete QuickTime movie; file it as-is (no conversion), then check
    /// it really has sound and how long it is.
    private func finalize(_ id: UUID) {
        guard let i = index(id), !takes[i].saved, !finalizing.contains(id) else { return }
        finalizing.insert(id)
        closeHandle(id)
        let take = takes[i]
        let partial = URL(fileURLWithPath: take.partialPath)
        // Anything past the size the phone gave isn't part of the movie: cut it off before the
        // file is checked and moved. Never shorter than the phone's size.
        if take.info.totalBytes > 0,
           let size = (try? FileManager.default.attributesOfItem(atPath: partial.path)[.size] as? NSNumber)?.int64Value,
           size > take.info.totalBytes,
           let handle = try? FileHandle(forWritingTo: partial) {
            try? handle.truncate(atOffset: UInt64(take.info.totalBytes))
            try? handle.close()
        }
        // Most of a take arrives while it's being filmed. Before telling the iPhone it's safe
        // (it may then delete its copy), check the movie plays to its full length. If it
        // doesn't, ask for the whole file again, once. The picture must run to within about two
        // frames of the length the phone measured.
        if take.info.totalBytes > 0, take.info.interrupted != true, take.info.damaged != true,
           !checkedWhole.contains(id) {
            checkedWhole.insert(id)
            let expected = take.info.duration
            Task {
                let check = await Remux.inspect(partial)
                await MainActor.run {
                    self.finalizing.remove(id)
                    guard let j = self.index(id), !self.takes[j].saved else { return }
                    let whole = check.duration > 0 && (expected <= 0 || check.duration >= expected - 0.05)
                    if whole || self.resentWhole.contains(id) {
                        self.finalize(id)
                        return
                    }
                    self.resentWhole.insert(id)
                    self.checkedWhole.remove(id)
                    if let handle = try? FileHandle(forWritingTo: partial) {
                        try? handle.truncate(atOffset: 0)
                        try? handle.close()
                    }
                    self.takes[j].have = 0
                    self.persist()
                    self.broadcast(.takeStatus(id: id, have: 0, saved: false))
                }
            }
            return
        }
        let allDir = sessionDirectory(for: take.info.session).appendingPathComponent("All Takes", isDirectory: true)
        try? FileManager.default.createDirectory(at: allDir, withIntermediateDirectories: true)

        if take.info.totalBytes == 0 {
            finishFinalize(id, finalURL: nil, problem: "The iPhone didn't record anything for this take.")
            try? FileManager.default.removeItem(at: partial)
            return
        }

        let destination = Self.uniqueURL(in: allDir, name: take.info.displayName, ext: "mov")
        do {
            try FileManager.default.moveItem(at: partial, to: destination)
        } catch {
            // Not saved, so the iPhone isn't told it is and keeps its copy. The file stays where
            // it arrived; the next time the phone asks about this take the move is tried again.
            finalizing.remove(id)
            if let j = index(id) { takes[j].problem = "Couldn't save: \(error.localizedDescription)" }
            persist()
            return
        }
        finishFinalize(id, finalURL: destination, problem: nil)
        Task {
            let check = await Remux.inspect(destination)
            await MainActor.run {
                guard let j = self.index(id) else { return }
                if check.duration > 0 {
                    self.takes[j].info.duration = check.duration
                    self.takes[j].measuredDuration = check.duration
                }
                if check.duration <= 0 || self.takes[j].info.damaged == true {
                    // Cut off by the app closing before the movie could be finished: kept, but
                    // nothing can play it, so it stays out of Final Cut and captions.
                    self.takes[j].info.damaged = true
                    self.takes[j].problem = "Cut off on the iPhone (the app closed or the recording failed) and can't be played. The file is kept in All Takes."
                    self.persist()
                    return
                }
                if !check.hasAudio {
                    self.takes[j].problem = "No sound in this take — check the mic"
                } else if self.takes[j].info.interrupted == true {
                    self.takes[j].problem = "Cut off on the iPhone (the app closed or the recording failed); saved up to that point."
                }
                self.persist()
                self.sendTakeToFinalCut(id)
                self.caption(id)
            }
        }
    }

    /// Takes whose received file has been checked before saving, and those asked for again.
    private var checkedWhole = Set<UUID>()
    private var resentWhole = Set<UUID>()

    private func finishFinalize(_ id: UUID, finalURL: URL?, problem: String?) {
        finalizing.remove(id)
        guard let i = index(id) else { return }
        takes[i].saved = true
        takes[i].finalPath = finalURL?.path
        takes[i].problem = problem
        broadcast(.takeStatus(id: id, have: takes[i].have, saved: true))
        applyGood(id)
        persist()
    }

    private func applyGood(_ id: UUID) {
        // Which try of a segment counts for its pictures follows the keep mark (her rule, Dec 24).
        matchHeldPhotos()
        guard let i = index(id), takes[i].saved, let finalPath = takes[i].finalPath, !filingGood.contains(id) else { return }
        let take = takes[i]
        if take.info.good, take.goodPath == nil {
            filingGood.insert(id)
            let goodDir = sessionDirectory(for: take.info.session).appendingPathComponent("Good Takes", isDirectory: true)
            try? FileManager.default.createDirectory(at: goodDir, withIntermediateDirectories: true)
            let source = URL(fileURLWithPath: finalPath)
            let destination = Self.uniqueURL(in: goodDir, name: take.info.displayName, ext: source.pathExtension)
            var end: Double?
            if let trim = take.info.trimEnd, trim > 0.5, take.info.duration == 0 || trim < take.info.duration - 0.2 {
                end = trim
            }
            Task {
                var ok = false
                if let end, destination.pathExtension == "mov" {
                    ok = await Remux.export(from: source, to: destination, end: end)
                }
                if !ok {
                    ok = (try? FileManager.default.copyItem(at: source, to: destination)) != nil
                }
                let filed = ok
                await MainActor.run {
                    self.filingGood.remove(id)
                    guard let j = self.index(id) else { return }
                    if filed { self.takes[j].goodPath = destination.path; self.writeCaptionFiles(for: self.takes[j]) }
                    self.persist()
                    if filed && self.fcpAutoTimeline { self.sendRoughCut(session: self.takes[j].info.session) }
                    // It may have been un-kept while we were copying.
                    if !self.takes[j].info.good { self.applyGood(id) }
                }
            }
        } else if !take.info.good, let goodPath = take.goodPath {
            try? FileManager.default.removeItem(atPath: goodPath)
            takes[i].goodPath = nil
        }
    }

    // MARK: - Files

    private func sessionDirectory(for session: String) -> URL {
        if let folder = sessionFolders[session] { return folder }
        let safe = session
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return rootURL.appendingPathComponent(safe.isEmpty ? "Untitled Session" : safe, isDirectory: true)
    }

    private func nextTakeNumber(for session: String) -> Int {
        (takes.filter { $0.info.session == session }.map(\.info.number).max() ?? 0) + 1
    }

    private static func uniqueURL(in dir: URL, name: String, ext: String) -> URL {
        var url = dir.appendingPathComponent(name).appendingPathExtension(ext)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(name) (\(n))").appendingPathExtension(ext)
            n += 1
        }
        return url
    }

    private static func newSessionName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return "Session \(formatter.string(from: Date()))"
    }

    private func loadTakes() {
        guard let data = try? Data(contentsOf: storeURL),
              var loaded = try? JSONDecoder().decode([ReceivedTake].self, from: data) else { return }
        for i in loaded.indices where !loaded[i].saved {
            let size = (try? FileManager.default.attributesOfItem(atPath: loaded[i].partialPath)[.size] as? NSNumber)?.int64Value ?? 0
            loaded[i].have = size
        }
        takes = loaded
    }

    private func persist() {
        if takes.count > 5000 { takes.removeLast(takes.count - 5000) }
        if let data = try? JSONEncoder().encode(takes) {
            try? data.write(to: storeURL, options: .atomic)
        }
        scheduleSessionFiles()
    }
}

enum Remux {
    /// How long a movie's picture runs (see pictureLength) and whether it has a sound track.
    static func inspect(_ url: URL) async -> (duration: Double, hasAudio: Bool) {
        let asset = AVURLAsset(url: url)
        let duration = await pictureLength(asset)
        let audio = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        return (duration, !audio.isEmpty)
    }

    /// Seconds to the end of the first video track, never past the movie's own length. The
    /// movie's length is its longest track, so sound running on after the last frame would
    /// count and show up as black in Final Cut. No video track: the movie's length. 0 when it
    /// can't be read.
    static func pictureLength(_ asset: AVURLAsset) async -> Double {
        let movie = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
        guard movie.isFinite, movie > 0 else { return 0 }
        if let video = try? await asset.loadTracks(withMediaType: .video).first,
           let range = try? await video.load(.timeRange) {
            let end = CMTimeGetSeconds(range.end)
            if end.isFinite, end > 0 { return min(end, movie) }
        }
        return movie
    }

    /// Passthrough export (no quality loss). `end` trims the take at that many seconds.
    static func export(from source: URL, to destination: URL, end: Double?) async -> Bool {
        let asset = AVURLAsset(url: source)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            return false
        }
        session.outputURL = destination
        session.outputFileType = .mov
        session.shouldOptimizeForNetworkUse = false
        if let end {
            session.timeRange = CMTimeRange(start: .zero, end: CMTime(seconds: end, preferredTimescale: 600))
        }
        return await withCheckedContinuation { continuation in
            session.exportAsynchronously {
                let ok = session.status == .completed
                if !ok { try? FileManager.default.removeItem(at: destination) }
                continuation.resume(returning: ok)
            }
        }
    }
}

// MARK: - Session files

/// "AutoKam Session.json" in each session folder: every take of that session with its state
/// (kept or not, captions, product, notes) and where its files are, relative to the folder.
/// Move or copy the folder anywhere, choose it with Open Session…, and the takes come back.
struct SessionFile: Codable {
    var app = "AutoKam"
    var version = 1
    var session: String
    var savedAt: Date
    var takes: [ReceivedTake]
}

extension ReceiverModel {
    static let sessionFileName = "AutoKam Session.json"

    /// Every session she has takes for, newest first.
    var knownSessions: [String] {
        var seen = Set<String>()
        var names: [String] = []
        for take in takes.sorted(by: { $0.info.createdAt > $1.info.createdAt }) where seen.insert(take.info.session).inserted {
            names.append(take.info.session)
        }
        if seen.insert(sessionName).inserted { names.insert(sessionName, at: 0) }
        return names
    }

    // MARK: Opening

    /// Opens the folders she chose before, so their clips stay reachable.
    fileprivate func openPastFolders() {
        for key in ["pastRootBookmarks", "openedSessionBookmarks"] {
            for bookmark in UserDefaults.standard.array(forKey: key) as? [Data] ?? [] {
                var stale = false
                guard let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope,
                                         relativeTo: nil, bookmarkDataIsStale: &stale) else { continue }
                if url.startAccessingSecurityScopedResource() { extraScopedURLs.append(url) }
            }
        }
    }

    fileprivate func rememberFolder(_ url: URL, key: String) {
        guard let bookmark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil,
                                                   relativeTo: nil) else { return }
        var list = UserDefaults.standard.array(forKey: key) as? [Data] ?? []
        let path = url.standardizedFileURL.path
        list.removeAll { data in
            var stale = false
            return (try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil,
                             bookmarkDataIsStale: &stale))?.standardizedFileURL.path == path
        }
        list.insert(bookmark, at: 0)
        UserDefaults.standard.set(Array(list.prefix(12)), forKey: key)
    }

    private func pastFolders(_ key: String) -> [URL] {
        (UserDefaults.standard.array(forKey: key) as? [Data] ?? []).compactMap { data in
            var stale = false
            return try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale)
        }
    }

    /// Lets her pick a session folder (or a folder of sessions) from anywhere and picks up
    /// where she left off.
    func openSession() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Open Session"
        panel.message = "Choose a session folder (the one with \(Self.sessionFileName) in it)."
        panel.directoryURL = rootURL
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if url.startAccessingSecurityScopedResource() { extraScopedURLs.append(url) }
        rememberFolder(url, key: "openedSessionBookmarks")
        let file = url.appendingPathComponent(Self.sessionFileName)
        let found = mergeSessionFiles()
        if let data = try? Data(contentsOf: file), let session = try? Self.decoder.decode(SessionFile.self, from: data) {
            let name = nameOfSession(session, in: url)
            setSession(name)
            fcpStatus = "Opened \(name): \(takes.filter { $0.info.session == name }.count) takes."
        } else if found > 0 {
            fcpStatus = "Found \(found) take\(found == 1 ? "" : "s") in the session files in \(url.lastPathComponent). Pick one with Sessions."
        } else {
            fcpStatus = "There's no \(Self.sessionFileName) in \(url.lastPathComponent) or the folders in it."
        }
        refreshProjects()
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    /// The session's name: the one it was saved under, unless the folder was renamed in Finder,
    /// in which case the folder's name wins (so new takes land in the same folder).
    private func nameOfSession(_ file: SessionFile, in folder: URL) -> String {
        let safe = file.session.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return safe == folder.lastPathComponent ? file.session : folder.lastPathComponent
    }

    /// Reads every session file in the AutoKam folder, the folders she used before and the
    /// sessions she opened, and brings their takes into the list. A take already listed keeps
    /// its info, but gets its file paths fixed if the folder moved. Nothing is deleted.
    @discardableResult
    fileprivate func mergeSessionFiles() -> Int {
        let fm = FileManager.default
        var places: [URL] = []
        for base in [rootURL] + pastFolders("pastRootBookmarks") + pastFolders("openedSessionBookmarks") {
            places.append(base)
            let subs = (try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: [.isDirectoryKey],
                                                    options: [.skipsHiddenFiles])) ?? []
            places += subs.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true && $0.pathExtension != "fcpbundle" }
        }
        var seenFolders = Set<String>()
        var changed = 0
        let root = rootURL.standardizedFileURL.path
        for folder in places where seenFolders.insert(folder.standardizedFileURL.path).inserted {
            let file = folder.appendingPathComponent(Self.sessionFileName)
            guard let data = try? Data(contentsOf: file),
                  let session = try? Self.decoder.decode(SessionFile.self, from: data) else { continue }
            let name = nameOfSession(session, in: folder)
            if folder.deletingLastPathComponent().standardizedFileURL.path != root {
                sessionFolders[name] = folder
            }
            for saved in session.takes {
                var take = Self.resolved(saved, in: folder)
                take.info.session = name
                if let i = index(take.id) {
                    // Already listed: only fix paths that no longer point at a file.
                    let mine = takes[i]
                    let lost = !fm.fileExists(atPath: mine.finalPath ?? mine.partialPath)
                    let here = fm.fileExists(atPath: take.finalPath ?? take.partialPath)
                    guard lost, here else { continue }
                    takes[i].partialPath = take.partialPath
                    takes[i].finalPath = take.finalPath
                    takes[i].goodPath = take.goodPath
                    takes[i].photoPath = take.photoPath
                    takes[i].shots = take.shots
                    takes[i].info.session = name
                    changed += 1
                } else {
                    if !take.saved {
                        take.have = (try? fm.attributesOfItem(atPath: take.partialPath)[.size] as? NSNumber)?.int64Value ?? 0
                    }
                    takes.append(take)
                    changed += 1
                }
            }
        }
        if changed > 0 {
            takes.sort { $0.info.createdAt > $1.info.createdAt }
            persist()
        }
        return changed
    }

    // MARK: Writing

    fileprivate func scheduleSessionFiles() {
        sessionFileWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.writeSessionFiles() }
        sessionFileWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    /// The session folder a take's files are in (…/<session>/All Takes/Take 001.mov).
    private func folderHolding(_ take: ReceivedTake) -> URL {
        let path = take.finalPath ?? take.partialPath
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent()
        return ["All Takes", "Good Takes", ".incoming"].contains(parent.lastPathComponent)
            ? parent.deletingLastPathComponent() : sessionDirectory(for: take.info.session)
    }

    private func writeSessionFiles() {
        var groups: [URL: (session: String, takes: [ReceivedTake])] = [:]
        for take in takes {
            let folder = folderHolding(take).standardizedFileURL
            groups[folder, default: (session: take.info.session, takes: [])].takes.append(take)
        }
        sessionFileQueue.async { [weak self] in
            guard let self else { return }
            let fm = FileManager.default
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            // A folder whose last take she took off the list gets an empty list, so it isn't
            // brought back next time.
            var groups = groups
            for path in self.lastSessionFile.keys where !groups.keys.contains(where: { $0.path == path }) {
                groups[URL(fileURLWithPath: path, isDirectory: true)] = (session: URL(fileURLWithPath: path).lastPathComponent, takes: [])
            }
            for (folder, group) in groups where fm.fileExists(atPath: folder.path) {
                let portable = group.takes.sorted { $0.info.createdAt < $1.info.createdAt }.map { Self.portable($0, in: folder) }
                guard let body = try? encoder.encode(portable), self.lastSessionFile[folder.path] != body else { continue }
                let file = SessionFile(session: group.session, savedAt: Date(), takes: portable)
                guard let data = try? encoder.encode(file) else { continue }
                if (try? data.write(to: folder.appendingPathComponent(Self.sessionFileName), options: .atomic)) != nil {
                    self.lastSessionFile[folder.path] = body
                }
            }
        }
    }

    /// Paths inside the folder become relative ("All Takes/Take 001.mov"); others stay as they are.
    private static func portable(_ take: ReceivedTake, in folder: URL) -> ReceivedTake {
        let base = folder.standardizedFileURL.path + "/"
        func rel(_ path: String) -> String {
            let p = URL(fileURLWithPath: path).standardizedFileURL.path
            return p.hasPrefix(base) ? String(p.dropFirst(base.count)) : p
        }
        var t = take
        t.partialPath = rel(t.partialPath)
        t.finalPath = t.finalPath.map(rel)
        t.goodPath = t.goodPath.map(rel)
        t.photoPath = t.photoPath.map(rel)
        t.shots = t.shots?.map { ProductShot(path: rel($0.path), at: $0.at) }
        return t
    }

    /// The reverse: relative paths are joined to the folder, and a full path that no longer
    /// exists is looked for in the same place inside this folder (it was moved with it).
    private static func resolved(_ take: ReceivedTake, in folder: URL) -> ReceivedTake {
        let fm = FileManager.default
        func abs(_ path: String) -> String {
            guard path.hasPrefix("/") else { return folder.appendingPathComponent(path).path }
            if fm.fileExists(atPath: path) { return path }
            let url = URL(fileURLWithPath: path)
            let moved = folder.appendingPathComponent(url.deletingLastPathComponent().lastPathComponent)
                .appendingPathComponent(url.lastPathComponent)
            return fm.fileExists(atPath: moved.path) ? moved.path : path
        }
        var t = take
        t.partialPath = abs(t.partialPath)
        t.finalPath = t.finalPath.map(abs)
        t.goodPath = t.goodPath.map(abs)
        t.photoPath = t.photoPath.map(abs)
        t.shots = t.shots?.map { ProductShot(path: abs($0.path), at: $0.at) }
        return t
    }

    // MARK: Renaming

    /// Renames the session and its folder, and keeps every take with it. Returns a reason when
    /// it can't, and changes nothing then.
    @discardableResult
    func renameSession(to newName: String) -> String? {
        let new = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let old = sessionName
        guard !new.isEmpty, new != old else { return nil }
        let fm = FileManager.default
        let inSession = takes.filter { $0.info.session == old }
        if inSession.contains(where: { !$0.saved }) {
            return "A take is still coming in from the phone. Rename the session once it's saved."
        }
        if inSession.contains(where: { isBusy($0.id) }) {
            return "Captions or a product lookup are still running. Try again in a moment."
        }
        if knownSessions.contains(new) {
            return "There's already a session called \(new). Pick it from Sessions to go back to it."
        }
        let from = sessionDirectory(for: old)
        let outside = sessionFolders[old] != nil
        let to: URL = {
            let safe = new.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            return from.deletingLastPathComponent().appendingPathComponent(safe, isDirectory: true)
        }()
        if fm.fileExists(atPath: from.path), from.standardizedFileURL != to.standardizedFileURL {
            if fm.fileExists(atPath: to.path) {
                return "There's already a folder called \(to.lastPathComponent) next to this one."
            }
            // Final Cut points at files it hasn't copied into its library yet; moving the folder
            // would make those clips go offline in Final Cut.
            let prefix = from.standardizedFileURL.path + "/"
            let sent = FinalCut.sentMedia(in: from.appendingPathComponent(".finalcut", isDirectory: true))
                .filter { $0.path.hasPrefix(prefix) && fm.fileExists(atPath: $0.path) }
            let copied = fcpLibrary.map { FinalCut.copiesInLibrary(of: sent, library: $0) } ?? []
            let linked = sent.subtracting(copied).count
            if linked > 0 {
                return "Final Cut is still using \(linked) file\(linked == 1 ? "" : "s") from this session's folder, so renaming the folder would make \(linked == 1 ? "it" : "them") go offline there. Rename it after Final Cut has copied them into its library, or start a New Session instead."
            }
            do {
                try fm.moveItem(at: from, to: to)
            } catch {
                return "Couldn't rename the folder: \(error.localizedDescription)"
            }
            let oldPrefix = from.standardizedFileURL.path + "/"
            let newPrefix = to.standardizedFileURL.path + "/"
            func moved(_ path: String) -> String {
                let p = URL(fileURLWithPath: path).standardizedFileURL.path
                return p.hasPrefix(oldPrefix) ? newPrefix + p.dropFirst(oldPrefix.count) : path
            }
            for i in takes.indices {
                takes[i].partialPath = moved(takes[i].partialPath)
                takes[i].finalPath = takes[i].finalPath.map(moved)
                takes[i].goodPath = takes[i].goodPath.map(moved)
                takes[i].photoPath = takes[i].photoPath.map(moved)
                takes[i].shots = takes[i].shots?.map { ProductShot(path: moved($0.path), at: $0.at) }
            }
            importedPhotos[old] = importedPhotos[old]?.map(moved)
            for k in heldPhotos.indices where heldPhotos[k].session == old { heldPhotos[k].path = moved(heldPhotos[k].path) }
            let oldKey = from.standardizedFileURL.path
            sessionFileQueue.async { self.lastSessionFile[oldKey] = nil }
        }
        sessionFolders[old] = nil
        if outside { sessionFolders[new] = to }
        for i in takes.indices where takes[i].info.session == old { takes[i].info.session = new }
        for (k, v) in renamedSessions where v == old { renamedSessions[k] = new }
        renamedSessions[old] = new
        // The new name is a session in its own right now, not an old name for another one.
        renamedSessions[new] = nil
        UserDefaults.standard.set(renamedSessions, forKey: "renamedSessions")
        if let waiting = pendingImports.removeValue(forKey: old) { pendingImports[new] = waiting }
        if roughCutSent.remove(old) != nil { roughCutSent.insert(new) }
        if let sent = lastSends.removeValue(forKey: old) { recordSend(new, sent, append: false) }
        if let done = importedPhotos.removeValue(forKey: old) { importedPhotos[new] = done; saveImportedPhotos() }
        for k in heldPhotos.indices where heldPhotos[k].session == old { heldPhotos[k].session = new }
        saveHeldPhotos()
        sessionName = new
        UserDefaults.standard.set(new, forKey: "sessionName")
        // First that it's the same session under a new name, so the phone keeps its part and
        // take numbers; then the name itself.
        broadcast(.sessionRenamed(old: old, new: new))
        broadcast(.session(name: new, nextTake: nextTakeNumber(for: new)))
        persist()
        refreshProjects()
        return nil
    }
}
#endif
