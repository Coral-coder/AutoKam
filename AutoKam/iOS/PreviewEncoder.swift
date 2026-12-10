#if os(iOS)
import CoreImage
import ImageIO
import QuartzCore

/// Turns camera frames into small JPEGs (about 15 a second) for the live view on the Mac.
final class PreviewEncoder {
    private let context = GPU.context
    private let queue = DispatchQueue(label: "autokam.preview", qos: .utility)
    private let lock = NSLock()
    /// Live view pictures made since the last `takeMade()` (guarded by `lock`).
    private var made = 0
    func takeMade() -> Int {
        lock.lock(); defer { lock.unlock() }
        let n = made
        made = 0
        return n
    }
    private var busy = false
    private var lastRun: CFTimeInterval = 0

    /// A sharp close-up for identifying a product (upright frame, 0–1, origin top-left): the
    /// product's own box when it was found, otherwise a square of 60% of the short side around
    /// `center`, kept inside `area` (the product box) when there is one. Up to 1600 px, good
    /// JPEG quality.
    func encodeCloseUp(_ pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation, center: CGPoint,
                       area: CGRect? = nil, product: CGRect? = nil, _ done: @escaping (Data) -> Void) {
        let context = self.context
        DispatchQueue.global(qos: .utility).async {
            var image = CIImage(cvPixelBuffer: pixelBuffer).oriented(orientation)
            let extent = image.extent
            // In Core Image's y-up pixels.
            func pixels(_ r: CGRect) -> CGRect {
                CGRect(x: extent.minX + r.minX * extent.width, y: extent.minY + (1 - r.maxY) * extent.height,
                       width: r.width * extent.width, height: r.height * extent.height)
            }
            var crop: CGRect
            if let product {
                crop = pixels(product.insetBy(dx: -product.width * 0.12, dy: -product.height * 0.12))
            } else {
                let side = min(extent.width, extent.height) * 0.6
                let cx = extent.minX + center.x * extent.width
                let cy = extent.minY + (1 - center.y) * extent.height
                crop = CGRect(x: cx - side / 2, y: cy - side / 2, width: side, height: side)
                crop.origin.x = min(max(crop.minX, extent.minX), extent.maxX - side)
                crop.origin.y = min(max(crop.minY, extent.minY), extent.maxY - side)
                if let area {
                    let limit = pixels(area)
                    let inside = crop.intersection(limit)
                    crop = inside.isNull || inside.width < 16 || inside.height < 16 ? limit : inside
                }
            }
            crop = crop.intersection(extent)
            guard !crop.isNull, crop.width >= 16, crop.height >= 16 else { return }
            image = image.cropped(to: crop)
            let scale = min(1, 1600 / max(crop.width, crop.height))
            image = image.transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            if let space = CGColorSpace(name: CGColorSpace.sRGB),
               let data = context.jpegRepresentation(of: image, colorSpace: space,
                                                     options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.85]) {
                done(data)
            }
        }
    }

    func encode(_ pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation, mirrored: Bool,
                fps: Double = 15, size: Double = 720, _ done: @escaping (Data) -> Void) {
        let now = CACurrentMediaTime()
        lock.lock()
        if busy || now - lastRun < 1 / max(fps, 1) {
            lock.unlock()
            return
        }
        busy = true
        lastRun = now
        made += 1
        lock.unlock()

        queue.async { [self] in
            var image = CIImage(cvPixelBuffer: pixelBuffer).oriented(orientation)
            if mirrored { image = image.oriented(.upMirrored) }
            let longest = max(image.extent.width, image.extent.height)
            if longest > 0 {
                let scale = CGFloat(size) / longest
                image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            }
            if let space = CGColorSpace(name: CGColorSpace.sRGB),
               let data = context.jpegRepresentation(of: image, colorSpace: space,
                                                     options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.55]) {
                done(data)
            }
            lock.lock(); busy = false; lock.unlock()
        }
    }
}
#endif
