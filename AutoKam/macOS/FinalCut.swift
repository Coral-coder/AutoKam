#if os(macOS)
import AppKit
import AVFoundation
import ImageIO

/// Sends takes to Final Cut Pro as FCPXML, in the background: clips into an event (keyworded by
/// segment, kept takes marked Favorite), and a rough-cut project of the kept takes in segment
/// order. Final Cut can't edit an existing project from outside, so each rough cut arrives as a
/// new project version.
enum FinalCut {
    static let bundleID = "com.apple.FinalCut"

    static var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
    static var isInstalled: Bool { appURL != nil }

    /// Final Cut's version on this Mac, e.g. [13, 0, 1]. nil when it can't be read.
    static var version: [Int]? {
        guard let url = appURL,
              let text = Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        else { return nil }
        let parts = text.split(separator: ".").compactMap { Int($0.prefix { $0.isNumber }) }
        return parts.isEmpty ? nil : parts
    }

    /// Color Conform travels in FCPXML 1.11, which Final Cut Pro 10.7 and later read (10.6 writes
    /// 1.10, 10.8 writes 1.12). A version that can't be read counts as current.
    static var readsColorConform: Bool {
        guard let parts = version, let major = parts.first else { return true }
        if major != 10 { return major > 10 }
        return parts.count > 1 && parts[1] >= 7
    }

    /// How a product photo (a standard, SDR picture) goes into an HDR rough cut.
    enum PhotoHDR: String, CaseIterable, Identifiable {
        /// Final Cut converts it to HDR: the photo's white sits at 75% HLG, the level for
        /// standard white in an HDR picture.
        case standard
        /// Final Cut converts it to HDR: the photo's white goes all the way to 100% HLG.
        case bright
        /// Left as it is, as before.
        case off

        var id: String { rawValue }

        var label: String {
            switch self {
            case .standard: return "Convert to HDR (75%, standard white)"
            case .bright: return "Convert to HDR (100%, brightest)"
            case .off: return "Leave as they are"
            }
        }

        /// Final Cut's name for the conversion in FCPXML (Color Conform, set by hand).
        var conformType: String? {
            switch self {
            case .standard: return "conformSDRtoHLG75"
            case .bright: return "conformSDRtoHLG100"
            case .off: return nil
            }
        }
    }

    /// The Color Conform a still carries so Final Cut converts it from SDR to HDR (HLG). The two
    /// peak values are required by the format and only used by PQ conversions.
    private static func colorConform(_ type: String) -> String {
        "<adjust-colorConform enabled=\"1\" autoOrManual=\"manual\" conformType=\"\(type)\" peakNitsOfPQSource=\"1000\" peakNitsOfSDRToPQSource=\"203\"/>"
    }

    private static let plainVersion = "<fcpxml version=\"1.10\">"
    private static let conformVersion = "<fcpxml version=\"1.11\">"

    /// Whether `document` carries a Color Conform (and so is FCPXML 1.11).
    static func usesColorConform(_ document: String) -> Bool { document.contains(conformVersion) }

    /// The same document as FCPXML 1.10, without the Color Conform: what went out before, for
    /// a Final Cut that doesn't read 1.11.
    static func withoutColorConform(_ document: String) -> String {
        var plain = document.replacingOccurrences(of: conformVersion, with: plainVersion)
        for type in PhotoHDR.allCases.compactMap(\.conformType) {
            plain = plain.replacingOccurrences(of: colorConform(type), with: "")
        }
        return plain
    }

    struct Clip {
        var url: URL
        var name: String
        var uid: String
        var segment: Int?
        var good: Bool
        /// Caption lines, timed from the start of this file. Not put on the timeline: each video
        /// has one .srt next to it instead (File > Import > Captions in Final Cut).
        var captions: [Transcriber.Line] = []
        /// A text card (e.g. ingredients) shown over the clip.
        var overlay: Overlay? = nil
        /// Stills (product photos) shown over the clip, each from its own time. More than one
        /// can be on a clip (her ask, Dec 23: pictures she checks for a clip).
        var photos: [Photo] = []
        /// Only this part of the file (seconds), for a take split into parts. nil: all of it.
        var from: Double? = nil
        var to: Double? = nil
        /// The chapter this clip starts (a chapter marker on its first frame).
        var chapter: String? = nil
    }

