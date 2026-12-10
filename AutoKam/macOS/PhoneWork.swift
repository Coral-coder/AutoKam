#if os(macOS)
import Foundation
import Vision
import ImageIO
import QuartzCore

/// Work the iPhone used to do on every frame and now hands to the Mac, so the phone only has
/// to film, focus and read her hand signs:
///  - reading a small copy of the picture every 2 seconds for exposure and white balance
///    (PictureCheck: blown-out highlights, the whitest thing, her white spot, the two flags);
///  - looking at the live view about once a second to see if her face is on its side. The
///    phone counts a few answers in a row before it warns her or clears the warning, so each
///    answer goes out for the first 6 looks after it changes; after that only every 10
///    seconds, so the phone (which gives up on the Mac after 15) keeps relying on it.
/// The answers go straight back to the phone, which acts on them as it did before.
final class PhoneWork {
    private let pictureQueue = DispatchQueue(label: "autokam.phonework.picture", qos: .userInitiated)
    private let faceQueue = DispatchQueue(label: "autokam.phonework.face", qos: .utility)
    private let lock = NSLock()
    private var pictureBusy = false
    private var faceBusy = false
    private var lastFace = 0.0
    /// The last face answer sent, and when (nil: none sent yet).
    private var sentFace: (sideways: Bool?, at: Double)?
    /// How many looks in a row gave the same answer.
    private var sameFace = 0
    /// Who it went to: a new connection gets the answer straight away.
    private weak var sentFacePeer: PeerConnection?

    private let faceRequest = VNDetectFaceRectanglesRequest()

    func picture(_ bgra: Data, width: Int, height: Int, marked: [Double]?, flags: Bool, for peer: PeerConnection) {
        lock.lock()
        if pictureBusy { lock.unlock(); return }
        pictureBusy = true
        lock.unlock()
        pictureQueue.async { [weak self, weak peer] in
            let spot = marked.flatMap { $0.count == 2 ? (x: $0[0], y: $0[1]) : nil }
            let reading = PictureCheck.read(bgra: bgra, width: width, height: height, marked: spot, lookForFlags: flags)
            if let reading { peer?.send(.pictureReading(reading)) }
            guard let self else { return }
            self.lock.lock(); self.pictureBusy = false; self.lock.unlock()
        }
    }

    /// `jpeg`: a live-view frame, upright as it's recorded (never mirrored).
    func face(in jpeg: Data, for peer: PeerConnection) {
        let now = CACurrentMediaTime()
        lock.lock()
        if faceBusy || now - lastFace < 1 { lock.unlock(); return }
        faceBusy = true
        lastFace = now
        lock.unlock()
        let request = faceRequest
        faceQueue.async { [weak self, weak peer] in
            var sideways: Bool?
            if let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
               let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
                // The biggest face is hers.
                let face = (request.results ?? []).max { $0.boundingBox.width < $1.boundingBox.width }
                if let face, face.confidence > 0.5, let roll = face.roll?.doubleValue {
                    let degrees = abs(roll * 180 / .pi)
                    sideways = degrees > 55 && degrees < 125
                }
            }
            guard let self else { return }
            let now = CACurrentMediaTime()
            self.lock.lock()
            let samePeer = peer != nil && self.sentFacePeer === peer
            let changed = self.sentFace.map { $0.sideways != sideways } ?? true
            self.sameFace = changed ? 1 : self.sameFace + 1
            let send = !samePeer || changed || self.sameFace <= 6
                || now - (self.sentFace?.at ?? 0) >= 10
            if send {
                self.sentFace = (sideways, now)
                self.sentFacePeer = peer
            }
            self.faceBusy = false
            self.lock.unlock()
            if send { peer?.send(.face(sideways: sideways)) }
        }
    }
}
#endif
