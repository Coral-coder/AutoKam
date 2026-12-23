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
    /// The barcode number (UPC / EAN) it was identified by, if one was read or typed.
    var upc: String? = nil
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
        /// Already found along with the name (from a product database).
        var ingredients: String? = nil
        var source: String? = nil
        var upc: String? = nil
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

    /// A frame of the movie, as image + JPEG; only the part inside `zone` (the product box, as a
    /// share of the upright picture, origin top-left) when one is given.
    static func frame(of movie: URL, at seconds: Double, zone: CGRect? = nil) async -> Sighting? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1920, height: 1920)
        guard var image = try? await generator.image(at: CMTime(seconds: max(0, seconds), preferredTimescale: 600)).image
        else { return nil }
        if let zone {
            let w = CGFloat(image.width), h = CGFloat(image.height)
            let crop = CGRect(x: zone.minX * w, y: zone.minY * h, width: zone.width * w, height: zone.height * h).integral
            if crop.width >= 32, crop.height >= 32, let cropped = image.cropping(to: crop) { image = cropped }
        }
        guard let jpeg = jpegData(image) else { return nil }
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
                         keys: SearchKeys, zone: CGRect? = nil) async -> Identified? {
        var sightings = given
        if sightings.isEmpty {
            for moment in introMoments(transcript).prefix(2) {
                if let s = await frame(of: movie, at: moment + 1.0, zone: zone) { sightings.append(s) }
            }
        }
        guard !sightings.isEmpty else { return nil }

        // First, with no keys at all: a barcode, or the label matched against product databases.
        var seenCode: String?
        for sighting in sightings {
            guard let code = barcode(in: sighting.image) else { continue }
            seenCode = code
            if let hit = await lookUpBarcode(code) {
                return Identified(name: hit.name, at: sighting.at, pages: hit.page.map { [$0] } ?? [],
                                  ingredients: hit.ingredients, source: hit.page?.absoluteString, upc: code)
            }
        }
        for sighting in sightings {
            let label = labelText(sighting.image)
            let spoken = transcript.filter { $0.end >= sighting.at - 6 && $0.start <= sighting.at + 10 }
                .map(\.text).joined(separator: " ")
            if let hit = await matchInDatabases(label: label, spoken: spoken) {
                return Identified(name: hit.name, at: sighting.at, pages: hit.page.map { [$0] } ?? [],
                                  ingredients: hit.ingredients, source: hit.page?.absoluteString, upc: seenCode)
            }
        }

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

    // MARK: Finding it without keys

    struct Candidate {
        var name: String
        var page: URL?
        var ingredients: String?
        /// 0–1: how sure the match is (how much of the name is printed on the pack).
        var confidence: Double = 0
        var upc: String? = nil
    }

    /// The same barcode as stores write it: a 12-digit UPC is a 13-digit EAN with a 0 in front.
    static func barcodeForms(_ code: String) -> [String] {
        let digits = code.filter(\.isNumber)
        var forms = [digits]
        if digits.count == 13, digits.hasPrefix("0") { forms.append(String(digits.dropFirst())) }
        if digits.count == 12 { forms.append("0" + digits) }
        return forms
    }

    /// Looks a barcode number up: Open Beauty Facts (which has ingredients), then UPCitemdb and
    /// Open Products Facts for the name, with the ingredients then found by that name.
    static func lookUpBarcode(_ code: String) async -> Candidate? {
        let forms = barcodeForms(code)
        guard let digits = forms.first, digits.count >= 8 else { return nil }
        for form in forms {
            if let hit = await openBeautyFacts(barcode: form) {
                return Candidate(name: hit.name, page: hit.source.flatMap { URL(string: $0) }, ingredients: hit.ingredients,
                                 confidence: 0.99, upc: digits)
            }
        }
        var name: String?
        for form in forms where name == nil {
            name = await upcItemName(form)
        }
        if name == nil, let url = URL(string: "https://world.openproductsfacts.org/api/v2/product/\(digits).json") {
            name = await obfProducts(url).compactMap(obfCandidate).first?.name
        }
        guard let name, !name.isEmpty else { return nil }
        // The name from a barcode database; ingredients from the ingredient database.
        var result = Candidate(name: name, page: nil, ingredients: nil, confidence: 0.99, upc: digits)
        let listed = await inciSearch(name)
        let wanted = words(name)
        var best: (candidate: Candidate, score: Double)?
        for candidate in listed {
            // Barcode titles carry sizes and extras, so judge by the database name's words.
            guard let score = fit(candidate.name, label: wanted, spoken: []) else { continue }
            if best == nil || score > best!.score { best = (candidate, score) }
        }
        if let page = best?.candidate.page, let html = await fetch(page), let ingredients = extractIngredients(fromHTML: html) {
            result.page = page
            result.ingredients = ingredients
            if let cleaner = best?.candidate.name { result.name = cleaner }
        }
        return result
    }

    /// UPCitemdb's free lookup (no key; a limited number a day).
    private static func upcItemName(_ code: String) async -> String? {
        guard let url = URL(string: "https://api.upcitemdb.com/prod/trial/lookup?upc=\(code)"),
              let body = await fetch(url), let data = body.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["items"] as? [[String: Any]], let item = items.first else { return nil }
        let title = (item["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let brand = (item["brand"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        return brand.isEmpty || title.lowercased().contains(brand.lowercased()) ? title : "\(brand) \(title)"
    }

    /// How sure a database name is, given the label: all of its words on the pack → 90%+.
    static func confidence(_ name: String, label: Set<String>) -> Double {
        let nameWords = words(name)
        guard !nameWords.isEmpty else { return 0 }
        var matched = 0
        for word in nameWords {
            var hit = label.contains(word)
            if !hit, word.count >= 5 {
                for printed in label where printed.count >= 5 {
                    if printed.hasPrefix(word) || word.hasPrefix(printed) { hit = true; break }
                }
            }
            if hit { matched += 1 }
        }
        let share = Double(matched) / Double(nameWords.count)
        if share >= 0.999 { return matched >= 3 ? 0.97 : matched == 2 ? 0.9 : 0.6 }
        if share >= 0.8, matched >= 4 { return 0.9 }
        return min(0.85, 0.4 + 0.5 * share)
    }

    /// One close-up, straight away (for the box on the phone): barcode, then label vs databases.
    static func quickIdentify(_ sighting: Sighting) async -> Candidate? {
        let code = barcode(in: sighting.image)
        if let code, let hit = await lookUpBarcode(code) { return hit }
        var match = await matchInDatabases(label: labelText(sighting.image), spoken: "")
        match?.upc = code
        return match
    }

    /// A barcode on the pack, if one is in view.
    static func barcode(in image: CGImage) -> String? {
        barcodes(in: image).lazy.compactMap(\.code).first
    }

    /// Barcodes in a picture: the product number each carries (nil when it was seen but not
    /// read) and where it is (0–1, origin top-left), product numbers first. Every kind of
    /// barcode is looked for (Vision's default), since Apple's docs don't say which kind a
    /// 12-digit UPC-A comes back as; the number is kept when it's 8 to 14 digits.
    static func barcodes(in image: CGImage) -> [(code: String?, rect: CGRect)] {
        let request = VNDetectBarcodesRequest()
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        var read: [(code: String?, rect: CGRect)] = [], unread: [(code: String?, rect: CGRect)] = []
        for o in request.results ?? [] {
            let b = o.boundingBox
            let rect = CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
            if let payload = o.payloadStringValue {
                // Product numbers only (not QR codes, links or shipping labels).
                if (8 ... 14).contains(payload.count), payload.allSatisfy(\.isNumber) { read.append((payload, rect)) }
            } else if rect.width > 0 {
                unread.append((nil, rect))
            }
        }
        return read + unread
    }

    /// Searches to try, from the biggest print on the label (brand and product line) down.
    static func searchQueries(label: [String]) -> [String] {
        let lines: [[String]] = label.prefix(4).map { line in
            line.split { !$0.isLetter && !$0.isNumber && $0 != "%" }.map(String.init)
                .filter { $0.count >= 2 && $0.contains(where: \.isLetter) }
        }.filter { !$0.isEmpty }
        func query(_ picks: [Int]) -> String? {
            let wordsPicked = picks.filter { $0 < lines.count }.flatMap { lines[$0] }
            guard picks.allSatisfy({ $0 < lines.count }), wordsPicked.count >= 2 else { return nil }
            return wordsPicked.prefix(6).joined(separator: " ")
        }
        var queries: [String] = []
        for picks in [[0, 1, 2], [0, 1], [0, 2], [1, 2], [0], [1]] {
            if let q = query(picks), !queries.contains(where: { $0.caseInsensitiveCompare(q) == .orderedSame }) { queries.append(q) }
        }
        return Array(queries.prefix(5))
    }

    /// INCIDecoder's product search (a free ingredient database; no key).
    static func inciSearch(_ query: String) async -> [Candidate] {
        var components = URLComponents(string: "https://incidecoder.com/search")!
        components.queryItems = [URLQueryItem(name: "query", value: query)]
        guard let url = components.url, let html = await fetch(url) else { return [] }
        var found: [Candidate] = []
        for part in html.components(separatedBy: "<a href=\"/products/").dropFirst().prefix(12) {
            guard let quote = part.firstIndex(of: "\""), let open = part.firstIndex(of: ">"),
                  let close = part[open...].firstIndex(of: "<") else { continue }
            let slug = String(part[..<quote])
            let title = plainText(String(part[part.index(after: open)..<close])).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, slug.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }),
                  !found.contains(where: { $0.name == title }) else { continue }
            found.append(Candidate(name: title, page: URL(string: "https://incidecoder.com/products/\(slug)"), ingredients: nil))
        }
        return found
    }

    /// The ingredient list on an INCIDecoder product page.
    static func inciIngredients(fromHTML html: String) -> String? {
        // Every ingredient-list section on the page (the short one and any longer one); the one
        // with the most ingredients wins, so a list shown shortened isn't taken for the whole.
        var best: [String] = []
        var search = html.startIndex
        while let start = html.range(of: "id=\"showmore-section-ingredlist", range: search ..< html.endIndex) {
            search = start.upperBound
            var section = html[start.upperBound...]
            if let next = section.range(of: "id=\"showmore-section") { section = section[..<next.lowerBound] }
            var names: [String] = []
            for part in section.components(separatedBy: "class=\"ingred-link").dropFirst() {
                guard let open = part.firstIndex(of: ">"), let close = part[open...].firstIndex(of: "<") else { continue }
                let name = plainText(String(part[part.index(after: open)..<close]))
                    .replacingOccurrences(of: "\u{200B}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty, !names.contains(name) { names.append(name) }
            }
            if names.count > best.count { best = names }
        }
        return best.count >= 3 ? best.joined(separator: ", ") : nil
    }

    private static func obfProducts(_ url: URL) async -> [[String: Any]] {
        guard let body = await fetch(url), let data = body.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        if let products = json["products"] as? [[String: Any]] { return products }
        if let product = json["product"] as? [String: Any] { return [product] }
        return []
    }

    private static func obfCandidate(_ item: [String: Any]) -> Candidate? {
        let brand = ((item["brands"] as? String) ?? "").components(separatedBy: ",").first?.trimmingCharacters(in: .whitespaces) ?? ""
        let product = ((item["product_name_en"] as? String) ?? (item["product_name"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
        guard !product.isEmpty else { return nil }
        let name = product.lowercased().hasPrefix(brand.lowercased()) || brand.isEmpty ? product : "\(brand) \(product)"
        let ingredients = ((item["ingredients_text_en"] as? String) ?? (item["ingredients_text"] as? String)).flatMap { $0.count > 20 ? $0 : nil }
        let code = item["code"] as? String
        return Candidate(name: name, page: code.flatMap { URL(string: "https://world.openbeautyfacts.org/product/\($0)") },
                         ingredients: ingredients)
    }

    /// Open Beauty Facts search (free, open database; no key).
    static func obfSearch(_ query: String) async -> [Candidate] {
        var components = URLComponents(string: "https://world.openbeautyfacts.org/cgi/search.pl")!
        components.queryItems = [
            URLQueryItem(name: "search_terms", value: query), URLQueryItem(name: "search_simple", value: "1"),
            URLQueryItem(name: "action", value: "process"), URLQueryItem(name: "json", value: "1"),
            URLQueryItem(name: "page_size", value: "8"),
            URLQueryItem(name: "fields", value: "product_name,product_name_en,brands,ingredients_text,ingredients_text_en,code"),
        ]
        guard let url = components.url else { return [] }
        return await obfProducts(url).compactMap(obfCandidate)
    }

    static func openBeautyFacts(barcode: String) async -> (name: String, ingredients: String?, source: String?)? {
        guard let url = URL(string: "https://world.openbeautyfacts.org/api/v2/product/\(barcode).json"),
              let hit = await obfProducts(url).compactMap(obfCandidate).first else { return nil }
        return (hit.name, hit.ingredients, hit.page?.absoluteString)
    }

    /// How well a database product name fits the label: every word of the name should be
    /// printed on the pack. Nil when it doesn't fit well enough to trust.
    static func fit(_ name: String, label: Set<String>, spoken: Set<String>) -> Double? {
        let nameWords = words(name)
        guard nameWords.count >= 2 else { return nil }
        var matched: [String] = []
        for word in nameWords {
            var hit = label.contains(word)
            if !hit, word.count >= 5 {
                // Allow for the label reader clipping a word.
                for printed in label where printed.count >= 5 {
                    if printed.hasPrefix(word) || word.hasPrefix(printed) { hit = true; break }
                }
            }
            if hit { matched.append(word) }
        }
        let share = Double(matched.count) / Double(nameWords.count)
        guard matched.count >= 2, share >= 0.6 else { return nil }
        return Double(matched.count) * 2 + share + 0.25 * Double(nameWords.intersection(spoken).count)
    }

    /// Reads the label, searches the product databases with it, and keeps the product whose
    /// name is actually printed on the pack. Ingredients come along when the database has them.
    static func matchInDatabases(label: [String], spoken: String) async -> Candidate? {
        let labelWords = words(label.joined(separator: " "))
        guard labelWords.count >= 2 else { return nil }
        let spokenWords = words(spoken)
        var best: (candidate: Candidate, score: Double)?
        for query in searchQueries(label: label) {
            async let inci = inciSearch(query)
            async let obf = obfSearch(query)
            let candidates: [Candidate] = await inci + obf
            for candidate in candidates {
                guard var score = fit(candidate.name, label: labelWords, spoken: spokenWords) else { continue }
                if candidate.ingredients != nil { score += 0.1 }
                if best == nil || score > best!.score { best = (candidate, score) }
            }
            // A name fully on the label from the most specific search is good enough.
            if let found = best, found.score >= 5 { break }
        }
        guard var winner = best?.candidate else { return nil }
        winner.confidence = confidence(winner.name, label: labelWords)
        if winner.ingredients == nil, let page = winner.page, let html = await fetch(page) {
            winner.ingredients = extractIngredients(fromHTML: html)
        }
        return winner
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

    /// Ingredient list for a product: the brand's own site first, then the product databases,
    /// shop pages Google matched to the picture, a web search on each listed site, the open
    /// web and Open Beauty Facts, and last the FDA label on DailyMed (over-the-counter drugs
    /// such as sunscreens only).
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
        // The brand's own site: the most reliable list.
        for page in await brandPages(product, keys: keys).prefix(3) {
            if let found = await tryPage(page) { return found }
        }
        // The free product databases (no keys): the product whose name matches.
        let wanted = words(product)
        async let inci = inciSearch(product)
        async let obf = obfSearch(product)
        let listed: [Candidate] = await inci + obf
        var ranked: [(candidate: Candidate, score: Double)] = []
        for candidate in listed {
            if let score = fit(candidate.name, label: wanted, spoken: []) { ranked.append((candidate, score)) }
        }
        ranked.sort { $0.score > $1.score }
        for (candidate, _) in ranked.prefix(3) {
            if let ingredients = candidate.ingredients {
                return ProductInfo(name: product, ingredients: ingredients, source: candidate.page?.absoluteString)
            }
            if let page = candidate.page, let found = await tryPage(page) { return found }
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
        if let found = await openBeautyFacts(product) { return found }
        return await dailyMed(product)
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
        if let list = inciIngredients(fromHTML: html) { return list }
        let jsonPattern = #""(?:ingredients?|ingredientDesc|ingredientList|ingredients_text)"\s*:\s*"((?:[^"\\]|\\.){40,})""#
        if let regex = try? NSRegularExpression(pattern: jsonPattern, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
           let r = Range(match.range(at: 1), in: html) {
            // The match is the inside of a JSON string: undo all of its escapes (\/ and \u00e9
            // too), not only quotes and line breaks. Anything that isn't valid JSON is read
            // the old way.
            let captured = String(html[r])
            let decoded = (try? JSONSerialization.jsonObject(with: Data(("\"" + captured + "\"").utf8),
                                                             options: [.fragmentsAllowed])) as? String
            let raw = (decoded ?? captured.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\n", with: " "))
                .replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
                .replacingOccurrences(of: "\t", with: " ")
            if let list = bestList(in: plainText(raw)) { return list }
        }
        let text = plainText(html)
        var search = text.startIndex
        while let found = text.range(of: "ingredients", options: .caseInsensitive, range: search ..< text.endIndex) {
            // Everything after the heading (no length limit), so a long list comes in whole.
            if let list = bestList(in: String(text[found.upperBound...])) { return list }
            search = found.upperBound
        }
        return nil
    }

    /// The first run of text that looks like an ingredient list (many commas, short items),
    /// whole: a line is never cut at a full stop inside the list (as in "Tocopherol. May
    /// contain: Mica, ..."), only text before the list on its line is left out.
    static func bestList(in text: String) -> String? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ":-–")))
        for line in cleaned.components(separatedBy: "\n") {
            let items = line.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard items.count >= 6 else { continue }
            // The longest stretch of short items on the line.
            var bestRange = 0..<0, runStart = 0
            for (i, item) in items.enumerated() {
                if item.isEmpty || item.count > 80 {
                    runStart = i + 1
                } else if i + 1 - runStart > bestRange.count {
                    bestRange = runStart ..< i + 1
                }
            }
            guard bestRange.count >= 6 else { continue }
            var list = Array(items[bestRange])
            // Words ahead of the list in its first item ("Ingredients: Water", "... skin. Aqua").
            if let colon = list[0].range(of: ":", options: .backwards) {
                list[0] = String(list[0][colon.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
            if list[0].isEmpty { list.removeFirst() }
            if list.count >= 6 { return list.joined(separator: ", ") }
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
        // Only a product whose own name matches (a search hit can be another product).
        let wanted = photoWords(product)
        for item in products {
            let name = photoWords((item["product_name"] as? String) ?? "")
            guard !wanted.isEmpty, name.intersection(wanted).count >= min(2, wanted.count) else { continue }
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