    /// Where the rough cut's chapters and suggested ad breaks fell (seconds into the rough cut).
    struct TimelineMarks {
        var chapters: [(at: Double, name: String)] = []
        var adBreaks: [(at: Double, why: String)] = []
    }

    struct Photo {
        var url: URL
        var start: Double     // seconds into the clip
        var duration: Double
        /// Where it goes in the picture (fitted inside): 0-1, origin top-left.
        var box: CGRect
    }

    struct Overlay {
        var title: String
        var text: String
        var start: Double     // seconds into the clip
        var duration: Double
        /// Where it goes in the picture: 0–1, origin top-left.
        var box: CGRect
    }

    /// What Final Cut needs to know about a movie file.
    private struct Media {
        var frames: Int       // duration in frames
        var fps: Int
        var width: Int
        var height: Int
        var audioChannels: Int
        var audioRate: Int
        var hasAudio: Bool
        /// Filmed in HDR (HLG).
        var hdr = false
    }

    /// The first frame and how many, of the part of the file the clip uses.
    private static func frames(of clip: Clip, _ m: Media) -> (first: Int, count: Int) {
        let first = min(m.frames - 1, max(0, Int(((clip.from ?? 0) * Double(m.fps)).rounded())))
        let last = clip.to.map { min(m.frames, max(first + 1, Int(($0 * Double(m.fps)).rounded()))) } ?? m.frames
        return (first, max(1, last - first))
    }

    private static func inspect(_ url: URL) async -> Media? {
        let asset = AVURLAsset(url: url)
        // The picture's length, not the longest track's: sound running past the last frame
        // would otherwise show as black at the end of the clip.
        let seconds = await Remux.pictureLength(asset)
        guard seconds > 0 else { return nil }
        var fps = 30, width = 1920, height = 1080
        var hdr = false
        if let video = try? await asset.loadTracks(withMediaType: .video).first {
            if let description = try? await video.load(.formatDescriptions).first,
               let transfer = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String {
                hdr = transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
            }
            let rate = (try? await video.load(.nominalFrameRate)) ?? 30
            fps = rate > 45 ? 60 : rate > 27 ? 30 : max(Int(rate.rounded()), 24)
            if let size = try? await video.load(.naturalSize), let transform = try? await video.load(.preferredTransform) {
                let shown = size.applying(transform)
                width = Int(abs(shown.width).rounded()); height = Int(abs(shown.height).rounded())
            }
        }
        var channels = 2, sampleRate = 48_000, hasAudio = false
        if let audio = try? await asset.loadTracks(withMediaType: .audio).first {
            hasAudio = true
            if let description = try? await audio.load(.formatDescriptions).first,
               let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee {
                channels = Int(asbd.mChannelsPerFrame)
                sampleRate = Int(asbd.mSampleRate)
            }
        }
        // The tiny nudge keeps 599.9999 from becoming 599 frames.
        let frames = max(1, Int((seconds * Double(fps) + 1e-6).rounded(.down)))
        return Media(frames: frames, fps: fps, width: width, height: height,
                     audioChannels: max(channels, 1), audioRate: sampleRate, hasAudio: hasAudio, hdr: hdr)
    }

    /// Imports clips into `event` and, if given, a project made of `timeline` (in order).
    /// Returns false if Final Cut isn't installed or nothing could be read.
    @discardableResult
    /// `timeline.segments`: one entry per segment in order, each holding that segment's takes from
    /// oldest to latest. Each segment is one item: a single take, or an audition with the kept
    /// (otherwise latest) take active and the others inside it.
    static func send(event: String, clips: [Clip], timeline: (name: String, segments: [[Clip]])?,
                     library: URL?, writeTo folder: URL, copyMedia: Bool = true, photoHDR: PhotoHDR = .off,
                     marks: ((TimelineMarks) -> Void)? = nil) async -> Bool {
        guard let app = appURL,
              let document = await document(event: event, clips: clips, timeline: timeline, library: library,
                                            copyMedia: copyMedia, photoHDR: photoHDR, marks: marks)
        else { return false }
        return await openInFinalCut(document, in: folder, with: app)
    }

