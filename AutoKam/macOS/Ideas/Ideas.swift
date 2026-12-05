#if os(macOS)
import SwiftUI

// MARK: - What an idea is

/// The kinds of video idea the Ideas window offers.
enum IdeaKind: String, Codable, CaseIterable, Identifiable {
    case trend, deal, followUp, saleEvent, couponStack, newShop

    var id: String { rawValue }

    var title: String {
        switch self {
        case .trend: return "Trend"
        case .deal: return "Deal"
        case .followUp: return "Follow-up"
        case .saleEvent: return "Sale event"
        case .couponStack: return "Coupon stack"
        case .newShop: return "New shop"
        }
    }

    var color: Color {
        switch self {
        case .trend: return .purple
        case .deal: return .green
        case .followUp: return .blue
        case .saleEvent: return .orange
        case .couponStack: return .pink
        case .newShop: return .teal
        }
    }

    var symbol: String {
        switch self {
        case .trend: return "chart.line.uptrend.xyaxis"
        case .deal: return "tag"
        case .followUp: return "calendar.badge.clock"
        case .saleEvent: return "calendar"
        case .couponStack: return "square.stack.3d.up"
        case .newShop: return "storefront"
        }
    }

    /// What the main button says.
    var action: String {
        switch self {
        case .saleEvent: return "Plan it"
        case .newShop: return "Look into it"
        default: return "Film this"
        }
    }
}

/// Where a deal ships from, as far as AutoKam can tell from the shop's name.
enum ShipNote: String, Codable {
    case fromUS, mayBeImported

    var text: String {
        switch self {
        case .fromUS:
            return "US shop: the price shown is before tax, with no import duty."
        case .mayBeImported:
            return "May ship from overseas. Since Aug 29, 2025 US orders from abroad can owe duty, so check whether the checkout includes duties."
        }
    }
}

/// One video idea.
struct Idea: Identifiable, Codable, Hashable {
    /// Stable across refreshes, so saved / not-for-me sticks.
    var id: String
    var kind: IdeaKind
    var title: String
    /// Why this idea, why now (one or two sentences).
    var why: String
    /// The small grey line under a card (source, dates).
    var meta: String
    var shop: String?
    var price: Double?
    var startsAt: Date?
    var endsAt: Date?
    var ship: ShipNote?
    /// The feed item's own title, shown as it came, with the feed's name.
    var sourceTitle: String?
    var sourceName: String?
    var link: URL?
    /// One line per part; Film this puts these into her notes, one paragraph per part.
    var outline: [String]
    var found: Date
    /// Skincare from Korea (a K-beauty brand or "K-beauty"/"Korean" in the title).
    var kBeauty = false
}

enum IdeaStatus: String, Codable {
    case saved, dismissed, filmed
}

// MARK: - Sources

/// A feed AutoKam reads for ideas. Only feeds a site publishes for reading (RSS / Atom):
/// AutoKam never reads shop pages to watch prices, because Sephora's and Ulta's terms forbid it.
struct IdeaFeed: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case deals, news
        var id: String { rawValue }
        var title: String { self == .deals ? "Deals and coupons" : "Trends and news" }
    }

    var id = UUID()
    var name: String
    var url: URL
    var kind: Kind
    var on = true
    /// For polite re-checks (only download when the feed changed).
    var etag: String? = nil
    var lastModified: String? = nil

    static let defaults: [IdeaFeed] = [
        IdeaFeed(name: "DealNews Health & Beauty", url: URL(string: "https://www.dealnews.com/c756/Health-Beauty/?rss=1")!, kind: .deals),
    ]
}

/// Words that make a feed item count as skincare. Editable in Sources.
enum IdeaWords {
    static let skincare = [
        "skin care", "skincare", "serum", "toner", "essence", "moisturizer", "moisturiser", "cleanser",
        "cleansing", "sunscreen", "sun cream", "spf", "retinol", "retinal", "niacinamide", "hyaluronic",
        "vitamin c", "snail", "cica", "centella", "ampoule", "sheet mask", "face mask", "eye cream",
        "exfoliat", "peptide", "ceramide", "lip mask", "k-beauty", "kbeauty", "korean",
    ]

