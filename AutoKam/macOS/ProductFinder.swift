#if os(macOS)
import Foundation
import AVFoundation
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

/// A product talked about in a take, and its ingredients.
struct ProductInfo: Codable, Hashable {
    var name: String
    var ingredients: String
    /// Where the ingredients came from (a product page), if found online.
    var source: String?
    /// Seconds into the take where she mentions it.
    var mentionAt: Double?
}

/// Works out which product a take is about (label text on screen + what she says), then finds
/// its ingredients on the shop sites in the list, falling back to Open Beauty Facts.
enum ProductFinder {
    static let defaultDomains = ["sephora.com", "ulta.com", "yesstyle.com"]

    // MARK: Which product

    /// Reads the text on screen (product labels) from a few frames of the take.
    static func screenText(in movie: URL) async -> [String] {
        let asset = AVURLAsset(url: movie)
        guard let duration = try? await asset.load(.duration), duration.seconds > 0 else { return [] }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1920, height: 1920)
        let count = min(8, max(2, Int(duration.seconds / 2)))
        var counts: [String: Int] = [:]
        for i in 0 ..< count {
            let time = CMTime(seconds: duration.seconds * (Double(i) + 0.5) / Double(count), preferredTimescale: 600)
            guard let image = try? await generator.image(at: time).image else { continue }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            for observation in request.results ?? [] {
                guard let candidate = observation.topCandidates(1).first, candidate.confidence > 0.4 else { continue }
                let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.count >= 3 { counts[text, default: 0] += 1 }
            }
        }
        // Text seen in several frames is the label, not something passing by.
        return counts.sorted { $0.value == $1.value ? $0.key.count > $1.key.count : $0.value > $1.value }
            .prefix(12).map(\.key)
    }

    /// The product name to look up, and when she first mentions it.
    static func identify(transcript: [Transcriber.Line], screenText: [String]) async -> (name: String, mentionAt: Double?)? {
        let spoken = transcript.map(\.text).joined(separator: " ")
        guard !spoken.isEmpty || !screenText.isEmpty else { return nil }
        var name: String?
        if let answer = await askModel("""
            A skincare creator is filming a video. Text read from the product label on screen: \
            \(screenText.joined(separator: " | ")). What she says: "\(spoken)". \
            Which single product (brand and product name) is she talking about? Answer with only \
            the brand and product name, or NONE if no product is mentioned.
            """) {
            let cleaned = answer.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\".")))
            if !cleaned.isEmpty, cleaned.uppercased() != "NONE", cleaned.count < 120 { name = cleaned }
        }
        if name == nil {
            // Without the on-device model: the two most-seen label lines.
            let label = screenText.prefix(2).joined(separator: " ")
            if label.count >= 4 { name = label }
        }
        guard let name else { return nil }
        // When she first says a word from the product name.
        let words = Set(name.lowercased().split(separator: " ").map(String.init).filter { $0.count >= 4 })
        let mention = transcript.first { line in words.contains { line.text.lowercased().contains($0) } }?.start
        return (name, mention)
    }

    /// Apple's on-device language model (macOS 26+), when it's available on this Mac.
    static func askModel(_ prompt: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else { return nil }
            let session = LanguageModelSession()
            return try? await session.respond(to: prompt).content
        }
        #endif
        return nil
    }

    // MARK: Ingredients

    /// Searches each shop domain for the product's page and reads its ingredient list; then
    /// Open Beauty Facts. Returns nil if nothing was found.
    static func lookUp(_ product: String, domains: [String]) async -> ProductInfo? {
        for domain in domains {
            for page in await searchPages(for: product, on: domain).prefix(2) {
                if let html = await fetch(page), let ingredients = extractIngredients(fromHTML: html) {
                    return ProductInfo(name: product, ingredients: ingredients, source: page.absoluteString)
                }
            }
        }
        if let found = await openBeautyFacts(product) { return found }
        return nil
    }

    /// Product pages on `domain` for a search (via DuckDuckGo's HTML results).
    private static func searchPages(for product: String, on domain: String) async -> [URL] {
        var components = URLComponents(string: "https://html.duckduckgo.com/html/")!
        components.queryItems = [URLQueryItem(name: "q", value: "site:\(domain) \(product) ingredients")]
        guard let url = components.url, let html = await fetch(url) else { return [] }
        var results: [URL] = []
        // Result links are redirects carrying the real address in "uddg=".
        let pattern = #"uddg=([^&"']+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(html.startIndex..., in: html)
        for match in regex.matches(in: html, range: range) {
            guard let r = Range(match.range(at: 1), in: html),
                  let decoded = String(html[r]).removingPercentEncoding,
                  let link = URL(string: decoded), let host = link.host,
                  host == domain || host.hasSuffix("." + domain),
                  !results.contains(link) else { continue }
            results.append(link)
        }
        return results
    }

    private static func fetch(_ url: URL) async -> String? {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 15_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode ?? 0 < 400 else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    /// Finds an INCI-style ingredient list in a product page: first in embedded JSON, then
    /// in the text after an "Ingredients" heading.
    static func extractIngredients(fromHTML html: String) -> String? {
        let jsonPattern = #""(?:ingredients?|ingredientDesc|ingredientList|ingredients_text)"\s*:\s*"((?:[^"\\]|\\.){40,4000})""#
        if let regex = try? NSRegularExpression(pattern: jsonPattern, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
           let r = Range(match.range(at: 1), in: html) {
            let raw = String(html[r]).replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\n", with: " ")
            if let list = bestList(in: plainText(raw)) { return list }
        }
        let text = plainText(html)
        var search = text.startIndex
        while let found = text.range(of: "ingredients", options: .caseInsensitive, range: search ..< text.endIndex) {
            let end = text.index(found.upperBound, offsetBy: 3000, limitedBy: text.endIndex) ?? text.endIndex
            if let list = bestList(in: String(text[found.upperBound ..< end])) { return list }
            search = found.upperBound
        }
        return nil
    }

    /// The first run of text that looks like an ingredient list (many commas, short items).
    private static func bestList(in text: String) -> String? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ":-–")))
        let sentences = cleaned.components(separatedBy: CharacterSet(charactersIn: "\n.")).map { $0.trimmingCharacters(in: .whitespaces) }
        for candidate in sentences {
            let items = candidate.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if items.count >= 6, items.allSatisfy({ $0.count <= 60 }) {
                return items.joined(separator: ", ")
            }
        }
        return nil
    }

    private static func plainText(_ html: String) -> String {
        var text = html
        for pattern in ["<script[\\s\\S]*?</script>", "<style[\\s\\S]*?</style>", "<br\\s*/?>", "</(p|div|li|h\\d)>", "<[^>]+>"] {
            let replacement = pattern.contains("br") || pattern.hasPrefix("</") ? "\n" : " "
            text = text.replacingOccurrences(of: pattern, with: replacement, options: [.regularExpression, .caseInsensitive])
        }
        let entities = ["&amp;": "&", "&nbsp;": " ", "&#39;": "'", "&quot;": "\"", "&lt;": "<", "&gt;": ">", "&#x27;": "'"]
        for (k, v) in entities { text = text.replacingOccurrences(of: k, with: v) }
        return text.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
    }

    /// Open Beauty Facts: a free, open database of cosmetics and their ingredients.
    private static func openBeautyFacts(_ product: String) async -> ProductInfo? {
        var components = URLComponents(string: "https://world.openbeautyfacts.org/cgi/search.pl")!
        components.queryItems = [
            URLQueryItem(name: "search_terms", value: product),
            URLQueryItem(name: "search_simple", value: "1"),
            URLQueryItem(name: "json", value: "1"),
            URLQueryItem(name: "page_size", value: "5"),
        ]
        guard let url = components.url, let body = await fetch(url), let data = body.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let products = json["products"] as? [[String: Any]] else { return nil }
        for item in products {
            if let ingredients = (item["ingredients_text_en"] as? String) ?? (item["ingredients_text"] as? String),
               ingredients.count > 20 {
                let code = item["code"] as? String
                return ProductInfo(name: product, ingredients: ingredients,
                                   source: code.map { "https://world.openbeautyfacts.org/product/\($0)" })
            }
        }
        return nil
    }
}
#endif