    /// Writes `document` into `folder` and hands it to Final Cut, in the background.
    private static func openInFinalCut(_ document: String, in folder: URL, with app: URL) async -> Bool {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let file = folder.appendingPathComponent("autokam-\(stamp).fcpxml")
        guard (try? document.write(to: file, atomically: true, encoding: .utf8)) != nil else { return false }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false // keep Final Cut in the background
        return await withCheckedContinuation { continuation in
            NSWorkspace.shared.open([file], withApplicationAt: app, configuration: configuration) { _, error in
                continuation.resume(returning: error == nil)
            }
        }
    }

    /// Photos on their own, for photos she drops in after the rough cut went: one clip each in
    /// `event` (the session's event), and nothing else (no takes, no project). `takes`: the
    /// session's take files. When one of them is HDR, each photo carries the same Color Conform
    /// it gets in the rough cut, so Final Cut converts it from SDR to HDR.
    static func sendPhotos(event: String, photos: [URL], takes: [URL], library: URL?, writeTo folder: URL,
                           copyMedia: Bool, photoHDR: PhotoHDR) async -> Bool {
        guard let app = appURL,
              let document = await photosDocument(event: event, photos: photos, takes: takes, library: library,
                                                  copyMedia: copyMedia, photoHDR: photoHDR)
        else { return false }
        return await openInFinalCut(document, in: folder, with: app)
    }

