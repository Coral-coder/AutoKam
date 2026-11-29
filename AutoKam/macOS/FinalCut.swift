#if os(macOS)
import AppKit
import AVFoundation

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
    }

    private static func inspect(_ url: URL) async -> Media? {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration), duration.seconds.isFinite, duration.seconds > 0 else { return nil }
        var fps = 30, width = 1920, height = 1080
        if let video = try? await asset.loadTracks(withMediaType: .video).first {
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
                     audioChannels: max(channels, 1), audioRate: sampleRate, hasAudio: hasAudio)
    }

    /// Imports clips into `event` and, if given, a project made of `timeline` (in order).
    /// Returns false if Final Cut isn't installed or nothing could be read.
    @discardableResult
    static func send(event: String, clips: [Clip], timeline: (name: String, clips: [Clip])?,
                     library: URL?, writeTo folder: URL) async -> Bool {
        guard let app = appURL else { return false }
        var all: [Clip] = clips
        for clip in timeline?.clips ?? [] where !all.contains(where: { $0.url == clip.url }) { all.append(clip) }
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
            let key = "\(m.width)x\(m.height)p\(m.fps)"
            let formatID: String
            if let existing = formats[key] {
                formatID = existing
            } else {
                formatID = newID()
                formats[key] = formatID
                resources.append("<format id=\"\(formatID)\" frameDuration=\"1/\(m.fps)s\" width=\"\(m.width)\" height=\"\(m.height)\" colorSpace=\"1-1-1 (Rec. 709)\"/>")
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

        func assetClip(_ clip: Clip, offset: String? = nil, markers: Bool) -> String? {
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
                for line in clip.captions {
                    let s = Int((line.start * Double(m.fps)).rounded(.down))
                    guard s < m.frames else { continue }
                    let e = min(m.frames, max(s + 1, Int((line.end * Double(m.fps)).rounded())))
                    let style = "ts\(next)"
                    next += 1
                    let text = xml(line.text)
                    inner += "<caption lane=\"1\" offset=\"\(s)/\(m.fps)s\" name=\"\(text)\" duration=\"\(e - s)/\(m.fps)s\" role=\"SRT?captionFormat=SRT.en\">"
                        + "<text placement=\"bottom\"><text-style ref=\"\(style)\">\(text)</text-style></text>"
                        + "<text-style-def id=\"\(style)\"><text-style font=\".AppleSystemUIFont\" fontSize=\"13\" fontFace=\"Regular\" fontColor=\"1 1 1 1\" backgroundColor=\"0 0 0 1\"/></text-style-def>"
                        + "</caption>"
                }
            }
            let offsetAttr = offset.map { " offset=\"\($0)\"" } ?? ""
            return "<asset-clip ref=\"\(id)\" name=\"\(xml(clip.name))\"\(offsetAttr) start=\"0s\" duration=\"\(duration)\" format=\"\(format)\" tcFormat=\"NDF\" audioRole=\"dialogue\">\(inner)</asset-clip>"
        }

        var eventBody = clips.compactMap { assetClip($0, markers: true) }.joined(separator: "\n")
        if let timeline, let first = timeline.clips.first(where: { media[$0.url] != nil }),
           let format = assetFormat[first.url], let fps = media[first.url]?.fps {
            // Lay the clips end to end on the primary storyline, in the sequence's timebase.
            var position = 0 // in 1/(fps*1000)-ish units: use the sequence frame rate
            var spine: [String] = []
            for clip in timeline.clips {
                guard let m = media[clip.url] else { continue }
                let seqFrames = Int((Double(m.frames) / Double(m.fps) * Double(fps)).rounded(.down))
                if let item = assetClip(clip, offset: "\(position)/\(fps)s", markers: false) { spine.append(item) }
                position += seqFrames
            }
            eventBody += """

            <project name="\(xml(timeline.name))">
                <sequence format="\(format)" tcStart="0s" tcFormat="NDF" audioLayout="stereo" audioRate="48k">
                    <spine>
                    \(spine.joined(separator: "\n"))
                    </spine>
                </sequence>
            </project>
            """
        }
        let eventXML = "<event name=\"\(xml(event))\">\n\(eventBody)\n</event>"
        let body = library.map { "<library location=\"\(xml($0.absoluteString))\">\n\(eventXML)\n</library>" } ?? eventXML
        let document = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE fcpxml>
        <fcpxml version="1.10">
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

    private static func xml(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
#endif
