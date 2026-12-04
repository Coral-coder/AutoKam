#if os(macOS)
import Foundation
import Speech
import AVFoundation
#if canImport(WhisperKit)
import WhisperKit
#endif

/// Turns a take's speech into caption lines, on the Mac (no upload).
/// Whisper large-v3 turbo (WhisperKit, Neural Engine + GPU) by default; Apple's built-in
/// recognizer as the alternative and the fallback.
enum Transcriber {
    struct Line: Codable, Hashable {
        var start: Double // seconds into the take
        var end: Double
        var text: String
    }

    enum Engine: String, CaseIterable, Identifiable {
        case whisper, apple
        var id: String { rawValue }
        var label: String {
            switch self {
            case .whisper: return "Whisper large-v3 turbo (best)"
            case .apple: return "Apple built-in (fastest start)"
            }
        }
    }

    /// A word (or short token) and its timing.
    struct Word {
        var text: String
        var start: Double
        var end: Double
    }

    /// Caption lines for a movie, or nil if no engine could run.
    static func transcribe(_ movie: URL, engine: Engine, status: (@Sendable (String) -> Void)? = nil) async -> [Line]? {
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        guard await extractAudio(from: movie, to: audio) else { return nil }
        defer { try? FileManager.default.removeItem(at: audio) }
        if engine == .whisper, let words = await WhisperEngine.shared.words(in: audio, status: status) {
            return lines(from: words)
        }
        return await appleWords(in: audio).map(lines(from:))
    }

    // MARK: Apple's recognizer

    static func authorize() async -> Bool {
        if SFSpeechRecognizer.authorizationStatus() == .authorized { return true }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    private static func appleWords(in audio: URL) async -> [Word]? {
        guard await authorize(),
              let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")) ?? SFSpeechRecognizer(),
              recognizer.isAvailable else { return nil }
        let request = SFSpeechURLRecognitionRequest(url: audio)
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        return await withCheckedContinuation { continuation in
            let lock = NSLock()
            var finished = false
            var task: SFSpeechRecognitionTask?
            task = recognizer.recognitionTask(with: request) { result, error in
                lock.lock()
                defer { lock.unlock() }
                guard !finished else { return }
                if let result, result.isFinal {
                    finished = true
                    let words = result.bestTranscription.segments.map {
                        Word(text: $0.substring, start: $0.timestamp, end: $0.timestamp + $0.duration)
                    }
                    continuation.resume(returning: words)
                    _ = task
                } else if error != nil {
                    finished = true
                    continuation.resume(returning: [])
                }
            }
        }
    }

    // MARK: Lines

    /// Groups words into readable caption lines: a sentence end, a pause, ~42 characters or
    /// ~3.5 s starts a new line.
    static func lines(from words: [Word]) -> [Line] {
        var result: [Line] = []
        var current: [String] = []
        var start = 0.0, end = 0.0
        func flush() {
            guard !current.isEmpty else { return }
            result.append(Line(start: start, end: max(end, start + 0.5), text: current.joined(separator: " ")))
            current = []
        }
        for word in words {
            let text = word.text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            if !current.isEmpty {
                let length = current.joined(separator: " ").count + text.count + 1
                if word.start - end > 0.8 || length > 42 || word.end - start > 3.5 { flush() }
            }
            if current.isEmpty { start = word.start }
            current.append(text)
            end = word.end
            if let last = text.last, ".?!".contains(last) { flush() }
        }
        flush()
        return result
    }

    /// Two-line captions for Final Cut and the captions file: joins each caption line with the
    /// next when they follow closely and fit two lines, so there are about half as many.
    static func captions(_ lines: [Line]) -> [Line] {
        var result: [Line] = []
        var i = 0
        while i < lines.count {
            let first = lines[i]
            if i + 1 < lines.count {
                let second = lines[i + 1]
                if second.start - first.end < 0.6, second.end - first.start <= 6.5,
                   !first.text.contains("\n"), !second.text.contains("\n") {
                    result.append(Line(start: first.start, end: second.end, text: first.text + "\n" + second.text))
                    i += 2
                    continue
                }
            }
            result.append(first)
            i += 1
        }
        return result
    }

    private static func extractAudio(from movie: URL, to output: URL) async -> Bool {
        let asset = AVURLAsset(url: movie)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty,
              let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { return false }
        session.outputURL = output
        session.outputFileType = .m4a
        return await withCheckedContinuation { continuation in
            session.exportAsynchronously { continuation.resume(returning: session.status == .completed) }
        }
    }

    /// SubRip (.srt) text for the lines.
    static func srt(_ lines: [Line]) -> String {
        func stamp(_ t: Double) -> String {
            let ms = Int((t * 1000).rounded())
            return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, (ms / 60_000) % 60, (ms / 1000) % 60, ms % 1000)
        }
        return lines.enumerated().map { i, line in
            "\(i + 1)\n\(stamp(line.start)) --> \(stamp(line.end))\n\(line.text)\n"
        }.joined(separator: "\n")
    }
}

/// Whisper large-v3 turbo through WhisperKit: loaded once (downloaded the first time, ~1.6 GB,
/// into the app's container) and kept in memory.
actor WhisperEngine {
    static let shared = WhisperEngine()
    static let model = "large-v3-v20240930_turbo"

    #if canImport(WhisperKit)
    private var pipe: WhisperKit?
    private var loadFailed = false

    private func pipeline(status: (@Sendable (String) -> Void)?) async -> WhisperKit? {
        if let pipe { return pipe }
        if loadFailed { return nil }
        status?("Getting the Whisper speech model ready (first time downloads ~1.6 GB)…")
        do {
            let loaded = try await WhisperKit(WhisperKitConfig(model: Self.model, verbose: false, logLevel: .none))
            pipe = loaded
            status?("Whisper is ready")
            return loaded
        } catch {
            loadFailed = true
            status?("Whisper couldn't load (\(error.localizedDescription)); using Apple's recognizer")
            return nil
        }
    }

    /// Words with timings, or nil if Whisper isn't available.
    func words(in audio: URL, status: (@Sendable (String) -> Void)?) async -> [Transcriber.Word]? {
        guard let pipe = await pipeline(status: status) else { return nil }
        let options = DecodingOptions(task: .transcribe, language: "en", skipSpecialTokens: true, wordTimestamps: true)
        guard let results = try? await pipe.transcribe(audioPath: audio.path, decodeOptions: options) else { return nil }
        var words: [Transcriber.Word] = []
        for result in results {
            for segment in result.segments {
                if let timed = segment.words, !timed.isEmpty {
                    words += timed.map { Transcriber.Word(text: $0.word, start: Double($0.start), end: Double($0.end)) }
                } else {
                    // No word timings: spread the segment's words over its time.
                    let text = segment.text.replacingOccurrences(of: "<\\|[^|]*\\|>", with: "", options: .regularExpression)
                    let parts = text.split(separator: " ").map(String.init)
                    guard !parts.isEmpty else { continue }
                    let step = Double(segment.end - segment.start) / Double(parts.count)
                    for (i, part) in parts.enumerated() {
                        let s = Double(segment.start) + step * Double(i)
                        words.append(Transcriber.Word(text: part, start: s, end: s + step))
                    }
                }
            }
        }
        return words
    }
    #else
    func words(in audio: URL, status: (@Sendable (String) -> Void)?) async -> [Transcriber.Word]? { nil }
    #endif
}
#endif