    /// The FCPXML for `sendPhotos`. Each still is described as in the rough cut (same format and
    /// asset), as a 4 second clip, the length a photo has in the rough cut. FCPXML 1.11 when a
    /// photo carries a Color Conform, otherwise 1.10.
    static func photosDocument(event: String, photos: [URL], takes: [URL], library: URL?,
                               copyMedia: Bool, photoHDR: PhotoHDR) async -> String? {
        var hdrProject = false
        for url in takes {
            if let m = await inspect(url), m.hdr { hdrProject = true; break }
        }
        let photoConform = hdrProject && readsColorConform ? photoHDR.conformType : nil
        var resources: [String] = []
        var clips: [String] = []
        var next = 1
        func newID() -> String { defer { next += 1 }; return "r\(next)" }
        var conformed = false
        for url in photos {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  var w = props[kCGImagePropertyPixelWidth] as? Int, var h = props[kCGImagePropertyPixelHeight] as? Int
            else { continue }
            if let orientation = props[kCGImagePropertyOrientation] as? Int, orientation >= 5 { swap(&w, &h) }
            let formatID = newID()
            resources.append("<format id=\"\(formatID)\" name=\"FFVideoFormatRateUndefined\" width=\"\(w)\" height=\"\(h)\" colorSpace=\"1-13-1\"/>")
            let id = newID()
            let name = xml(url.deletingPathExtension().lastPathComponent)
            let src = xml(url.absoluteString)
            resources.append("<asset id=\"\(id)\" name=\"\(name)\" uid=\"\(src)\" start=\"0s\" duration=\"0s\" hasVideo=\"1\" format=\"\(formatID)\" videoSources=\"1\"><media-rep kind=\"original-media\" src=\"\(src)\"/></asset>")
            // A picture that is already HDR (HLG or PQ) needs no conversion.
            let hdr = CGImageSourceCreateImageAtIndex(source, 0, nil)?.colorSpace.map { CGColorSpaceUsesITUR_2100TF($0) } ?? false
            var conform = ""
            if let photoConform, !hdr {
                conform = colorConform(photoConform)
                conformed = true
            }
            clips.append("<asset-clip ref=\"\(id)\" name=\"\(name)\" start=\"0s\" duration=\"4s\" format=\"\(formatID)\">\(conform)</asset-clip>")
        }
        guard !clips.isEmpty else { return nil }
        let eventXML = "<event name=\"\(xml(event))\">\n\(clips.joined(separator: "\n"))\n</event>"
        // Final Cut matches the library by its exact URL, as a folder (ending in "/").
        let body = library.map { lib -> String in
            var location = URL(fileURLWithPath: lib.path, isDirectory: true).absoluteString
            if !location.hasSuffix("/") { location += "/" }
            return "<library location=\"\(xml(location))\">\n\(eventXML)\n</library>"
        } ?? eventXML
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE fcpxml>
        \(conformed ? conformVersion : plainVersion)
            \(copyMedia ? "<import-options><option key=\"copy assets\" value=\"1\"/></import-options>" : "")
            <resources>
            \(resources.joined(separator: "\n"))
            </resources>
            \(body)
        </fcpxml>
        """
    }

    /// The FCPXML for `send`. `compound`: no event, project or library: the timeline becomes
    /// one compound clip on its own, for dragging onto a project that's open in Final Cut
    /// (Apple: clips dragged onto a timeline are inserted where they're dropped).
    /// `photoHDR`: how product photos go into an HDR rough cut. When Final Cut is to convert
    /// them, each photo carries a Color Conform and the document is FCPXML 1.11; in every other
    /// case the document is FCPXML 1.10, exactly as before.
    static func document(event: String, clips: [Clip], timeline: (name: String, segments: [[Clip]])?,
                         library: URL?, copyMedia: Bool = true, photoHDR: PhotoHDR = .off,
                         marks: ((TimelineMarks) -> Void)? = nil, compound: Bool = false) async -> String? {
        var all: [Clip] = clips
        for clip in (timeline?.segments ?? []).flatMap({ $0 }) where !all.contains(where: { $0.url == clip.url }) { all.append(clip) }
        var media: [URL: Media] = [:]
        for clip in all { media[clip.url] = await inspect(clip.url) }
        let usable = all.filter { media[$0.url] != nil }
        guard !usable.isEmpty else { return nil }
        var compoundClip: String?

        // One <format> per frame rate and size, one <asset> per file.
        var formats: [String: String] = [:]
        var resources: [String] = []
        var assetIDs: [URL: String] = [:]
        var assetFormat: [URL: String] = [:]
        var next = 1
        func newID() -> String { defer { next += 1 }; return "r\(next)" }
        for clip in usable {
            let m = media[clip.url]!
            let key = "\(m.width)x\(m.height)p\(m.fps)\(m.hdr ? "hlg" : "")"
            let formatID: String
            if let existing = formats[key] {
                formatID = existing
            } else {
                formatID = newID()
                formats[key] = formatID
                resources.append("<format id=\"\(formatID)\" frameDuration=\"1/\(m.fps)s\" width=\"\(m.width)\" height=\"\(m.height)\" colorSpace=\"\(m.hdr ? "9-18-9 (Rec. 2020 HLG)" : "1-1-1 (Rec. 709)")\"/>")
            }
            let id = newID()
            assetIDs[clip.url] = id
            assetFormat[clip.url] = formatID
            let audio = m.hasAudio ? " hasAudio=\"1\" audioSources=\"1\" audioChannels=\"\(m.audioChannels)\" audioRate=\"\(m.audioRate)\"" : ""
            resources.append("""
            <asset id="\(id)" name="\(xml(clip.name))" uid="\(xml(clip.uid))" start="0s" duration="\(m.frames)/\(m.fps)s" hasVideo="1" format="\(formatID)"\(audio)>
                <media-rep kind="original-media" src="\(xml(clip.url.absoluteString))"/>
            </asset>
            """)
        }

        // Stills: one format and asset per photo.
        var photoAssets: [URL: (id: String, width: Int, height: Int, hdr: Bool)] = [:]
        for clip in (timeline?.segments ?? []).flatMap({ $0 }) {
            for photo in clip.photos {
            guard photoAssets[photo.url] == nil,
                  let source = CGImageSourceCreateWithURL(photo.url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  var w = props[kCGImagePropertyPixelWidth] as? Int, var h = props[kCGImagePropertyPixelHeight] as? Int
            else { continue }
            if let orientation = props[kCGImagePropertyOrientation] as? Int, orientation >= 5 { swap(&w, &h) }
            let formatID = newID()
            resources.append("<format id=\"\(formatID)\" name=\"FFVideoFormatRateUndefined\" width=\"\(w)\" height=\"\(h)\" colorSpace=\"1-13-1\"/>")
            let id = newID()
            let name = xml(photo.url.deletingPathExtension().lastPathComponent)
            let src = xml(photo.url.absoluteString)
            resources.append("<asset id=\"\(id)\" name=\"\(name)\" uid=\"\(src)\" start=\"0s\" duration=\"0s\" hasVideo=\"1\" format=\"\(formatID)\" videoSources=\"1\"><media-rep kind=\"original-media\" src=\"\(src)\"/></asset>")
            // A picture that is already HDR (HLG or PQ) needs no conversion.
            let hdr = CGImageSourceCreateImageAtIndex(source, 0, nil)?.colorSpace.map { CGColorSpaceUsesITUR_2100TF($0) } ?? false
            photoAssets[photo.url] = (id, w, h, hdr)
            }
        }

        // Product photos are standard (SDR) pictures. In an HDR rough cut (the project is HDR as
        // soon as one take is, see projectLead below) Final Cut converts each one itself when
        // its still carries a Color Conform. Not when she turned that off, and not for a Final
        // Cut too old to read it.
        let hdrProject = (timeline?.segments ?? []).flatMap { $0 }.contains { media[$0.url]?.hdr == true }
        let photoConform = hdrProject && readsColorConform ? photoHDR.conformType : nil
        var conformed = false

        // Basic Title, for overlays.
        let needsTitle = (timeline?.segments ?? []).flatMap { $0 }.contains { $0.overlay != nil }
        let titleEffect = needsTitle ? newID() : nil
        if let titleEffect {
            resources.append("<effect id=\"\(titleEffect)\" name=\"Basic Title\" uid=\".../Titles.localized/Bumper:Opener.localized/Basic Title.localized/Basic Title.moti\"/>")
        }

        func assetClip(_ clip: Clip, offset: String? = nil, lane: Int? = nil, enabled: Bool = true, markers: Bool,
                       extraMarkers: [Double: String] = [:]) -> String? {
            guard let m = media[clip.url], let id = assetIDs[clip.url], let format = assetFormat[clip.url] else { return nil }
            let (first, count) = frames(of: clip, m)
            let duration = "\(count)/\(m.fps)s"
            var inner = ""
            if markers {
                if let segment = clip.segment {
                    inner += "<keyword start=\"0s\" duration=\"\(duration)\" value=\"Seg \(String(format: "%02d", segment))\"/>"
                }
                if clip.good { inner += "<rating start=\"0s\" duration=\"\(duration)\" value=\"favorite\"/>" }
            }
            if !markers, let overlay = clip.overlay, let titleEffect {
                let s = Int((overlay.start * Double(m.fps)).rounded(.down))
                if s >= first, s < first + count {
                    let e = min(first + count, s + max(1, Int((overlay.duration * Double(m.fps)).rounded())))
                    let style = "ts\(next)"
                    next += 1
                    // Position: FCP measures from the centre, in percent of the frame height, y up.
                    let aspect = Double(m.width) / Double(max(m.height, 1))
                    let x = (Double(overlay.box.midX) - 0.5) * aspect * 100
                    let y = (0.5 - Double(overlay.box.midY)) * 100
                    // The whole list, never cut: at the usual size when it fits its box, otherwise
                    // the text gets smaller until all of it fits.
                    let boxW = Double(overlay.box.width) * Double(m.width)
                    let boxH = Double(overlay.box.height) * Double(m.height)
                    var fontSize = max(18, Int(Double(m.height) * 0.022))
                    var lines = wrap(overlay.text, width: max(8, Int(boxW / (Double(fontSize) * 0.55))))
                    while fontSize > 4 && Double(lines.count + 1) * Double(fontSize) * 1.25 > boxH {
                        fontSize -= 1
                        lines = wrap(overlay.text, width: max(8, Int(boxW / (Double(fontSize) * 0.55))))
                    }
                    let body = xml(overlay.title.uppercased() + "\n" + lines.joined(separator: "\n"))
                        .replacingOccurrences(of: "\n", with: "&#xA;")
                    inner += "<title ref=\"\(titleEffect)\" lane=\"2\" offset=\"\(s)/\(m.fps)s\" name=\"\(xml(overlay.title))\" start=\"0s\" duration=\"\(e - s)/\(m.fps)s\">"
                        + "<text><text-style ref=\"\(style)\">\(body)</text-style></text>"
                        + "<text-style-def id=\"\(style)\"><text-style font=\"Helvetica Neue\" fontSize=\"\(fontSize)\" fontFace=\"Medium\" fontColor=\"1 1 1 1\" shadowColor=\"0 0 0 0.8\" shadowOffset=\"3 315\" alignment=\"left\"/></text-style-def>"
                        + "<adjust-transform position=\"\(String(format: "%.3f", x)) \(String(format: "%.3f", y))\"/>"
                        + "</title>"
                }
            }
            // Each picture on its own lane above the clip (a later one over an earlier one
            // where their times meet; nothing is cropped).
            for (k, photo) in (markers ? [] : clip.photos).enumerated() {
                guard let still = photoAssets[photo.url] else { continue }
                let s = Int((photo.start * Double(m.fps)).rounded(.down))
                if s >= first, s < first + count {
                    let e = min(first + count, s + max(1, Int((photo.duration * Double(m.fps)).rounded())))
                    // Final Cut fits a still to the frame; scale that down to fit the box.
                    let frameW = Double(m.width), frameH = Double(m.height)
                    let aspect = Double(still.width) / Double(max(still.height, 1))
                    let fittedW = aspect > frameW / frameH ? frameW : frameH * aspect
                    let fittedH = aspect > frameW / frameH ? frameW / aspect : frameH
                    let scale = min(Double(photo.box.width) * frameW / fittedW, Double(photo.box.height) * frameH / fittedH)
                    // The whole photo, at the box's top-left corner (FCP places by its centre).
                    let centreX = Double(photo.box.minX) * frameW + fittedW * scale / 2
                    let centreY = Double(photo.box.minY) * frameH + fittedH * scale / 2
                    let x = (centreX / frameW - 0.5) * (frameW / frameH) * 100
                    let y = (0.5 - centreY / frameH) * 100
                    let name = xml(photo.url.deletingPathExtension().lastPathComponent)
                    // The Color Conform comes after the transform (Apple's FCPXML 1.11 DTD).
                    var conform = ""
                    if let photoConform, !still.hdr {
                        conform = colorConform(photoConform)
                        conformed = true
                    }
                    inner += "<video ref=\"\(still.id)\" lane=\"\(3 + k)\" offset=\"\(s)/\(m.fps)s\" name=\"\(name)\" start=\"0s\" duration=\"\(e - s)/\(m.fps)s\">"
                        + "<adjust-transform position=\"\(String(format: "%.3f", x)) \(String(format: "%.3f", y))\" scale=\"\(String(format: "%.4f", scale)) \(String(format: "%.4f", scale))\"/>"
                        + conform
                        + "</video>"
                }
            }
            // Markers come after the titles and stills (Apple's FCPXML DTD: anchored items, then
            // markers). Their times are in the file's own time, like the clip's start.
            if !markers {
                if let chapter = clip.chapter {
                    inner += "<chapter-marker start=\"\(first)/\(m.fps)s\" duration=\"1/\(m.fps)s\" value=\"\(xml(chapter))\" posterOffset=\"0s\"/>"
                }
                for (at, why) in extraMarkers.sorted(by: { $0.key < $1.key }) {
                    let f = min(first + count - 1, max(first, Int((at * Double(m.fps)).rounded())))
                    inner += "<marker start=\"\(f)/\(m.fps)s\" duration=\"1/\(m.fps)s\" value=\"\(xml(why))\" completed=\"0\"/>"
                }
            }
            let offsetAttr = offset.map { " offset=\"\($0)\"" } ?? ""
            let laneAttr = lane.map { " lane=\"\($0)\"" } ?? ""
            let enabledAttr = enabled ? "" : " enabled=\"0\""
            let name = clip.from == nil ? clip.name : "\(clip.name) part"
            return "<asset-clip ref=\"\(id)\"\(laneAttr) name=\"\(xml(name))\"\(offsetAttr) start=\"\(first)/\(m.fps)s\" duration=\"\(duration)\" format=\"\(format)\" tcFormat=\"NDF\" audioRole=\"dialogue\"\(enabledAttr)>\(inner)</asset-clip>"
        }

        var eventBody = clips.compactMap { assetClip($0, markers: true) }.joined(separator: "\n")
        // The project takes its size, frame rate and colour space from the takes themselves, so
        // nothing has to be set by hand in Final Cut: an HDR take makes an HDR (Rec. 2020 HLG)
        // project, standard takes a Rec. 709 one.
        let timelineClips = timeline?.segments.flatMap { $0 }.filter { media[$0.url] != nil } ?? []
        let projectLead = timelineClips.first { media[$0.url]?.hdr == true } ?? timelineClips.first
        if let timeline, let first = projectLead,
           let format = assetFormat[first.url], let fps = media[first.url]?.fps {
            // One item per segment on the primary storyline, end to end. A segment with more
            // than one take is an audition: the chosen take (the last one kept, otherwise the
            // last one) is active and is the only one that plays or takes time; the other takes
            // stay inside the audition, one click away (Clip > Audition > Open, or Y).
            let sequenceFormat = format
            // First where each segment lands, then where ad breaks would suit (between parts,
            // and long pauses), then the items with their markers.
            struct Row { var ordered: [Clip]; var position: Int; var length: Int }
            var rows: [Row] = []
            var position = 0 // in sequence frames
            for segment in timeline.segments {
                let takes = segment.filter { media[$0.url] != nil }
                guard !takes.isEmpty else { continue }
                let pickIndex = takes.lastIndex(where: { $0.good }) ?? takes.count - 1
                let ordered = [takes[pickIndex]] + takes.enumerated().filter { $0.offset != pickIndex }.map(\.element).reversed()
                let pick = media[ordered[0].url]!
                let pickFrames = frames(of: ordered[0], pick).count
                // Whole numbers only: floating point can land a hair under and lose a frame.
                let length = max(1, pick.fps == fps ? pickFrames : pickFrames * fps / pick.fps)
                rows.append(Row(ordered: ordered, position: position, length: length))
                position += length
            }
            let seconds = { (frames: Int) in Double(frames) / Double(fps) }
            // Candidates: (row, seconds into the pick's file, seconds into the rough cut, score, why).
            var candidates: [(row: Int, at: Double, cut: Double, score: Double, why: String)] = []
            for (r, row) in rows.enumerated() {
                let pick = row.ordered[0]
                let start = pick.from ?? 0
                if r > 0 {
                    candidates.append((row: r, at: start, cut: seconds(row.position), score: 3, why: "Ad break? Between parts"))
                }
                let end = start + seconds(row.length)
                let lines = pick.captions.sorted { $0.start < $1.start }
                for (a, b) in zip(lines, lines.dropFirst()) where b.start - a.end >= 2 {
                    let at = (a.end + b.start) / 2
                    guard at > start + 5, at < end - 5 else { continue }
                    candidates.append((row: r, at: at, cut: seconds(row.position) + at - start, score: b.start - a.end, why: "Ad break? Pause"))
                }
            }
            // The best ones, at least two and a half minutes apart, none in the first minute.
            var chosen: [(row: Int, at: Double, cut: Double, why: String)] = []
            for c in candidates.sorted(by: { $0.score > $1.score }) where c.cut >= 60 {
                if chosen.contains(where: { abs($0.cut - c.cut) < 150 }) { continue }
                chosen.append((row: c.row, at: c.at, cut: c.cut, why: c.why))
            }
            var result = TimelineMarks()
            result.adBreaks = chosen.sorted { $0.cut < $1.cut }.map { (at: $0.cut, why: $0.why) }
            var spine: [String] = []
            for (r, row) in rows.enumerated() {
                let offset = "\(row.position)/\(fps)s"
                if let chapter = row.ordered[0].chapter { result.chapters.append((at: seconds(row.position), name: chapter)) }
                var items: [String] = []
                for (i, clip) in row.ordered.enumerated() {
                    // The pick carries its pauses; every take in the audition keeps the
                    // between-parts mark at its own first frame.
                    var breaks: [Double: String] = [:]
                    for c in chosen where c.row == r {
                        if i == 0 { breaks[c.at] = c.why } else if c.why.hasSuffix("parts") { breaks[clip.from ?? 0] = c.why }
                    }
                    if let item = assetClip(clip, offset: offset, markers: false, extraMarkers: breaks) { items.append(item) }
                }
                guard !items.isEmpty else { continue }
                if items.count == 1 {
                    spine.append(items[0])
                } else {
                    spine.append("<audition offset=\"\(offset)\">\(items.joined())</audition>")
                }
            }
            marks?(result)
            if compound {
                // A compound clip: the sequence is a shared resource, the clip refers to it.
                let mediaID = newID()
                resources.append("""
                <media id="\(mediaID)" name="\(xml(timeline.name))">
                    <sequence format="\(sequenceFormat)" tcStart="0s" tcFormat="NDF" audioLayout="stereo" audioRate="48k">
                        <spine>
                        \(spine.joined(separator: "\n"))
                        </spine>
                    </sequence>
                </media>
                """)
                compoundClip = "<ref-clip ref=\"\(mediaID)\" name=\"\(xml(timeline.name))\" duration=\"\(position)/\(fps)s\"/>"
            } else {
            eventBody += """

            <project name="\(xml(timeline.name))">
                <sequence format="\(sequenceFormat)" tcStart="0s" tcFormat="NDF" audioLayout="stereo" audioRate="48k">
                    <spine>
                    \(spine.joined(separator: "\n"))
                    </spine>
                </sequence>
            </project>
            """
            }
        }
        if compound {
            guard let compoundClip else { return nil }
            return """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE fcpxml>
            \(conformed ? conformVersion : plainVersion)
                <resources>
                \(resources.joined(separator: "\n"))
                </resources>
                \(compoundClip)
            </fcpxml>
            """
        }
        let eventXML = "<event name=\"\(xml(event))\">\n\(eventBody)\n</event>"
        // Final Cut matches the library by its exact URL, as a folder (ending in "/").
        let body = library.map { lib -> String in
            var location = URL(fileURLWithPath: lib.path, isDirectory: true).absoluteString
            if !location.hasSuffix("/") { location += "/" }
            return "<library location=\"\(xml(location))\">\n\(eventXML)\n</library>"
        } ?? eventXML
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE fcpxml>
        \(conformed ? conformVersion : plainVersion)
            \(copyMedia ? "<import-options><option key=\"copy assets\" value=\"1\"/></import-options>" : "")
            <resources>
            \(resources.joined(separator: "\n"))
            </resources>
            \(body)
        </fcpxml>
        """
    }

