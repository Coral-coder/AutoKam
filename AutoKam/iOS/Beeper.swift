#if os(iOS)
import AVFoundation

/// Loud, clear beeps through the speaker (system sounds are muted on silent and quiet
/// during recording). The tones are generated, so there are no sound files.
final class Beeper {
    enum Sound {
        case tick, confirm
        /// The alert: the phone got hot during the take, or a take lost frames.
        case hot
    }

    private var players: [Sound: AVAudioPlayer] = [:]

    init() {
        players[.tick] = Self.player(tones: [(880, 0.09)])
        players[.confirm] = Self.player(tones: [(1320, 0.09), (0, 0.05), (1760, 0.12)])
        // Low and falling, three notes, so it can't be mistaken for a count-in or a sign.
        players[.hot] = Self.player(tones: [(660, 0.16), (0, 0.06), (550, 0.16), (0, 0.06), (440, 0.32)])
    }

    func play(_ sound: Sound, volume: Double = 1) {
        guard let player = players[sound] else { return }
        player.volume = Float(min(max(volume, 0), 1))
        player.currentTime = 0
        player.play()
    }

    private static func player(tones: [(frequency: Double, seconds: Double)]) -> AVAudioPlayer? {
        guard let player = try? AVAudioPlayer(data: wav(tones), fileTypeHint: AVFileType.wav.rawValue) else { return nil }
        player.volume = 1
        player.prepareToPlay()
        return player
    }

    /// 16-bit mono PCM WAV of the given tones (frequency 0 = silence), with short fades so
    /// they don't click.
    private static func wav(_ tones: [(frequency: Double, seconds: Double)]) -> Data {
        let rate = 44_100.0
        var samples: [Int16] = []
        for tone in tones {
            let count = Int(tone.seconds * rate)
            let fade = Int(0.005 * rate)
            for i in 0 ..< count {
                guard tone.frequency > 0 else { samples.append(0); continue }
                let envelope = min(1, Double(min(i, count - i)) / Double(max(fade, 1)))
                let value = sin(2 * .pi * tone.frequency * Double(i) / rate) * envelope * 0.9
                samples.append(Int16(value * Double(Int16.max)))
            }
        }
        var data = Data()
        func add<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); add(UInt32(36) + bytes)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); add(UInt32(16)); add(UInt16(1)); add(UInt16(1))
        add(UInt32(rate)); add(UInt32(rate) * 2); add(UInt16(2)); add(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); add(bytes)
        for s in samples { add(s) }
        return data
    }
}
#endif
