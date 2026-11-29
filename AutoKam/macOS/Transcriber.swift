#if os(macOS)
import Foundation
import Speech
import AVFoundation

/// Turns a take's speech into caption lines, on the Mac (no upload).
enum Transcriber {
    struct Line: Codable, Hashable {
        var start: Double // seconds into the take
        var end: Double
        var text: String
    }

    static func authorize() async -> Bool {
        if SFSpeechRecognizer.authorizationStatus() == .authorized { return true }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    /// Caption lines for a movie, or nil if speech recognition isn't available.
    static func transcribe(_ movie: URL, locale: Locale = Locale(identifier: "en-US")) async -> [Line]? {
        guard await authorize(),
              let recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(),
              recognizer.isAvailable else { return nil }
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        guard await extractAudio(from: movie, to: audio) else { return nil }
        defer { try? FileManager.default.removeItem(at: audio) }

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
                    continuation.resume(returning: lines(from: result.bestTranscription))
                    _ = task
                } else if error != nil {
                    finished = true
                    continuation.resume(returning: [])
                }
            }
        }
    }

    /// Groups words into readable caption lines: a sentence end, a pause, ~42 characters or
    /// ~3.5 s starts a new line.
    private static func lines(from transcription: SFTranscription) -> [Line] {
        var result: [Line] = []
        var words: [String] = []
        var start = 0.0, end = 0.0
        func flush() {
            guard !words.isEmpty else { return }
            result.append(Line(start: start, end: max(end, start + 0.5), text: words.joined(separator: " ")))
            words = []
        }
        for segment in transcription.segments {
            let s = segment.timestamp, e = segment.timestamp + segment.duration
            if !words.isEmpty {
                let length = words.joined(separator: " ").count + segment.substring.count + 1
                if s - end > 0.8 || length > 42 || e - start > 3.5 { flush() }
            }
            if words.isEmpty { start = s }
            words.append(segment.substring)
            end = e
            if let last = segment.substring.last, ".?!".contains(last) { flush() }
        }
        flush()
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
#endif
