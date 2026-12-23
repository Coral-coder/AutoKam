#if os(macOS)
import Foundation
import ImageIO
import CoreGraphics
import Vision

/// A product photo she dropped in, held in the session until its take is filmed. It's
/// identified straight away, its ingredients are looked up, and it goes on the take whose
/// product or words match it once that take is on the Mac.
struct HeldPhoto: Codable, Identifiable, Hashable {
    /// How the name came about.
    enum Found: String, Codable {
        /// Still being read.
        case looking
        /// From the barcode on the pack.
        case barcode
        /// From the product databases, with the name printed on the pack.
        case database
        /// Not identified: the name is the file's own name.
        case notFound
        /// She typed it.
        case typed
    }

    var id = UUID()
    var session: String
    /// The copy in the session's Product Photos folder.
    var path: String
    /// The dropped file's own name, without its extension.
    var fileName: String
    /// What it shows as: the product, her label, or the file name.
    var name: String
    var found: Found = .looking
    /// A product the databases suggest but that isn't sure (not all of its name is on the
    /// pack). Never used as the name unless she picks it.
    var maybe: String? = nil
    var upc: String? = nil
    /// Words on the label and in the file name, for matching it to a take.
    var words: [String] = []
    /// nil: not found (or not looked up yet). Never filled in by guess.
    var ingredients: String? = nil
    /// Where the ingredients came from: a web page, or the FDA label on DailyMed.
    var ingredientsSource: String? = nil
    var ingredientsLooking = false
    /// The takes it's on, once it's been matched (or she dropped it on one). Tries of one
    /// segment can share it.
    var takes: [UUID] = []
    /// Takes she took it off: it isn't put back on them by itself.
    var notOn: [UUID] = []
    /// Takes she put it on herself (a checkbox in Photos, or dropped on the take). They stay
    /// whatever is said and whatever its name becomes. nil: none (saved before these existed).
    var byHand: [UUID]? = nil
    /// Takes the app put it on because its name is said there. Checked again each time its
    /// name changes. nil: none (saved before these existed).
    var auto: [UUID]? = nil
    /// A place its name is said: the take, and when the word is said (the caption line's start
    /// for takes heard before word times were kept).
    struct Spot: Codable, Hashable {
        var take: UUID
        var at: Double
    }
    /// Places it pops in (her ask, Dec 23): the one place its name is said, by itself, or the
    /// places she checked when it's said in more than one. Cleared when its name changes.
    var picks: [Spot]? = nil
    /// Places she unchecked: not picked again by themselves.
    var unpicked: [Spot]? = nil
    /// The library picture this one came from (her ask, Dec 23: pictures that carry from video
    /// to video). nil: dropped into this session.
    var libraryID: UUID? = nil
    /// More words that trigger it besides its name (a library picture's keywords). Dropped
    /// when she renames it in this session: then only the new name counts.
    var keywords: [String]? = nil

    /// What she says that makes it pop in: its name, and any keywords.
    var triggers: [String] { [name] + (keywords ?? []) }

    /// A finished card: the ingredients are printed on the picture (and were read off it). It
    /// goes into the video as it is, with no second list beside it. nil: not read yet.
    var isCard: Bool? = nil

    /// The name is the product's (from the pack or what she typed), not just the file's.
    var nameIsProduct: Bool { found == .barcode || found == .database || found == .typed }

    /// Where the ingredients came from, in a few words.
    var sourceLabel: String? {
        guard let source = ingredientsSource else { return nil }
        if source.contains("dailymed.nlm.nih.gov") { return "FDA label (DailyMed)" }
        if source == "the photo" { return "printed on the photo" }
        return URL(string: source)?.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? source
    }
}

/// Her ask (Dec 23): a picture saved once with its keywords, there in every video by itself.
/// It joins a session's photos only once one of its keywords is said in one of its takes.
struct LibraryPicture: Codable, Identifiable, Hashable {
    var id = UUID()
    /// The library's own copy of the picture.
    var path: String
    var name: String
    /// Typed by her; the name is one of them too (see triggers).
    var keywords: [String] = []
    var ingredients: String? = nil
    var ingredientsSource: String? = nil
    var upc: String? = nil
    var isCard: Bool? = nil
    /// Sessions she took it out of: it isn't brought back there by itself.
    var removedFrom: [String] = []

    var triggers: [String] { [name] + keywords.filter { $0 != name } }
}

extension ProductFinder {
    /// What a photo shows, from the photo alone.
    struct PhotoIdentity {
        /// The product, when it's sure (barcode, or its whole name printed on the pack).
        var name: String?
        var found: HeldPhoto.Found
        /// A product it could be, not sure enough to name it.
        var maybe: String?
        var ingredients: String?
        var source: String?
        var upc: String?
        var words: [String]
        /// The photo is a finished card: the ingredients are printed on it (and `ingredients`
        /// holds them, read off the picture). It goes into the video as it is.
        var isCard = false
    }

