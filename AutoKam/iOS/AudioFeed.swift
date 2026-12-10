#if os(iOS)
import AVFoundation

/// Her voice while filming, made small (16 kHz, mono, 16-bit: about 32 KB a second) and sent
/// to the Mac in quarter-second pieces, so the Mac can listen for a line said twice. The
/// recording itself keeps its full sound; this is only a copy for listening.
final class AudioFeed {
    static let rate = 16_000.0
    private let lock = NSLock()
    private var take: UUID?        // lock
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?
    private let outputFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: AudioFeed.rate,
                                             channels: 1, interleaved: true)
    private var pending = Data()
    /// Sends a piece: take, PCM bytes. Called on the capture queue.
    var send: ((UUID, Data) -> Void)?
    /// Whether a Mac is connected and ready (checked on the capture queue). With none, the
    /// sound isn't converted at all.
    var ready: (() -> Bool)?

    func start(_ id: UUID) {
        lock.lock(); take = id; lock.unlock()
    }

    func stop() {
        lock.lock(); take = nil; lock.unlock()
    }

    /// One buffer from the microphone (capture queue).
    func append(_ sampleBuffer: CMSampleBuffer) {
        lock.lock(); let id = take; lock.unlock()
        guard let id, ready?() ?? true else {
            if !pending.isEmpty { pending.removeAll() }
            return
        }
        guard let outputFormat, let description = CMSampleBufferGetFormatDescription(sampleBuffer) else { return }
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frames > 0 else { return }
        if inputFormat.map({ !CMFormatDescriptionEqual($0.formatDescription, otherFormatDescription: description) }) ?? true {
            let format = AVAudioFormat(cmAudioFormatDescription: description)
            inputFormat = format
            converter = AVAudioConverter(from: format, to: outputFormat)
        }
        guard let inputFormat, let converter,
              let input = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: frames) else { return }
        input.frameLength = frames
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sampleBuffer, at: 0, frameCount: Int32(frames),
                                                           into: input.mutableAudioBufferList) == noErr else { return }
        let capacity = AVAudioFrameCount(Double(frames) * Self.rate / inputFormat.sampleRate) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return }
        var given = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if given {
                status.pointee = .noDataNow
                return nil
            }
            given = true
            status.pointee = .haveData
            return input
        }
        guard error == nil, output.frameLength > 0, let samples = output.int16ChannelData else { return }
        pending.append(Data(bytes: samples[0], count: Int(output.frameLength) * 2))
        // A quarter of a second at a time.
        if pending.count >= Int(Self.rate / 4) * 2 {
            send?(id, pending)
            pending.removeAll(keepingCapacity: true)
        }
    }
}
#endif