    /// Every media file AutoKam has sent to Final Cut from `folder` (read from the FCPXML it wrote).
    static func sentMedia(in folder: URL) -> Set<URL> {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var media = Set<URL>()
        for file in files where file.pathExtension == "fcpxml" {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            for part in text.components(separatedBy: "src=\"").dropFirst() {
                guard let end = part.firstIndex(of: "\"") else { continue }
                let raw = String(part[..<end]).replacingOccurrences(of: "&amp;", with: "&")
                    .replacingOccurrences(of: "&apos;", with: "'").replacingOccurrences(of: "&quot;", with: "\"")
                if let url = URL(string: raw), url.isFileURL { media.insert(url.standardizedFileURL) }
            }
        }
        return media
    }

    /// Which of `files` the library holds its own copy of (a real file of the same size in the
    /// library's Original Media, not a link back to ours). Only reads the library — AutoKam never
    /// changes or deletes anything inside a Final Cut library.
    static func copiesInLibrary(of files: Set<URL>, library: URL) -> Set<URL> {
        let scoped = library.startAccessingSecurityScopedResource()
        defer { if scoped { library.stopAccessingSecurityScopedResource() } }
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        var bySize: [Int: [String]] = [:]
        if let walker = FileManager.default.enumerator(at: library, includingPropertiesForKeys: keys) {
            for case let url as URL in walker {
                let name = url.lastPathComponent
                if name == "Render Files" || name == "Transcoded Media" || name == "Analysis Files" || name == "Shared Items" {
                    walker.skipDescendants(); continue
                }
                guard url.path.contains("/Original Media/"),
                      let values = try? url.resourceValues(forKeys: Set(keys)),
                      values.isRegularFile == true, values.isSymbolicLink != true,
                      let size = values.fileSize else { continue }
                bySize[size, default: []].append(url.deletingPathExtension().lastPathComponent)
            }
        }
        var copied = Set<URL>()
        for file in files {
            guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > 0 else { continue }
            let stem = file.deletingPathExtension().lastPathComponent
            if bySize[size]?.contains(where: { $0.hasPrefix(stem) }) == true { copied.insert(file) }
        }
        return copied
    }

    /// Wraps text to lines of about `width` characters. Nothing is left out.
    private static func wrap(_ text: String, width: Int) -> [String] {
        var lines: [String] = []
        var line = ""
        for word in text.split(separator: " ") {
            if !line.isEmpty && line.count + word.count + 1 > width {
                lines.append(line)
                line = ""
            }
            line += (line.isEmpty ? "" : " ") + word
        }
        if !line.isEmpty { lines.append(line) }
        return lines
    }

    private static func xml(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
#endif
