#if os(macOS)
import Foundation
import Vision
import ImageIO
import QuartzCore
import Speech
import AVFoundation

/// Finds the product she's showing in the iPhone's live view, on the Mac (so the phone only
/// has to film, focus and read her hand signs). It reads barcodes, places the product box and
/// asks the phone for sharp close-ups of it when they're needed.
///
/// All coordinates: the upright picture, 0–1, origin top-left (the same as the phone's).
/// Main queue only.
final class LiveProductWatcher {
    struct Look {
        /// A barcode number read straight from the live view.
        var code: String?
        /// Where a barcode is (read or not).
        var codeRect: CGRect?
        /// The thing in her hand, when she's holding something up.
        var object: CGRect?
    }

    /// Where her hand is holding something up (from the phone), or nil.
    var showing: CGPoint? {
        didSet { if showing != nil && oldValue == nil { fresh() } }
    }
    /// The product box (where products are shown), or nil when the box is off.
    var zone: CGRect?
    /// Stop asking for close-ups: the product is known.
    var identified = false

    /// The box to draw on the phone (nil: nothing there any more).
    var onRect: ((CGRect?) -> Void)?
    /// Ask the phone for a sharp close-up of this part of the picture.
    var onCloseUp: ((CGRect) -> Void)?
    /// Ask the phone for a close-up only to look for a barcode (kept only if it has one).
    var onScan: ((CGRect) -> Void)?
    /// A barcode number read from the live view.
    var onCode: ((String) -> Void)?

    private let queue = DispatchQueue(label: "autokam.watch", qos: .userInitiated)
    private var busy = false
    private var lastLook = 0.0
    private var present = false
    private var sentRect: CGRect?
    private var sentAt = 0.0
    private var lastCloseUp = 0.0
    private var closeUps = 0
    private var missing = 0
    private var lastScan = 0.0
    private var lastCode: (code: String, at: Double)?

    /// A new thing is being shown: start over.
    private func fresh() {
        identified = false
        closeUps = 0
        lastCloseUp = 0
    }

    /// One frame of the live view (JPEG). Looked at about four times a second.
    func feed(_ jpeg: Data) {
        let now = CACurrentMediaTime()
        guard !busy, now - lastLook >= 0.25 else { return }
        busy = true
        lastLook = now
        let showing = self.showing, zone = self.zone
        queue.async {
            let look = Self.look(at: jpeg, showing: showing, zone: zone)
            DispatchQueue.main.async {
                self.busy = false
                self.handle(look)
            }
        }
    }

    private func handle(_ look: Look?) {
        let now = CACurrentMediaTime()
        guard let look else { return }
        if let code = look.code, lastCode?.code != code || now - (lastCode?.at ?? 0) > 20 {
            lastCode = (code, now)
            onCode?(code)
        }
        // Around a barcode alone, a box about the size of a small pack.
        let rect = look.object ?? look.codeRect.map { Self.around($0) }
        if let rect {
            missing = 0
            if !present { present = true; fresh() }
            let moved = sentRect.map { abs($0.midX - rect.midX) + abs($0.midY - rect.midY) + abs($0.width - rect.width) > 0.03 } ?? true
            if moved || now - sentAt > 1 {
                sentRect = rect
                sentAt = now
                onRect?(rect)
            }
            if !identified, closeUps < 8, now - lastCloseUp >= 1.5 {
                closeUps += 1
                lastCloseUp = now
                onCloseUp?(rect)
            }
        } else {
            missing += 1
            if present, missing >= 6 {
                present = false
                sentRect = nil
                onRect?(nil)
            }
            // Nothing in hand: every few seconds, a sharp look at the product box in case a
            // barcode is there that the small live view can't read.
            if !present, showing == nil, let zone, now - lastScan >= 3 {
                lastScan = now
                onScan?(zone)
            }
        }
    }

    /// A box around a barcode, big enough for the pack it's on, kept in the picture.
    static func around(_ code: CGRect) -> CGRect {
        let side = max(code.width, code.height) * 2.2
        let box = CGRect(x: code.midX - side / 2, y: code.midY - side / 2, width: side, height: side)
        return box.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    static func look(at jpeg: Data, showing: CGPoint?, zone: CGRect?) -> Look? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        var look = Look()
        let found = ProductFinder.barcodes(in: image)
        if let best = found.first(where: { $0.code != nil }) ?? found.first {
            look.code = best.code
            look.codeRect = best.rect
        }
        if let near = showing {
            look.object = object(in: image, near: near, zone: zone)
        }
        return look
    }