    /// A line of text read off a picture, with where it is (Vision's box: 0-1, origin bottom left).
    struct ReadLine {
        var text: String
        var box: CGRect
    }

    /// All the text on a picture, small print included (Vision's default skips text under
    /// about a 32nd of the picture's height, which is how a brand name printed small on a
    /// bottle went unread).
    static func allText(_ image: CGImage) -> [ReadLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.004
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { obs in
            guard let c = obs.topCandidates(1).first, c.confidence > 0.3 else { return nil }
            let t = c.string.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.count >= 2 ? ReadLine(text: t, box: obs.boundingBox) : nil
        }
    }

    /// A line that's part of a printed ingredient list: commas between short names.
    private static func isListLine(_ text: String) -> Bool {
        let items = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return items.count >= 2 || (text.hasSuffix(",") && text.count > 3)
    }

    /// A price or size line ("$58/", "1 fl oz", "$65/0.5 fl oz", "30 ml").
    private static func isPriceOrSize(_ text: String) -> Bool {
        let t = text.lowercased()
        return t.contains("$") || t.contains("€") || t.contains("£")
            || t.range(of: #"\b\d+([.,]\d+)?\s*(fl\.?\s*oz|oz|ml|g|mg)\b"#, options: .regularExpression) != nil
    }

    /// The lines of the ingredient list printed on a picture: the lines with commas and every
    /// line inside the area they cover (so the bottle's own small print beside the list isn't
    /// taken into it). Empty when there's no such list.
    static func listBlock(_ lines: [ReadLine]) -> [ReadLine] {
        let listed = lines.filter { isListLine($0.text) }
        guard listed.count >= 2 else { return [] }
        let minX = listed.map(\.box.minX).min()!, maxX = listed.map(\.box.maxX).max()!
        let minY = listed.map(\.box.minY).min()!, maxY = listed.map(\.box.maxY).max()!
        return lines.filter {
            $0.box.midX >= minX && $0.box.midX <= maxX && $0.box.midY >= minY && $0.box.midY <= maxY
                && !isPriceOrSize($0.text)
        }
    }

    /// The ingredient list printed on a picture, whole, in reading order (top to bottom, then
    /// left to right). nil when there's no such list.
    static func printedIngredients(_ lines: [ReadLine]) -> String? {
        let ordered = listBlock(lines).sorted {
            abs($0.box.midY - $1.box.midY) > min($0.box.height, $1.box.height) / 2 ? $0.box.midY > $1.box.midY : $0.box.minX < $1.box.minX
        }
        var text = ""
        for line in ordered.map(\.text) {
            if text.isEmpty { text = line; continue }
            // A word broken across lines ("Poly-" / "sorbate") joins up; otherwise a space.
            if text.hasSuffix("-") && !text.hasSuffix(" -") { text += line } else { text += " " + line }
        }
        let items = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return items.count >= 6 ? items.joined(separator: ", ") : nil
    }

    /// Reads one product photo: the barcode first, then the label text against the product
    /// databases. A database name counts only when (nearly) all of it is printed on the pack;
    /// anything less is only a "maybe", and the file name stays.
    static func identifyPhoto(_ url: URL) async -> PhotoIdentity {
        let fileName = url.deletingPathExtension().lastPathComponent
        var words = photoWords(fileName)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return PhotoIdentity(name: nil, found: .notFound, words: Array(words))
        }
        // Her photos can be finished cards: the product, a price and size, and the whole ingredient
        // list printed in big type. Before, only the 10 tallest lines were read, which on a card
        // are the ingredient list and the price, never the product name printed small on the
        // pack, so the database search looked for ingredients and found nothing.
        let read = allText(image)
        let printed = printedIngredients(read)
        // The product's own words: everything that isn't the ingredient list or a price/size,
        // biggest first.
        let block = Set(listBlock(read).map(\.text))
        let nameLines = read.filter { !block.contains($0.text) && !isListLine($0.text) && !isPriceOrSize($0.text) }
            .sorted { $0.box.height > $1.box.height }.map(\.text)
        let label = Array(nameLines.prefix(12))
        words.formUnion(photoWords(label.joined(separator: " ")))
        var result = PhotoIdentity(name: nil, found: .notFound, words: Array(words))
        result.isCard = printed != nil
        result.ingredients = printed
        if printed != nil { result.source = "the photo" }
        let code = barcode(in: image)
        result.upc = code
        if let code, let hit = await lookUpBarcode(code) {
            result.name = hit.name
            result.found = .barcode
            result.upc = hit.upc ?? code
            if printed == nil { result.ingredients = nonEmpty(hit.ingredients); result.source = hit.page?.absoluteString }
            return result
        }
        if !label.isEmpty, let match = await matchInDatabases(label: label, spoken: "") {
            if match.confidence >= 0.9 {
                result.name = match.name
                result.found = .database
                if printed == nil { result.ingredients = nonEmpty(match.ingredients); result.source = match.page?.absoluteString }
            } else {
                result.maybe = match.name
            }
        }
        return result
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    /// Words that say nothing about which product it is.
    static let commonWords: Set<String> = ["the", "and", "for", "with", "this", "that", "you", "your", "from",
                                            "new", "img", "jpg", "jpeg", "png", "heic", "photo", "image", "copy"]

    /// Words of three letters or more, lowercased, without the common ones.
    static func photoWords(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            .filter { $0.count >= 3 && !commonWords.contains($0) })
    }

