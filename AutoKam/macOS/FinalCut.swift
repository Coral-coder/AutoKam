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

    struct Clip {
        var url: URL
        var name: String
        var uid: String
        var segment: Int?
        var good: Bool
        /// Caption lines, timed from the start of this file.
        var captions: [Transcriber.Line] = []
        /// A text card (e.g. ingredients) shown over the clip.
        var overlay: Overlay? = nil
        /// A still (e.g. a product photo) shown over the clip.
        var photo: Photo? = nil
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

    private static func inspect(_ url: URL) async -> Media? {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration), duration.seconds.isFinite, duration.seconds > 0 else { return nil }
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
        let frames = max(1, Int((duration.seconds * Double(fps)).rounded(.down)))
        return Media(frames: frames, fps: fps, width: width, height: height,
                     audioChannels: max(channels, 1), audioRate: sampleRate, hasAudio: hasAudio, hdr: hdr)
    }

    /// Imports clips into `event` and, if given, a project made of `timeline` (in order).
    /// Returns false if Final Cut isn't installed or nothing could be read.
    @discardableResult
    /// `timeline.segments`: one entry per segment in order, each holding that segment's takes from
    /// oldest to latest. Each segment is one item: a single take, or an audition with the kept
    /// (otherwise latest) take active and the others inside it.
    /// `captionsFile`: where to write one .srt with every caption of the rough cut, timed to it.
    static func send(event: String, clips: [Clip], timeline: (name: String, segments: [[Clip]])?,
                     library: URL?, writeTo folder: URL, copyMedia: Bool = true, captionsFile: URL? = nil) async -> Bool {
        guard let app = appURL else { return false }
        var all: [Clip] = clips
        for clip in (timeline?.segments ?? []).flatMap({ $0 }) where !all.contains(where: { $0.url == clip.url }) { all.append(clip) }
        var media: [URL: Media] = [:]
        for clip in all { media[clip.url] = await inspect(clip.url) }
        let usable = all.filter { media[$0.url] != nil }
        guard !usable.isEmpty else { return false }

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
        var photoAssets: [URL: (id: String, width: Int, height: Int)] = [:]
        for clip in (timeline?.segments ?? []).flatMap({ $0 }) {
            guard let photo = clip.photo, photoAssets[photo.url] == nil,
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
            photoAssets[photo.url] = (id, w, h)
        }

        // Basic Title, for overlays.
        let needsTitle = (timeline?.segments ?? []).flatMap { $0 }.contains { $0.overlay != nil }
        let titleEffect = needsTitle ? newID() : nil
        if let titleEffect {
            resources.append("<effect id=\"\(titleEffect)\" name=\"Basic Title\" uid=\".../Titles.localized/Bumper:Opener.localized/Basic Title.localized/Basic Title.moti\"/>")
        }

        func assetClip(_ clip: Clip, offset: String? = nil, lane: Int? = nil, enabled: Bool = true, markers: Bool) -> String? {
            guard let m = media[clip.url], let id = assetIDs[clip.url], let format = assetFormat[clip.url] else { return nil }
            let duration = "\(m.frames)/\(m.fps)s"
            var inner = ""
            if markers {
                if let segment = clip.segment {
                    inner += "<keyword start=\"0s\" duration=\"\(duration)\" value=\"Seg \(String(format: "%02d", segment))\"/>"
                }
                if clip.good { inner += "<rating start=\"0s\" duration=\"\(duration)\" value=\"favorite\"/>" }
            }
            if !markers {
                // Captions ride along with the clip on the timeline (connected, lane 1).
                // Two-line captions, so there are about half as many to deal with.
                for line in Transcriber.captions(clip.captions) {
                    let s = Int((line.start * Double(m.fps)).rounded(.down))
                    guard s < m.frames else { continue }
                    let e = min(m.frames, max(s + 1, Int((line.end * Double(m.fps)).rounded())))
                    let style = "ts\(next)"
                    next += 1
                    let name = xml(line.text.replacingOccurrences(of: "\n", with: " "))
                    let text = xml(line.text).replacingOccurrences(of: "\n", with: "&#xA;")
                    inner += "<caption lane=\"1\" offset=\"\(s)/\(m.fps)s\" name=\"\(name)\" duration=\"\(e - s)/\(m.fps)s\" role=\"SRT?captionFormat=SRT.en\">"
                        + "<text placement=\"bottom\"><text-style ref=\"\(style)\">\(text)</text-style></text>"
                        + "<text-style-def id=\"\(style)\"><text-style font=\".AppleSystemUIFont\" fontSize=\"13\" fontFace=\"Regular\" fontColor=\"1 1 1 1\" backgroundColor=\"0 0 0 1\"/></text-style-def>"
                        + "</caption>"
                }
            }
            if !markers, let overlay = clip.overlay, let titleEffect {
                let s = Int((overlay.start * Double(m.fps)).rounded(.down))
                if s < m.frames {
                    let e = min(m.frames, s + max(1, Int((overlay.duration * Double(m.fps)).rounded())))
                    let style = "ts\(next)"
                    next += 1
                    // Position: FCP measures from the centre, in percent of the frame height, y up.
                    let aspect = Double(m.width) / Double(max(m.height, 1))
                    let x = (Double(overlay.box.midX) - 0.5) * aspect * 100
                    let y = (0.5 - Double(overlay.box.midY)) * 100
                    let fontSize = max(18, Int(Double(m.height) * 0.022))
                    let body = xml(overlay.title.uppercased() + "\n" + wrap(overlay.text, width: 34, maxLines: 14))
                        .replacingOccurrences(of: "\n", with: "&#xA;")
                    inner += "<title ref=\"\(titleEffect)\" lane=\"2\" offset=\"\(s)/\(m.fps)s\" name=\"\(xml(overlay.title))\" start=\"0s\" duration=\"\(e - s)/\(m.fps)s\">"
                        + "<text><text-style ref=\"\(style)\">\(body)</text-style></text>"
                        + "<text-style-def id=\"\(style)\"><text-style font=\"Helvetica Neue\" fontSize=\"\(fontSize)\" fontFace=\"Medium\" fontColor=\"1 1 1 1\" shadowColor=\"0 0 0 0.8\" shadowOffset=\"3 315\" alignment=\"left\"/></text-style-def>"
                        + "<adjust-transform position=\"\(String(format: "%.3f", x)) \(String(format: "%.3f", y))\"/>"
                        + "</title>"
                }
            }
            if !markers, let photo = clip.photo, let still = photoAssets[photo.url] {
                let s = Int((photo.start * Double(m.fps)).rounded(.down))
                if s < m.frames {
                    let e = min(m.frames, s + max(1, Int((photo.duration * Double(m.fps)).rounded())))
                    // Final Cut fits a still to the frame; scale that down to fit the box.
                    let frameW = Double(m.width), frameH = Double(m.height)
                    let aspect = Double(still.width) / Double(max(still.height, 1))
                    let fittedW = aspect > frameW / frameH ? frameW : frameH * aspect
                    let fittedH = aspect > frameW / frameH ? frameW / aspect : frameH
                    let scale = min(Double(photo.box.width) * frameW / fittedW, Double(photo.box.height) * frameH / fittedH)
                    let x = (Double(photo.box.midX) - 0.5) * (frameW / frameH) * 100
                    let y = (0.5 - Double(photo.box.midY)) * 100
                    let name = xml(photo.url.deletingPathExtension().lastPathComponent)
                    inner += "<video ref=\"\(still.id)\" lane=\"3\" offset=\"\(s)/\(m.fps)s\" name=\"\(name)\" start=\"0s\" duration=\"\(e - s)/\(m.fps)s\">"
                        + "<adjust-transform position=\"\(String(format: "%.3f", x)) \(String(format: "%.3f", y))\" scale=\"\(String(format: "%.4f", scale)) \(String(format: "%.4f", scale))\"/>"
                        + "</video>"
                }
            }
            let offsetAttr = offset.map { " offset=\"\($0)\"" } ?? ""
            let laneAttr = lane.map { " lane=\"\($0)\"" } ?? ""
            let enabledAttr = enabled ? "" : " enabled=\"0\""
            return "<asset-clip ref=\"\(id)\"\(laneAttr) name=\"\(xml(clip.name))\"\(offsetAttr) start=\"0s\" duration=\"\(duration)\" format=\"\(format)\" tcFormat=\"NDF\" audioRole=\"dialogue\"\(enabledAttr)>\(inner)</asset-clip>"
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
            var position = 0 // in sequence frames
            var spine: [String] = []
            var allCaptions: [Transcriber.Line] = [] // the whole rough cut's captions, in its time
            for segment in timeline.segments {
                let takes = segment.filter { media[$0.url] != nil }
                guard !takes.isEmpty else { continue }
                let pickIndex = takes.lastIndex(where: { $0.good }) ?? takes.count - 1
                let ordered = [takes[pickIndex]] + takes.enumerated().filter { $0.offset != pickIndex }.map(\.element).reversed()
                let pick = media[ordered[0].url]!
                let length = max(1, Int((Double(pick.frames) / Double(pick.fps) * Double(fps)).rounded(.down)))
                let offset = "\(position)/\(fps)s"
                let items = ordered.compactMap { assetClip($0, offset: offset, markers: false) }
                guard !items.isEmpty else { continue }
                if items.count == 1 {
                    spine.append(items[0])
                } else {
                    spine.append("<audition offset=\"\(offset)\">\(items.joined())</audition>")
                }
                let at = Double(position) / Double(fps), long = Double(length) / Double(fps)
                for line in Transcriber.captions(ordered[0].captions) where line.start < long {
                    allCaptions.append(Transcriber.Line(start: at + line.start, end: at + min(line.end, long), text: line.text))
                }
                position += length
            }
            if let captionsFile, !allCaptions.isEmpty {
                try? Transcriber.srt(allCaptions).write(to: captionsFile, atomically: true, encoding: .utf8)
            }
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
        let eventXML = "<event name=\"\(xml(event))\">\n\(eventBody)\n</event>"
        // Final Cut matches the library by its exact URL, as a folder (ending in "/").
        let body = library.map { lib -> String in
            var location = URL(fileURLWithPath: lib.path, isDirectory: true).absoluteString
            if !location.hasSuffix("/") { location += "/" }
            return "<library location=\"\(xml(location))\">\n\(eventXML)\n</library>"
        } ?? eventXML
        let document = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE fcpxml>
        <fcpxml version="1.10">
            \(copyMedia ? "<import-options><option key=\"copy assets\" value=\"1\"/></import-options>" : "")
            <resources>
            \(resources.joined(separator: "\n"))
            </resources>
            \(body)
        </fcpxml>
        """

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

    /// Wraps text to lines of about `width` characters, at most `maxLines` (ending with …).
    private static func wrap(_ text: String, width: Int, maxLines: Int) -> String {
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
        if lines.count > maxLines {
            lines = Array(lines.prefix(maxLines))
            lines[maxLines - 1] += " …"
        }
        return lines.joined(separator: "\n")
    }

    private static func xml(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
#endif
