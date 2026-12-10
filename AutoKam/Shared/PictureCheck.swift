import Foundation
import CoreGraphics

/// What one look at a small copy of the picture found: how much is blown out to white, the
/// colour of the whitest thing, her marked white spot, and the two flags. The phone sends the
/// small copy every 2 seconds and the Mac reads it (so the phone only films, focuses and reads
/// her hand signs); with no Mac connected, the phone reads it itself.
struct PictureReading: Codable, Equatable {
    var blownShare = 0.0
    var brightest = 0
    /// Colour (linear light) of the whitest unclipped thing, of her marked spot, and of the
    /// ace flag's white and grey stripes.
    var whitest: FlagFinder.RGB?
    var spot: FlagFinder.RGB?
    var spotProblem: String?
    var flag: FlagFinder.RGB?
    var flagAt: CGPoint?
    /// The rainbow flag's five stripes after purple, each as shares of red, green, blue.
    var rainbow: [Double]?
}

enum PictureCheck {
    /// The size of the small copy that's read.
    static let width = 240, height = 135

    /// `bgra`: the small copy, row 0 at the top, 4 bytes a pixel (blue, green, red, alpha), rows
    /// packed with no padding. `marked`: her white spot (0–1 of the copy), if she set one.
    static func read(bgra: Data, width w: Int, height h: Int, marked: (x: Double, y: Double)?, lookForFlags: Bool) -> PictureReading? {
        guard w > 0, h > 0, bgra.count >= w * h * 4 else { return nil }
        var pixels = [UInt8](repeating: 0, count: w * h * 4) // RGBA
        bgra.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
            for i in 0 ..< w * h {
                pixels[i * 4] = source[i * 4 + 2]; pixels[i * 4 + 1] = source[i * 4 + 1]; pixels[i * 4 + 2] = source[i * 4]
            }
        }
        var reading = PictureReading()
        func linear(_ value: Double) -> Double { pow(value / 255, 2.2) }
        var histogram = [Int](repeating: 0, count: 256)
        var blown = 0
        let total = w * h
        for i in 0 ..< total {
            let r = Int(pixels[i * 4]), g = Int(pixels[i * 4 + 1]), b = Int(pixels[i * 4 + 2])
            if max(r, g, b) >= 250 { blown += 1; continue }
            histogram[(r * 54 + g * 183 + b * 19) >> 8] += 1
        }
        // The brightest 2% that still has colour information.
        var cutoff = 255, counted = 0
        let wanted = max(20, (total - blown) / 50)
        while cutoff > 0, counted < wanted { counted += histogram[cutoff]; cutoff -= 1 }
        var sumR = 0.0, sumG = 0.0, sumB = 0.0, used = 0
        for i in 0 ..< total {
            let r = Int(pixels[i * 4]), g = Int(pixels[i * 4 + 1]), b = Int(pixels[i * 4 + 2])
            guard max(r, g, b) < 250, (r * 54 + g * 183 + b * 19) >> 8 > cutoff else { continue }
            sumR += linear(Double(r)); sumG += linear(Double(g)); sumB += linear(Double(b))
            used += 1
        }
        if used >= 10, cutoff >= 120 {
            reading.whitest = FlagFinder.RGB(r: sumR / Double(used), g: sumG / Double(used), b: sumB / Double(used))
        }
        reading.blownShare = Double(blown) / Double(total)
        reading.brightest = cutoff

        if let marked {
            // Her marked spot (a white or grey thing, however dimly lit): average a small
            // patch around it, leaving out anything blown out.
            let cx = Int(marked.x * Double(w)), cy = Int(marked.y * Double(h))
            var r = 0.0, g = 0.0, b = 0.0, n = 0, clipped = 0
            for y in max(0, cy - 5) ... max(0, min(h - 1, cy + 5)) {
                for x in max(0, cx - 5) ... max(0, min(w - 1, cx + 5)) {
                    let i = (y * w + x) * 4
                    let pr = Int(pixels[i]), pg = Int(pixels[i + 1]), pb = Int(pixels[i + 2])
                    if max(pr, pg, pb) >= 250 { clipped += 1; continue }
                    r += linear(Double(pr)); g += linear(Double(pg)); b += linear(Double(pb))
                    n += 1
                }
            }
            if n < 20 {
                reading.spotProblem = clipped > n ? "The white spot is blown out" : "Can\u{2019}t read the white spot"
            } else if g / Double(n) < 0.005 {
                reading.spotProblem = "The white spot is too dark to read"
            } else {
                let seen = FlagFinder.RGB(r: r / Double(n), g: g / Double(n), b: b / Double(n))
                let red = seen.g / max(seen.r, 0.0001), blue = seen.g / max(seen.b, 0.0001)
                if red < 0.6 || red > 1.67 || blue < 0.6 || blue > 1.67 {
                    reading.spotProblem = "The white spot looks coloured, not white"
                } else {
                    reading.spot = seen
                }
            }
        }

        if lookForFlags {
            let found = FlagFinder.find(pixels: pixels, width: w, height: h)
            if let ace = found.ace {
                // The grey stripe always counts; the white one too unless it's blown out.
                var r = linear(ace.grey.r), g = linear(ace.grey.g), b = linear(ace.grey.b)
                if max(ace.white.r, ace.white.g, ace.white.b) < 245 {
                    // Scale white to grey's brightness so each stripe has an equal say.
                    let k = g / max(linear(ace.white.g), 0.0001)
                    r = (r + linear(ace.white.r) * k) / 2; b = (b + linear(ace.white.b) * k) / 2
                    g = (g + linear(ace.white.g) * k) / 2
                }
                reading.flag = FlagFinder.RGB(r: r, g: g, b: b)
                reading.flagAt = ace.greyAt
            }
            if let rainbow = found.rainbow {
                reading.rainbow = rainbow.stripes.flatMap { c -> [Double] in
                    let sum = max(c.r + c.g + c.b, 1)
                    return [c.r / sum, c.g / sum, c.b / sum]
                }
            }
        }
        return reading
    }
}