    // MARK: Ingredients from the brand and from the FDA

    /// Pages on the brand's own site: a web search for the product's ingredients, keeping only
    /// sites whose name is one of the product name's first two words (or both run together).
    static func brandPages(_ product: String, keys: SearchKeys) async -> [URL] {
        let lead = product.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).prefix(2)
        guard let first = lead.first, first.count >= 3 else { return [] }
        var brands: Set<String> = [first]
        if lead.count == 2 { brands.insert(lead.joined()) }
        let found = await WebSearch.links("\(product) ingredients", site: nil, keys: keys)
        return found.filter { url in
            guard let host = url.host?.lowercased() else { return false }
            // The site's own name: the part before .com / .co.uk and the like.
            let parts = host.split(separator: ".").map(String.init).filter { $0 != "www" && $0 != "shop" && $0 != "us" }
            return parts.contains { brands.contains($0.replacingOccurrences(of: "-", with: "")) }
        }
    }

    /// The ingredients on the product's FDA drug label, from DailyMed (the National Library of
    /// Medicine's copy of labels filed with the FDA). Only over-the-counter drugs such as
    /// sunscreens and acne treatments have one: plain cosmetics aren't in it, and the FDA's
    /// cosmetic product listings aren't public.
    static func dailyMed(_ product: String) async -> ProductInfo? {
        var c = URLComponents(string: "https://dailymed.nlm.nih.gov/dailymed/services/v2/spls.json")!
        c.queryItems = [URLQueryItem(name: "drug_name", value: product), URLQueryItem(name: "name_type", value: "both"),
                        URLQueryItem(name: "pagesize", value: "5")]
        guard let url = c.url, let body = await fetch(url), let data = body.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let labels = json["data"] as? [[String: Any]] else { return nil }
        let wanted = photoWords(product)
        // The label whose title shares the most of the product's name, and at least two words.
        var best: (setid: String, score: Int)?
        for label in labels {
            guard let setid = label["setid"] as? String, let title = label["title"] as? String else { continue }
            let score = photoWords(title).intersection(wanted).count
            if score >= min(2, wanted.count), score > (best?.score ?? 0) { best = (setid, score) }
        }
        guard let setid = best?.setid,
              let xmlURL = URL(string: "https://dailymed.nlm.nih.gov/dailymed/services/v2/spls/\(setid).xml"),
              let xml = await fetch(xmlURL), let list = splIngredients(xml) else { return nil }
        return ProductInfo(name: product, ingredients: list,
                           source: "https://dailymed.nlm.nih.gov/dailymed/lookup.cfm?setid=\(setid)")
    }

    /// The active then inactive ingredients in an FDA label (SPL) document, each once.
    static func splIngredients(_ xml: String) -> String? {
        guard let regex = try? NSRegularExpression(
            pattern: #"<ingredient\s+classCode="([A-Z]+)"[^>]*>.*?<ingredientSubstance>.*?<name>([^<]+)</name>"#,
            options: [.dotMatchesLineSeparators]) else { return nil }
        var active: [String] = []
        var inactive: [String] = []
        for match in regex.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)) {
            guard let kind = Range(match.range(at: 1), in: xml), let name = Range(match.range(at: 2), in: xml) else { continue }
            let text = String(xml[name]).trimmingCharacters(in: .whitespacesAndNewlines).capitalized
            guard !text.isEmpty else { continue }
            if xml[kind] == "IACT" {
                if !inactive.contains(text) { inactive.append(text) }
            } else if !active.contains(text) {
                active.append(text)
            }
        }
        guard !active.isEmpty || !inactive.isEmpty else { return nil }
        var parts: [String] = []
        if !active.isEmpty { parts.append("Active: " + active.joined(separator: ", ")) }
        if !inactive.isEmpty { parts.append("Inactive: " + inactive.joined(separator: ", ")) }
        return parts.joined(separator: ". ")
    }
}
#endif
