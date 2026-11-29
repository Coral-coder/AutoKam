#if os(macOS)
import Foundation
import AVFoundation
import Vision
import ImageIO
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
    static let defaultDomains = ["sephora.com", "ulta.com", "yesstyle.com", "incidecoder.com", "skinsort.com"]

    // MARK: Which product

    /// A moment in the take where a product is presented, with a picture of it.
    struct Sighting {
        var at: Double          // seconds into the take
        var image: CGImage
        var jpeg: Data
    }

    /// What was identified, and pages Google matched to the picture.
    struct Identified {
        var name: String
        var at: Double
        var pages: [URL]
    }

    /// Phrases she uses when she brings a product in.
    static let introPhrases = [
        "new product", "i've got this", "i got this", "got this from", "here's this", "here is this", "here's the",
        "this is the", "check out", "check this", "i'm using", "i've been using", "i'm trying", "trying out",
        "picked up", "this one is", "obsessed with", "loving this", "my new", "introducing", "today i have",
        "i have this", "this little", "this product",
    ]

    /// When she introduces a product (from the transcript).
    static func introMoments(_ transcript: [Transcriber.Line]) -> [Double] {
        transcript.filter { line in
            let text = line.text.lowercased()
            return introPhrases.contains { text.contains($0) }
        }.map(\.start)
    }

    /// A frame of the movie, as image + JPEG.
    static func frame(of movie: URL, at seconds: Double) async -> Sighting? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1920, height: 1920)
        guard let image = try? await generator.image(at: CMTime(seconds: max(0, seconds), preferredTimescale: 600)).image,
              let jpeg = jpegData(image) else { return nil }
        return Sighting(at: seconds, image: image, jpeg: jpeg)
    }

    static func sighting(fromJPEG url: URL, at: Double) -> Sighting? {
        guard let data = try? Data(contentsOf: url),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return Sighting(at: at, image: image, jpeg: data)
    }

    private static func jpegData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// Label text, biggest lettering first (brand and product names are the big print).
    static func labelText(_ image: CGImage) -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? [])
            .compactMap { obs -> (String, CGFloat)? in
                guard let c = obs.topCandidates(1).first, c.confidence > 0.3 else { return nil }
                let t = c.string.trimmingCharacters(in: .whitespacesAndNewlines)
                return t.count >= 2 ? (t, obs.boundingBox.height) : nil
            }
            .sorted { $0.1 > $1.1 }
            .prefix(10).map(\.0)
    }

    private static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 3 })
    }

    /// Works out the product from the moments she presents one. With no such moment there is
    /// no product (so nothing gets made up). The picture leads: Google's reverse image search
    /// and the label text; what she said only helps choose, since speech recognition often
    /// mishears brand names.
    static func identify(transcript: [Transcriber.Line], sightings given: [Sighting], movie: URL,
                         keys: SearchKeys) async -> Identified? {
        var sightings = given
        if sightings.isEmpty {
            for moment in introMoments(transcript).prefix(2) {
                if let s = await frame(of: movie, at: moment + 1.0) { sightings.append(s) }
            }
        }
        guard !sightings.isEmpty else { return nil }

        for sighting in sightings {
            let label = labelText(sighting.image)
            var google: GoogleVision.Result?
            if let key = keys.google { google = await GoogleVision.analyze(jpeg: sighting.jpeg, key: key) }
            var labelParts: [String] = label
            if let text = google?.text { labelParts.append(text) }
            let labelAll: String = labelParts.joined(separator: " ")
            let guesses: String = google?.bestGuesses.joined(separator: " ") ?? ""
            let titles: [String] = google?.pages.map { $0.title } ?? []
            let evidence: Set<String> = words([labelAll, guesses, titles.joined(separator: " ")].joined(separator: " "))
            let spoken = transcript.filter { $0.end >= sighting.at - 6 && $0.start <= sighting.at + 10 }
                .map(\.text).joined(separator: " ")

            var name: String?
            let guessList: String = google.map { $0.bestGuesses.joined(separator: "; ") } ?? "none"
            let pageList: String = titles.isEmpty ? "none" : titles.prefix(6).joined(separator: " | ")
            let labelShort = String(labelAll.prefix(600))
            let spokenShort = String(spoken.prefix(400))
            if let answer = await askModel("""
                A skincare creator is holding up a product on camera. Identify the exact product \
                (brand and product name).
                Text printed on the product: \(labelShort)
                Google image search best guess: \(guessList)
                Google pages with this image: \(pageList)
                What she says (speech recognition, may misspell names): "\(spokenShort)"
                Answer with only the brand and product name taken from the printed text or Google results, \
                or NONE if it can't be identified.
                """) {
                let cleaned = answer.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\".*")))
                // Only accept a name the picture backs up.
                if !cleaned.isEmpty, cleaned.uppercased() != "NONE", cleaned.count < 120,
                   !words(cleaned).intersection(evidence).isEmpty { name = cleaned }
            }
            if name == nil, let guess = google?.bestGuesses.first, guess.count >= 4 {
                name = guess
            }
            if name == nil, let title = google?.pages.map(\.title).first(where: { !words($0).intersection(words(labelAll)).isEmpty }) {
                name = title.components(separatedBy: CharacterSet(charactersIn: "|–—")).first?
                    .trimmingCharacters(in: .whitespaces)
            }
            if name == nil, label.count >= 2 {
                // Brand + product line: the two biggest pieces of print.
                let candidate = label.prefix(2).joined(separator: " ")
                if candidate.filter(\.isLetter).count >= 5 { name = candidate }
            }
            if let name, !name.isEmpty {
                return Identified(name: name, at: sighting.at, pages: google?.pages.map(\.url) ?? [])
            }
        }
        return nil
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

    /// Ingredient list for a product: shop pages Google matched to the picture, then a web
    /// search on each listed site, then the open web, then Open Beauty Facts.
    static func lookUp(_ product: String, domains: [String], keys: SearchKeys, hintPages: [URL] = []) async -> ProductInfo? {
        func onList(_ url: URL) -> Bool {
            guard let host = url.host else { return false }
            return domains.contains { host == $0 || host.hasSuffix("." + $0) }
        }
        var tried = Set<URL>()
        func tryPage(_ url: URL) async -> ProductInfo? {
            guard tried.insert(url).inserted, let html = await fetch(url),
                  let ingredients = extractIngredients(fromHTML: html) else { return nil }
            return ProductInfo(name: product, ingredients: ingredients, source: url.absoluteString)
        }
        for page in hintPages.filter(onList).prefix(4) {
            if let found = await tryPage(page) { return found }
        }
        for domain in domains {
            for page in await WebSearch.links("\(product) ingredients", site: domain, keys: keys).prefix(2) {
                if let found = await tryPage(page) { return found }
            }
        }
        for page in await WebSearch.links("\"\(product)\" ingredients", site: nil, keys: keys).prefix(4) {
            if let found = await tryPage(page) { return found }
        }
        return await openBeautyFacts(product)
    }

    static func fetch(_ url: URL) async -> String? {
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