    /// Korean skincare brands (lowercased); a match marks the idea as K-beauty.
    static let kBeautyBrands = [
        "cosrx", "beauty of joseon", "anua", "round lab", "laneige", "innisfree", "sulwhasoo", "torriden",
        "skin1004", "medicube", "dr. jart", "dr.jart", "klairs", "isntree", "purito", "mixsoon", "numbuzin",
        "etude", "missha", "banila co", "some by mi", "axis-y", "haruharu", "abib", "biodance", "ma:nyo",
        "manyo", "tirtir", "belif", "hanyul", "i'm from", "goodal", "aestura", "illiyoon", "mediheal",
        "dr.melaxin", "dr. melaxin", "d'alba", "heimish", "pyunkang yul", "benton", "by wishtrend",
        "neogen", "holika holika", "tonymoly", "the face shop", "nature republic", "skinfood", "vt cosmetics",
        "rom&nd", "peripera", "clio", "amuse", "hince", "fwee",
    ]

    static let coupon = ["coupon", "promo code", "code ", "% off sitewide", "sitewide", "points",
                         "gift with purchase", "free gift", "gwp", "stack", "bogo", "buy one", "rewards"]

    static let newShop = ["launches in the us", "launch in the us", "now ships to the us", "now shipping to the us",
                          "opens first", "opening its first", "first us store", "us warehouse", "debuts in the us",
                          "arrives in the us", "new online store", "us site", "u.s. store", "u.s. site"]
}

/// Shops known to sell from the US (no import duty on top of the price).
enum ShopShipping {
    private static let us = ["ulta", "sephora", "amazon", "target", "walmart", "nordstrom", "macy", "kohl",
                             "cvs", "walgreens", "costco", "sam's club", "dermstore", "bluemercury", "ipsy", "boxycharm"]
    private static let overseas = ["yesstyle", "stylevana", "olive young global", "oliveyoung global", "jolse",
                                   "gmarket", "coupang", "qoo10", "aliexpress", "temu", "shein", "beautynetkorea"]

    static func note(for shop: String?) -> ShipNote? {
        guard let s = shop?.lowercased() else { return nil }
        if overseas.contains(where: { s.contains($0) }) { return .mayBeImported }
        if us.contains(where: { s.contains($0) }) { return .fromUS }
        return nil
    }
}

// MARK: - Making ideas

enum IdeaMaker {
    static func money(_ v: Double) -> String {
        v == v.rounded() ? String(format: "$%.0f", v) : String(format: "$%.2f", v)
    }

    static func day(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "EEE MMM d"
        return f.string(from: d)
    }

    static func lowercaseMatch(_ text: String, _ words: [String]) -> Bool {
        let t = " " + text.lowercased() + " "
        return words.contains { t.contains($0) }
    }

    /// Feed items → ideas. Deal feeds keep only skincare (by the feed's own category or the
    /// words); news feeds give trends and new shops.
    static func ideas(from items: [FeedItem], feed: IdeaFeed, words: [String], now: Date) -> [Idea] {
        var out: [Idea] = []
        for item in items {
            let text = item.title + " " + (item.category ?? "")
            let kBeauty = lowercaseMatch(item.title, IdeaWords.kBeautyBrands) || lowercaseMatch(item.title, ["k-beauty", "kbeauty", "korean"])
            if let ends = item.expires, ends < now { continue }
            let id = "feed:" + (item.guid ?? item.link?.absoluteString ?? item.title)

            if lowercaseMatch(item.title, IdeaWords.newShop),
               lowercaseMatch(text, words) || lowercaseMatch(item.title, ["beauty", "cosmetic", "olive young"]) {
                out.append(newShop(item: item, feed: feed, id: id, kBeauty: kBeauty, now: now))
                continue
            }

            switch feed.kind {
            case .deals:
                let isSkincare = ["skin care", "skincare"].contains((item.category ?? "").lowercased())
                    || lowercaseMatch(item.title, words) || kBeauty
                guard isSkincare else { continue }
                let coupon = (item.dealType ?? "").lowercased().contains("coupon") || lowercaseMatch(item.title, IdeaWords.coupon)
                out.append(coupon ? couponStack(item: item, feed: feed, id: id, kBeauty: kBeauty, now: now)
                                  : deal(item: item, feed: feed, id: id, kBeauty: kBeauty, now: now))
            case .news:
                out.append(trend(item: item, feed: feed, id: id, kBeauty: kBeauty, now: now))
            }
        }
        return out
    }

