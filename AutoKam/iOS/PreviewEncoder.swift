#if os(iOS)
import CoreImage
import ImageIO
import QuartzCore
import Vision

/// Turns camera frames into small JPEGs (about 15 a second) for the live view on the Mac.
final class PreviewEncoder {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let queue = DispatchQueue(label: "autokam.preview", qos: .utility)
    private let lock = NSLock()
    private var busy = false
    private var lastRun: CFTimeInterval = 0

    private let locateQueue = DispatchQueue(label: "autokam.locate", qos: .utility)
    private var locating = false // locateQueue

    /// Finds the product she's holding: the most object-like thing inside `area` (upright frame,
    /// 0–1, origin top-left), preferring the one at or nearest `near`. Calls back (on a
    /// background queue) with its box in the same coordinates, or nil. Skips the request if the
    /// last one is still running.
    func locateProduct(_ pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation, area: CGRect,
                       near: CGPoint, _ done: @escaping (CGRect?) -> Void) {
        let context = self.context
        locateQueue.async { [self] in
            guard !locating else { return }
            locating = true
            defer { locating = false }
            var image = CIImage(cvPixelBuffer: pixelBuffer).oriented(orientation)
            let extent = image.extent
            let clipped = area.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard !clipped.isNull, clipped.width > 0.02, clipped.height > 0.02 else { done(nil); return }
            // Core Image is y-up.
            let crop = CGRect(x: extent.minX + clipped.minX * extent.width,
                              y: extent.minY + (1 - clipped.maxY) * extent.height,
                              width: clipped.width * extent.width, height: clipped.height * extent.height)
            let scale = min(1, 512 / max(crop.width, crop.height))
            image = image.cropped(to: crop)
                .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            guard let cgImage = context.createCGImage(image, from: image.extent) else { done(nil); return }
            let request = VNGenerateObjectnessBasedSaliencyImageRequest()
            try? VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request])
            let objects = request.results?.first?.salientObjects ?? []
            // Vision boxes are 0–1 within the crop, y-up; turn them into frame coordinates.
            let boxes: [CGRect] = objects.map { o in
                let b = o.boundingBox
                return CGRect(x: clipped.minX + b.minX * clipped.width,
                              y: clipped.minY + (1 - b.maxY) * clipped.height,
                              width: b.width * clipped.width, height: b.height * clipped.height)
            }.filter { $0.width > 0.03 && $0.height > 0.03 }
            func distance(_ r: CGRect) -> CGFloat { hypot(r.midX - near.x, r.midY - near.y) }
            let holding = boxes.filter { $0.insetBy(dx: -0.03, dy: -0.03).contains(near) }
            let best = (holding.isEmpty ? boxes : holding).min { distance($0) < distance($1) }
            done(best)
        }
    }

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