    /// The most object-like thing near `near`, inside the product box if there is one.
    static func object(in image: CGImage, near: CGPoint, zone: CGRect?) -> CGRect? {
        let around = CGRect(x: near.x - 0.3, y: near.y - 0.3, width: 0.6, height: 0.6)
        let area = (zone ?? around).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !area.isNull, area.width > 0.02, area.height > 0.02 else { return nil }
        let w = Double(image.width), h = Double(image.height)
        let crop = CGRect(x: area.minX * w, y: area.minY * h, width: area.width * w, height: area.height * h).integral
        guard let part = image.cropping(to: crop) else { return nil }
        let request = VNGenerateObjectnessBasedSaliencyImageRequest()
        try? VNImageRequestHandler(cgImage: part, options: [:]).perform([request])
        let objects = request.results?.first?.salientObjects ?? []
        // Vision's boxes are 0–1 within the crop, y up.
        let boxes: [CGRect] = objects.map { o in
            let b = o.boundingBox
            return CGRect(x: area.minX + b.minX * area.width, y: area.minY + (1 - b.maxY) * area.height,
                          width: b.width * area.width, height: b.height * area.height)
        }.filter { $0.width > 0.03 && $0.height > 0.03 }
        func distance(_ r: CGRect) -> CGFloat { hypot(r.midX - near.x, r.midY - near.y) }
        let holding = boxes.filter { $0.insetBy(dx: -0.03, dy: -0.03).contains(near) }
        return (holding.isEmpty ? boxes : holding).min { distance($0) < distance($1) }
    }
}

/// Listens to her voice while she films (a small copy the phone sends) and notices when she
/// stops and then says a line she's just said again: a sign the take went wrong and a new
/// try would be cleaner. Uses Apple's speech recognizer on this Mac.
/// Main queue only.
final class RepeatListener {
    /// The line she seems to have said again.
    var onRepeat: ((UUID, String) -> Void)?

    private var take: UUID?
    private var recognizer: SFSpeechRecognizerBox?
    private var lastAudio = Date.distantPast

    // Pauses, from how loud each bit of sound is.
    private var floor = 0.0
    private var speaking = false
    private var quietFor = 0.0
    private var heardSpeech = false
    /// Word counts where she started again after a pause, waiting to be checked.
    private var marks: [Int] = []
    private var lastNotice = Date.distantPast

    /// A quarter second of her voice (16-bit mono PCM) during take `id`.
    func audio(_ id: UUID, rate: Int, pcm: Data) {
        if take != id {
            take = id
            recognizer?.stop()
            recognizer = SFSpeechRecognizerBox(rate: Double(rate)) { [weak self] in self?.wordsChanged() }
            floor = 0; speaking = false; quietFor = 0; heardSpeech = false; marks = []
        }
        lastAudio = Date()
        let samples: [Float] = pcm.withUnsafeBytes { raw in
            raw.bindMemory(to: Int16.self).map { Float($0) / 32768 }
        }
        recognizer?.append(samples)
        // 20 ms at a time: speech or not, against the quietest level heard lately.
        let step = max(1, rate / 50)
        var i = 0
        while i + step <= samples.count {
            var sum: Float = 0
            for s in samples[i ..< i + step] { sum += s * s }
            let level = Double(sqrt(sum / Float(step)))
            // The background level: drops at once to anything quieter, creeps up otherwise.
            floor = floor == 0 || level < floor ? max(level, 0.0003) : floor * 0.999 + level * 0.001
            let loud = level > max(floor * 4, 0.008)
            if loud {
                if !speaking, heardSpeech, quietFor >= 0.7 {
                    // She's started again after a pause: check what she says next.
                    marks.append(recognizer?.words.count ?? 0)
                }
                speaking = true
                heardSpeech = true
                quietFor = 0
            } else {
                quietFor += 0.02
                if quietFor >= 0.3 { speaking = false }
            }
            i += step
        }
    }

    /// Take `id` ended.
    func end(_ id: UUID) {
        if take == id { stop() }
    }

    /// Stop listening.
    func stop() {
        recognizer?.stop()
        recognizer = nil
        take = nil
        marks = []
    }

    private func wordsChanged() {
        guard let take, let words = recognizer?.words else { return }
        var still: [Int] = []
        for mark in marks {
            guard words.count >= mark + 4 else { still.append(mark); continue }
            if let line = Self.repeated(words, from: mark), Date().timeIntervalSince(lastNotice) > 8 {
                lastNotice = Date()
                onRepeat?(take, line)
            }
        }
        marks = still
    }