    private static func endsText(_ d: Date?) -> String? { d.map { "ends " + day($0) } }

    static func deal(item: FeedItem, feed: IdeaFeed, id: String, kBeauty: Bool, now: Date) -> Idea {
        let shop = item.retailer
        let ship = ShopShipping.note(for: shop)
        var why = shop.map { "On sale at \($0)" } ?? "On sale now"
        if let p = item.price { why += " for \(money(p))" }
        why += "."
        if kBeauty { why += " K-beauty pick, the kind that gets her the most views." }
        let what = shortProductName(item.title)
        let meta = [shop, endsText(item.expires), "via \(feed.name)"].compactMap { $0 }.joined(separator: " · ")
        return Idea(id: id, kind: .deal, title: what, why: why, meta: meta, shop: shop, price: item.price,
                    endsAt: item.expires, ship: ship, sourceTitle: item.title, sourceName: feed.name, link: item.link,
                    outline: [
                        "Hook: \(what) is down to \(item.price.map(money) ?? "a sale price")\(shop.map { " at \($0)" } ?? "") this week",
                        "What it is and who it's for",
                        "Texture test on camera, close-up",
                        "Is it worth it at this price? Compare with what I paid before",
                        "Where to get it\(item.expires.map { ", and the deal ends \(day($0))" } ?? "")",
                    ],
                    found: now, kBeauty: kBeauty)
    }

    static func couponStack(item: FeedItem, feed: IdeaFeed, id: String, kBeauty: Bool, now: Date) -> Idea {
        let shop = item.retailer
        let meta = [shop, endsText(item.expires), "via \(feed.name)"].compactMap { $0 }.joined(separator: " · ")
        return Idea(id: id, kind: .couponStack, title: "Stack it: \(shortProductName(item.title))",
                    why: "A coupon or points offer to stack with what's already on sale. Check the fine print for what combines.",
                    meta: meta, shop: shop, price: item.price, endsAt: item.expires, ship: ShopShipping.note(for: shop),
                    sourceTitle: item.title, sourceName: feed.name, link: item.link,
                    outline: [
                        "Hook: how much skincare can I get for the least money?",
                        "The stack: the coupon, the sale, points and any free gift",
                        "Cart walkthrough: what goes in and why",
                        "Checkout: the total after every coupon",
                        "Haul reveal and what each thing really cost",
                    ],
                    found: now, kBeauty: kBeauty)
    }

    static func trend(item: FeedItem, feed: IdeaFeed, id: String, kBeauty: Bool, now: Date) -> Idea {
        Idea(id: id, kind: .trend, title: item.title,
             why: kBeauty ? "K-beauty in the news this week. K-beauty videos get her the most views."
                          : "In the news this week from \(feed.name).",
             meta: [item.published.map { day($0) }, "via \(feed.name)"].compactMap { $0 }.joined(separator: " · "),
             sourceTitle: item.title, sourceName: feed.name, link: item.link,
             outline: [
                 "Hook: everyone's talking about this, so I tried it",
                 "What it is and where it comes from",
                 "Try it on camera",
                 "First impressions: does it live up to it?",
                 "Who should try it, and what to buy",
             ],
             found: now, kBeauty: kBeauty)
    }

