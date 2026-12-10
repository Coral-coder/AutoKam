import Foundation
import CoreGraphics

/// Finds two flags in a small copy of the picture, whichever way up they are:
///  - the ace flag (purple, white, grey, black) — its white and grey stripes are neutral, so
///    they make a white-balance reference, however dimly they're lit;
///  - the rainbow flag — its colours make a check that the picture's colour hasn't drifted.
/// Both are found by starting on a purple stripe and walking across the stripes.
enum FlagFinder {
    struct RGB: Codable, Equatable { var r: Double, g: Double, b: Double }

    struct Ace {
        /// Stripe colours (0–255).
        var white: RGB, grey: RGB
        /// Middle of the grey stripe, as a share of the picture (origin top-left).
        var greyAt: CGPoint
        var whiteAt: CGPoint
    }

    struct Rainbow {
        /// Blue, green, yellow, orange, red (0–255).
        var stripes: [RGB]
    }

    /// `pixels`: RGBA, `width` × `height`, row 0 at the top.
    static func find(pixels: [UInt8], width w: Int, height h: Int) -> (ace: Ace?, rainbow: Rainbow?) {
        func at(_ x: Double, _ y: Double) -> RGB? {
            let xi = Int(x.rounded()), yi = Int(y.rounded())
            guard xi >= 0, yi >= 0, xi < w, yi < h else { return nil }
            let i = (yi * w + xi) * 4
            return RGB(r: Double(pixels[i]), g: Double(pixels[i + 1]), b: Double(pixels[i + 2]))
        }
        func hsv(_ c: RGB) -> (h: Double, s: Double, v: Double) {
            let mx = max(c.r, c.g, c.b), mn = min(c.r, c.g, c.b), d = mx - mn
            let s = mx == 0 ? 0 : d / mx
            var hue = 0.0
            if d > 0 {
                if mx == c.r { hue = (60 * ((c.g - c.b) / d)).truncatingRemainder(dividingBy: 360) }
                else if mx == c.g { hue = 60 * ((c.b - c.r) / d) + 120 }
                else { hue = 60 * ((c.r - c.g) / d) + 240 }
                if hue < 0 { hue += 360 }
            }
            return (hue, s, mx / 255)
        }
        func isPurple(_ c: RGB) -> Bool {
            let (hue, s, v) = hsv(c)
            return s > 0.28 && hue >= 235 && hue <= 335 && v > 0.12
        }
        func hueIn(_ c: RGB, _ lo: Double, _ hi: Double) -> Bool {
            let (hue, s, v) = hsv(c)
            guard s >= 0.35, v >= 0.2 else { return false }
            return lo <= hi ? (hue >= lo && hue <= hi) : (hue >= lo || hue <= hi)
        }
        func luma(_ c: RGB) -> Double { 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b }

        var bestAce: (score: Double, ace: Ace)?
        var bestRainbow: (score: Double, rainbow: Rainbow)?
        let rainbowHues: [(Double, Double)] = [(190, 250), (80, 175), (40, 72), (12, 42), (340, 14)]
        let directions: [(Double, Double)] = (0 ..< 24).map { k in
            let a = 2 * Double.pi * Double(k) / 24
            return (cos(a), sin(a))
        }

        var y = 0
        while y < h {
            var x = 0
            while x < w {
                defer { x += 2 }
                guard let seed = at(Double(x), Double(y)), isPurple(seed) else { continue }
                for (dx, dy) in directions {
                    // How wide the purple stripe is along this line.
                    var forward = 0
                    while forward < 60, let c = at(Double(x) + dx * Double(forward + 1), Double(y) + dy * Double(forward + 1)), isPurple(c) { forward += 1 }
                    var back = 0
                    while back < 60, let c = at(Double(x) - dx * Double(back + 1), Double(y) - dy * Double(back + 1)), isPurple(c) { back += 1 }
                    let stripeWidth = Double(forward + back + 1)
                    guard stripeWidth >= 4, stripeWidth <= 60 else { continue }
                    let edgeX = Double(x) + dx * Double(forward + 1), edgeY = Double(y) + dy * Double(forward + 1)
                    // Five samples across the middle of the stripe `index` stripes further on.
                    func stripe(_ index: Int) -> (mean: RGB, points: [RGB])? {
                        var points: [RGB] = []
                        for t in [0.3, 0.4, 0.5, 0.6, 0.7] {
                            let d = (Double(index) + t) * stripeWidth
                            guard let c = at(edgeX + dx * d, edgeY + dy * d) else { return nil }
                            points.append(c)
                        }
                        let n = Double(points.count)
                        return (RGB(r: points.reduce(0) { $0 + $1.r } / n, g: points.reduce(0) { $0 + $1.g } / n,
                                    b: points.reduce(0) { $0 + $1.b } / n), points)
                    }
                    func point(_ stripes: Double) -> CGPoint {
                        CGPoint(x: (edgeX + dx * stripes * stripeWidth) / Double(w), y: (edgeY + dy * stripes * stripeWidth) / Double(h))
                    }

                    // Ace: three flat stripes getting darker (white, grey, black), the white and
                    // grey sharing the same slight tint.
                    var flat: [RGB] = []
                    for index in 0 ..< 3 {
                        guard let s = stripe(index) else { break }
                        let lumas = s.points.map(luma)
                        guard let hi = lumas.max(), let lo = lumas.min(), hi - lo <= 0.25 * max(hi, 40) else { break }
                        flat.append(s.mean)
                    }
                    if flat.count == 3 {
                        let l = flat.map(luma)
                        let whiteR = flat[0].r / max(flat[0].g, 1), whiteB = flat[0].b / max(flat[0].g, 1)
                        let greyR = flat[1].r / max(flat[1].g, 1), greyB = flat[1].b / max(flat[1].g, 1)
                        let sameTint = abs(whiteR - greyR) < 0.10 && abs(whiteB - greyB) < 0.10
                        let nearNeutral = [whiteR, whiteB, greyR, greyB].allSatisfy { $0 > 0.6 && $0 < 1.67 }
                        if sameTint, nearNeutral, l[0] > l[1] * 1.2, l[1] > l[2] * 1.6, l[0] > 60, l[2] < 70 {
                            let stepOne: Double = min(l[0] / max(l[1], 1.0), 2.0)
                            let stepTwo: Double = min(l[1] / max(l[2], 1.0), 4.0)
                            let tintGap: Double = abs(whiteR - greyR) + abs(whiteB - greyB)
                            let score: Double = stepOne + stepTwo - tintGap * 5.0 - stripeWidth * 0.03
                            if bestAce == nil || score > bestAce!.score {
                                bestAce = (score, Ace(white: flat[0], grey: flat[1], greyAt: point(1.5), whiteAt: point(0.5)))
                            }
                        }
                    }

                    // Rainbow: blue, green, yellow, orange, red after the purple.
                    var colours: [RGB] = []
                    for (index, range) in rainbowHues.enumerated() {
                        guard let s = stripe(index), s.points.filter({ hueIn($0, range.0, range.1) }).count >= 4 else { break }
                        colours.append(s.mean)
                    }
                    if colours.count == rainbowHues.count, bestRainbow == nil || stripeWidth > bestRainbow!.score {
                        bestRainbow = (stripeWidth, Rainbow(stripes: colours))
                    }
                }
            }
            y += 2
        }
        return (bestAce?.ace, bestRainbow?.rainbow)
    }
}