    /// Words that carry meaning (not "the", "and"...), so a match isn't just filler.
    private static let filler: Set<String> = [
        "a", "an", "the", "and", "or", "but", "so", "i", "i'm", "im", "it", "it's", "its", "is", "to", "of", "in",
        "on", "this", "that", "you", "my", "me", "we", "is", "was", "um", "uh", "like", "just", "okay", "ok",
        "for", "with", "be", "are", "do", "if", "at", "your", "yeah", "really", "very",
    ]

    static func normalize(_ word: String) -> String {
        word.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "'" }
    }

    /// If what she said from `mark` on (4–5 words) repeats something from the half minute
    /// before, the earlier words; nil otherwise.
    static func repeated(_ words: [String], from mark: Int) -> String? {
        let all = words.map(normalize)
        let new = Array(all[mark ..< min(all.count, mark + 5)]).filter { !$0.isEmpty }
        guard new.count >= 4, new.filter({ !filler.contains($0) }).count >= 2 else { return nil }
        let earlierStart = max(0, mark - 80)
        guard mark - earlierStart >= 4 else { return nil }
        let earlier = Array(all[earlierStart ..< mark])
        let needed = new.count >= 5 ? 4 : 3
        for start in 0 ..< earlier.count {
            let window = Array(earlier[start ..< min(earlier.count, start + new.count + 1)])
            guard window.first == new[0] || window.first == new[1] || new[0] == window.dropFirst().first else { continue }
            let common = lcs(new, window)
            if common.count >= needed, common.filter({ !filler.contains($0) }).count >= 2 {
                return words[(earlierStart + start) ..< min(words.count, earlierStart + start + window.count)].joined(separator: " ")
            }
        }
        return nil
    }

    /// The longest run of words both have, in order.
    static func lcs(_ a: [String], _ b: [String]) -> [String] {
        guard !a.isEmpty, !b.isEmpty else { return [] }
        var table = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 1 ... a.count {
            for j in 1 ... b.count {
                table[i][j] = a[i - 1] == b[j - 1] ? table[i - 1][j - 1] + 1 : max(table[i - 1][j], table[i][j - 1])
            }
        }
        var result: [String] = []
        var i = a.count, j = b.count
        while i > 0, j > 0 {
            if a[i - 1] == b[j - 1] { result.append(a[i - 1]); i -= 1; j -= 1 }
            else if table[i - 1][j] >= table[i][j - 1] { i -= 1 } else { j -= 1 }
        }
        return result.reversed()
    }
}

/// Apple's speech recognizer fed with live sound, restarted before its one-minute limit
/// (Apple: "the framework stops speech recognition tasks that last longer than one minute"),
/// keeping the words heard so far.
final class SFSpeechRecognizerBox {
    /// Every word heard in this take so far.
    private(set) var words: [String] = []
    private var done: [String] = []        // words from tasks already finished
    private let recognizer: SFSpeechRecognizer?
    private let format: AVAudioFormat?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var startedAt = Date()
    private var allowed = SFSpeechRecognizer.authorizationStatus() == .authorized
    private let changed: () -> Void

    init(rate: Double, changed: @escaping () -> Void) {
        self.changed = changed
        recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")) ?? SFSpeechRecognizer()
        format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)
        if !allowed {
            Task { [weak self] in
                let ok = await Transcriber.authorize()
                await MainActor.run { self?.allowed = ok }
            }
        }
    }

    private func begin() {
        guard allowed, let recognizer, recognizer.isAvailable else { return }
        generation += 1
        let mine = generation
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request
        startedAt = Date()
        task = recognizer.recognitionTask(with: request) { [weak self] result, _ in
            guard let result else { return }
            let heard = result.bestTranscription.segments.map(\.substring)
            DispatchQueue.main.async {
                guard let self, self.generation == mine else { return }
                self.words = self.done + heard
                self.changed()
            }
        }
    }

    /// Mono samples, -1…1.
    func append(_ samples: [Float]) {
        guard let format, !samples.isEmpty else { return }
        if request == nil || Date().timeIntervalSince(startedAt) > 50 {
            // Keep what's been heard and start a fresh task before the one-minute limit.
            if request != nil { finishTask() }
            begin()
        }
        guard let request, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { channel[0].update(from: $0.baseAddress!, count: samples.count) }
        request.append(buffer)
    }

    private func finishTask() {
        done = words
        generation += 1 // later answers from the old task are ignored
        request?.endAudio()
        task?.finish()
        request = nil
        task = nil
    }

    func stop() {
        finishTask()
    }
}
#endif