    static func newShop(item: FeedItem, feed: IdeaFeed, id: String, kBeauty: Bool, now: Date) -> Idea {
        Idea(id: id, kind: .newShop, title: item.title,
             why: "A new place to buy. Not checked: read reviews and the return policy before trusting it.",
             meta: [item.published.map { day($0) }, "via \(feed.name)"].compactMap { $0 }.joined(separator: " · "),
             sourceTitle: item.title, sourceName: feed.name, link: item.link,
             outline: [
                 "Hook: a new place to buy K-beauty for less?",
                 "Before ordering: reviews, return policy, where it ships from, whether duties are included",
                 "Price check against Ulta, Sephora and Amazon",
                 "The order: what came, how long it took, what it really cost",
                 "Verdict: would I order again?",
             ],
             found: now, kBeauty: kBeauty)
    }

    /// Deal titles read "Brand Product Name for $12 + free shipping": keep the part before " for $".
    static func shortProductName(_ title: String) -> String {
        for marker in [" for $", " from $", " at $", ": "] {
            if let r = title.range(of: marker), r.lowerBound > title.startIndex {
                let head = String(title[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                if head.count >= 6 { return head }
            }
        }
        return title
    }

    // MARK: Follow-ups from her own takes

    /// Products she showed in her takes, as "1 month / 3 months / 6 months with…" ideas.
    static func followUps(from takes: [ReceivedTake], now: Date) -> [Idea] {
        var first: [String: (name: String, at: Date, session: String)] = [:]
        for take in takes {
            guard let name = take.product?.name.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { continue }
            let key = name.lowercased()
            if let seen = first[key], seen.at <= take.info.createdAt { continue }
            first[key] = (name, take.info.createdAt, take.info.session)
        }
        let steps: [(days: Double, label: String)] = [(170, "6 months"), (80, "3 months"), (28, "1 month")]
        var out: [Idea] = []
        for (key, seen) in first {
            let days = now.timeIntervalSince(seen.at) / 86_400
            guard let step = steps.first(where: { days >= $0.days }), days < 400 else { continue }
            let when = DateFormatter.localizedString(from: seen.at, dateStyle: .medium, timeStyle: .none)
            let kBeauty = lowercaseMatch(seen.name, IdeaWords.kBeautyBrands)
            out.append(Idea(
                id: "follow:\(key):\(step.label)", kind: .followUp, title: "\(step.label) with \(seen.name)",
                why: "She showed this on \(when). A long-term update is due.",
                meta: "From her takes · \(seen.session)", sourceName: "Her takes",
                outline: [
                    "Hook: I've used \(seen.name) for \(step.label). Here's what changed",
                    "Recap: what I said about it on \(when)",
                    "Close-ups now",
                    "Would I buy it again, and what does it cost now?",
                    "Verdict",
                ],
                found: now, kBeauty: kBeauty))
        }
        return out
    }

    // MARK: Sale calendar

    struct SaleEvent {
        var id: String
        var name: String
        var shop: String
        /// Months it usually starts in (1–12).
        var months: [Int]
        var about: String
        var source: String
    }

    /// Big sales she can plan videos around. Only events whose timing the shops or the press
    /// state; exact dates come out shortly before each one.
    static let saleEvents: [SaleEvent] = [
        SaleEvent(id: "ulta21", name: "21+ Days of Beauty", shop: "Ulta", months: [3, 9],
                  about: "Ulta's twice-a-year sale, about three weeks, with new deals every day.",
                  source: "Ulta: \"twice a year, in March and September\""),
        SaleEvent(id: "sephoraSavings", name: "Sephora Savings Event", shop: "Sephora", months: [4, 10],
                  about: "Beauty Insider tiers get 10–20% off (Rouge 20, VIB 15, Insider 10). Sale discounts usually don't combine with other codes.",
                  source: "NBC Select: Apr 10–20 and Oct 30–Nov 9 in 2026"),
    ]

    /// Sale events starting within the next 45 days, or running this month.
    static func saleIdeas(now: Date) -> [Idea] {
        let cal = Calendar.current
        var out: [Idea] = []
        for event in saleEvents {
            for month in event.months {
                let year = cal.component(.year, from: now)
                for y in [year, year + 1] {
                    guard let start = cal.date(from: DateComponents(year: y, month: month, day: 1)),
                          let monthEnd = cal.date(byAdding: .month, value: 1, to: start) else { continue }
                    let lead = start.timeIntervalSince(now) / 86_400
                    guard (lead <= 45 && lead > -1) || (now >= start && now < monthEnd) else { continue }
                    let monthName = DateFormatter().monthSymbols[month - 1]
                    let running = now >= start
                    out.append(Idea(
                        id: "sale:\(event.id):\(y)-\(month)", kind: .saleEvent,
                        title: "\(event.name) \(running ? "is this month" : "is coming in \(monthName)")",
                        why: event.about + " Plan a 'what I'm buying' video for the first days.",
                        meta: "\(event.shop) · \(monthName) \(y), exact dates not checked · \(event.source)",
                        shop: event.shop, startsAt: start, ship: ShopShipping.note(for: event.shop), sourceName: event.source,
                        outline: [
                            "Hook: \(event.name) is \(running ? "on" : "coming"), here's my plan",
                            "What's worth buying, skincare first",
                            "K-beauty picks",
                            "How to stack it: points, free gifts, and what combines",
                            "My cart and the total",
                        ],
                        found: now))
                }
            }
        }
        return out
    }
}

// MARK: - Reading feeds (RSS 2.0 and Atom)

struct FeedItem {
    var title = ""
    var link: URL?
    var guid: String?
    var published: Date?
    var category: String?
    var retailer: String?
    var price: Double?
    var expires: Date?
    var dealType: String?
}

final class FeedParser: NSObject, XMLParserDelegate {
    private var items: [FeedItem] = []
    private var current: FeedItem?
    private var text = ""
    private var priceIsUSD = true

    static func parse(_ data: Data) -> [FeedItem] {
        let p = FeedParser()
        let parser = XMLParser(data: data)
        parser.delegate = p
        parser.shouldProcessNamespaces = false
        parser.parse()
        return p.items
    }

    private static let rfc822: [DateFormatter] = ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss Z", "dd MMM yyyy HH:mm:ss Z"].map {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = $0
        return f
    }

    private static func date(_ s: String) -> Date? {
        let iso = ISO8601DateFormatter()
        if let d = iso.date(from: s) { return d }
        for f in rfc822 { if let d = f.date(from: s) { return d } }
        return nil
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        if name == "item" || name == "entry" { current = FeedItem() }
        if current != nil, name == "link", let href = attributes["href"],
           attributes["rel"] == nil || attributes["rel"] == "alternate" {
            current?.link = URL(string: href)
        }
        if name == "dealnews:price" { priceIsUSD = (attributes["currency"] ?? "USD") == "USD" }
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        text += String(data: CDATABlock, encoding: .utf8) ?? ""
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard current != nil else { return }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "item", "entry":
            if let item = current, !item.title.isEmpty { items.append(item) }
            current = nil
        case "title": current?.title = value
        case "link": if !value.isEmpty, current?.link == nil { current?.link = URL(string: value) }
        case "guid", "id": current?.guid = value
        case "pubDate", "published", "updated", "dc:date": if current?.published == nil { current?.published = Self.date(value) }
        case "category", "dealnews:category": if !value.isEmpty { current?.category = value }
        case "dealnews:retailer": if !value.isEmpty { current?.retailer = value }
        case "dealnews:price": if priceIsUSD, let v = Double(value), v > 0 { current?.price = v }
        case "dealnews:expires": current?.expires = Self.date(value)
        case "dealnews:dealType": current?.dealType = value
        default: break
        }
        text = ""
    }
}
#endif
