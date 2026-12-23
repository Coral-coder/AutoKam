#if os(macOS)
import Foundation
import ImageIO
import CoreGraphics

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

    /// The name is the product's (from the pack or what she typed), not just the file's.
    var nameIsProduct: Bool { found == .barcode || found == .database || found == .typed }

    /// Where the ingredients came from, in a few words.
    var sourceLabel: String? {
        guard let source = ingredientsSource else { return nil }
        if source.contains("dailymed.nlm.nih.gov") { return "FDA label (DailyMed)" }
        return URL(string: source)?.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? source
    }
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
        let label = labelText(image)
        words.formUnion(photoWords(label.joined(separator: " ")))
        let code = barcode(in: image)
        if let code, let hit = await lookUpBarcode(code) {
            return PhotoIdentity(name: hit.name, found: .barcode, ingredients: nonEmpty(hit.ingredients),
                                 source: hit.page?.absoluteString, upc: hit.upc, words: Array(words))
        }
        if let match = await matchInDatabases(label: label, spoken: "") {
            if match.confidence >= 0.9 {
                return PhotoIdentity(name: match.name, found: .database, ingredients: nonEmpty(match.ingredients),
                                     source: match.page?.absoluteString, upc: code, words: Array(words))
            }
            return PhotoIdentity(name: nil, found: .notFound, maybe: match.name, upc: code, words: Array(words))
        }
        return PhotoIdentity(name: nil, found: .notFound, upc: code, words: Array(words))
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
