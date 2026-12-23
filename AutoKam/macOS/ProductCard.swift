#if os(macOS)
import Foundation
import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

/// The picture that goes into Final Cut for a product photo (her layout, Dec 23): one white
/// card, the product on the left and its ingredients as one centered paragraph beside it,
/// the whole list. A photo that's already a finished card (the list is printed on it) goes in
/// as it is. Nothing is made up: no price, size, bold words or swoosh, since nothing gives
/// them for a plain photo. Written to the session's "Product Cards" folder; the dropped photo
/// is never changed.
enum ProductCard {
    /// Still formats Final Cut imports (Apple: "Media formats supported in Final Cut Pro for
    /// Mac": BMP, GIF, HEIF, JPEG, PDF, PNG, PSD, RAW, TGA, TIFF), by file extension.
    static let finalCutStills: Set<String> = [
        "bmp", "gif", "heic", "heif", "jpg", "jpeg", "pdf", "png", "psd", "tga", "tif", "tiff",
        // Camera RAW.
        "dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2", "raf", "orf", "rw2", "pef", "srw", "3fr", "iiq",
    ]

    /// Whether this Mac can open the file as a picture (every format ImageIO reads: JPEG, PNG,
    /// HEIC, AVIF, WebP, JPEG XL, TIFF, GIF, BMP, PSD, camera RAW and more, by what the file
    /// holds, not its name).
    static func isPicture(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return CGImageSourceGetCount(source) > 0 && CGImageSourceGetType(source) != nil
    }

    /// The file Final Cut gets for this photo.
    /// - `ingredients` and not a finished card: a card is drawn.
    /// - A format Final Cut takes: the photo itself.
    /// - Any other format (AVIF, WebP, JPEG XL...): a full-size PNG copy of it.
    static func still(for photo: URL, ingredients: String?, isCard: Bool, folder: URL) -> URL {
        let list = ingredients?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !isCard, !list.isEmpty, let card = drawCard(photo: photo, ingredients: list, folder: folder) {
            return card
        }
        if finalCutStills.contains(photo.pathExtension.lowercased()) { return photo }
        return pngCopy(of: photo, folder: folder) ?? photo
    }

    private static func image(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 100_000]
        // Upright (EXIF orientation applied), at its full size.
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// A file name that changes when what's drawn changes, so an old card is never reused.
    private static func key(_ parts: [String]) -> String {
        var hash: UInt64 = 1469598103934665603
        for byte in parts.joined(separator: "\u{1F}").utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        return String(hash, radix: 16)
    }

    private static func modified(_ url: URL) -> String {
        let date = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? nil
        return String(date?.timeIntervalSince1970 ?? 0)
    }

    private static func write(_ image: CGImage, to url: URL) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination)
    }

    private static func pngCopy(of photo: URL, folder: URL) -> URL? {
        let name = photo.deletingPathExtension().lastPathComponent + " " + key([photo.path, modified(photo)]) + ".png"
        let url = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) { return url }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let picture = image(photo), write(picture, to: url) else { return nil }
        return url
    }

    /// The card: white, rounded corners, the product on the left (whole, keeping its shape) and
    /// the whole ingredient list centered on the right, as big as fits. 3000 by 3000 pixels so
    /// it stays sharp when she scales it up.
    static func drawCard(photo: URL, ingredients: String, folder: URL) -> URL? {
        let name = photo.deletingPathExtension().lastPathComponent + " card " + key([photo.path, modified(photo), ingredients, "v1"]) + ".png"
        let url = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) { return url }
        guard let product = image(photo) else { return nil }
        let side = 3000
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let full = CGRect(x: 0, y: 0, width: side, height: side)
        context.clear(full)
        // The card.
        let corner = CGFloat(side) * 0.04
        context.addPath(CGPath(roundedRect: full, cornerWidth: corner, cornerHeight: corner, transform: nil))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fillPath()
        let pad = CGFloat(side) * 0.05
        // The product: the left third or so, whole.
        let photoArea = CGRect(x: pad, y: pad, width: CGFloat(side) * 0.34, height: CGFloat(side) - pad * 2)
        let aspect = CGFloat(product.width) / CGFloat(max(product.height, 1))
        var drawn = photoArea
        if aspect > photoArea.width / photoArea.height {
            drawn.size.height = photoArea.width / aspect
        } else {
            drawn.size.width = photoArea.height * aspect
        }
        drawn.origin.x = photoArea.midX - drawn.width / 2
        drawn.origin.y = photoArea.midY - drawn.height / 2
        context.interpolationQuality = .high
        context.draw(product, in: drawn)
        // The list: centered, as big as fits (never cut).
        let textArea = CGRect(x: photoArea.maxX + pad * 0.6, y: pad, width: CGFloat(side) - photoArea.maxX - pad * 1.6,
                              height: CGFloat(side) - pad * 2)
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byWordWrapping
        func attributed(_ size: CGFloat) -> NSAttributedString {
            NSAttributedString(string: ingredients, attributes: [
                .font: NSFont(name: "Helvetica Neue", size: size) ?? NSFont.systemFont(ofSize: size),
                .foregroundColor: NSColor(white: 0.25, alpha: 1),
                .paragraphStyle: style,
            ])
        }
        func height(_ size: CGFloat) -> CGFloat {
            let setter = CTFramesetterCreateWithAttributedString(attributed(size))
            return CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(location: 0, length: 0), nil,
                                                                CGSize(width: textArea.width, height: .greatestFiniteMagnitude), nil).height
        }
        var low: CGFloat = 4, high: CGFloat = 160
        while high - low > 0.5 {
            let mid = (low + high) / 2
            if height(mid) <= textArea.height { low = mid } else { high = mid }
        }
        let text = attributed(low)
        let used = height(low)
        let box = CGRect(x: textArea.minX, y: textArea.midY - used / 2, width: textArea.width, height: used + 1)
        let setter = CTFramesetterCreateWithAttributedString(text)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), CGPath(rect: box, transform: nil), nil)
        CTFrameDraw(frame, context)
        guard let picture = context.makeImage() else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return write(picture, to: url) ? url : nil
    }
}
#endif
