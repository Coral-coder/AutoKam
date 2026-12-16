#if os(macOS)
import SwiftUI

/// Keeps the Ideas list fresh while AutoKam is open on the Mac: reads the deal and news feeds
/// every few hours, adds follow-ups from her own takes, and remembers
/// what she saved, filmed or said no to.
@MainActor
final class IdeasStore: ObservableObject {
    @Published private(set) var ideas: [Idea] = []
    @Published private(set) var statuses: [String: IdeaStatus] = [:]
    @Published private(set) var lastChecked: Date?
    @Published private(set) var checking = false
    /// Feeds that failed on the last check, by name.
    @Published private(set) var problems: [String] = []
    /// Ideas found since she last looked at the window.
    @Published private(set) var newCount = 0
    @Published var feeds: [IdeaFeed] { didSet { save() } }
    /// Words that make a deal count as skincare, one per line.
    @Published var words: [String] { didSet { save() } }

    /// How often the feeds are read while the app is open.
    static let checkEvery: TimeInterval = 3 * 3600

    private var feedIdeas: [Idea] = []
    private var seenIDs = Set<String>()
    private var timer: Timer?
    private weak var model: ReceiverModel?

    private struct Saved: Codable {
        var feeds: [IdeaFeed]
        var words: [String]
        var statuses: [String: IdeaStatus]
        var feedIdeas: [Idea]
        var lastChecked: Date?
        var seenIDs: [String]
    }

    private static var fileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = support.appendingPathComponent("AutoKam", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("ideas.json")
    }

    init() {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: Self.fileURL), let saved = try? dec.decode(Saved.self, from: data) {
            feeds = saved.feeds
            words = saved.words
            statuses = saved.statuses
            feedIdeas = saved.feedIdeas
            lastChecked = saved.lastChecked
            seenIDs = Set(saved.seenIDs)
        } else {
            feeds = IdeaFeed.defaults
            words = IdeaWords.skincare
        }
    }

    /// Starts watching: checks now if it's been a while, then every few hours.
    func start(model: ReceiverModel) {
        self.model = model
        rebuild()
        guard timer == nil else { return }
        if (lastChecked.map { Date().timeIntervalSince($0) } ?? .infinity) > IdeasStore.checkEvery - 60 {
            Task { await refresh() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if (self.lastChecked.map { Date().timeIntervalSince($0) } ?? .infinity) >= IdeasStore.checkEvery {
                    await self.refresh()
                } else {
                    self.rebuild()
                }
            }
        }
    }

    /// Asked to check while a check was running (the sources changed): one more follows it.
    private var checkAgain = false

    /// Reads every feed that's on.
    func refresh() async {
        guard !checking else { checkAgain = true; return }
        checking = true
        repeat {
            checkAgain = false
            await readFeeds()
        } while checkAgain
        checking = false
    }

    private func readFeeds() async {
        let now = Date()
        var found: [Idea] = []
        var failed: [String] = []
        for feed in feeds where feed.on {
            var request = URLRequest(url: feed.url, timeoutInterval: 25)
            request.setValue("AutoKam/1.0 (feed reader)", forHTTPHeaderField: "User-Agent")
            request.setValue("application/rss+xml, application/atom+xml, application/xml;q=0.9, */*;q=0.5", forHTTPHeaderField: "Accept")
            if let etag = feed.etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
            if let modified = feed.lastModified { request.setValue(modified, forHTTPHeaderField: "If-Modified-Since") }
            let answer = try? await URLSession.shared.data(for: request)
            // The list can change while a feed is being read (Sources is open): a feed taken
            // off the list or switched off meanwhile gives nothing, and it's found again by
            // its id, not by where it was in the list.
            guard let j = feeds.firstIndex(where: { $0.id == feed.id }), feeds[j].on else { continue }
            guard let (data, response) = answer, let http = response as? HTTPURLResponse else {
                failed.append(feed.name)
                found += feedIdeas.filter { $0.sourceName == feed.name }
                continue
            }
            if http.statusCode == 304 {
                // Unchanged since last time: keep what it gave before.
                found += feedIdeas.filter { $0.sourceName == feed.name }
                continue
            }
            guard http.statusCode < 400 else {
                failed.append(feed.name)
                found += feedIdeas.filter { $0.sourceName == feed.name }
                continue
            }
            feeds[j].etag = http.value(forHTTPHeaderField: "ETag")
            feeds[j].lastModified = http.value(forHTTPHeaderField: "Last-Modified")
            let items = FeedParser.parse(data)
            if items.isEmpty { failed.append(feed.name) }
            found += IdeaMaker.ideas(from: items, feed: feed, words: words.map { $0.lowercased() }, now: now)
        }
        // Keep the date an idea was first found.
        let before = Dictionary(feedIdeas.map { ($0.id, $0.found) }, uniquingKeysWith: { a, _ in a })
        feedIdeas = found.map { idea in
            var idea = idea
            if let first = before[idea.id] { idea.found = first }
            return idea
        }
        problems = failed
        lastChecked = now
        rebuild()
    }

    /// Puts the list together: feeds + follow-ups from her takes, minus what she said no to.
    func rebuild() {
        let now = Date()
        var all = feedIdeas.filter { $0.endsAt.map { $0 > now } ?? true }
        all += IdeaMaker.followUps(from: model?.takes ?? [], now: now)
        var unique: [String: Idea] = [:]
        for idea in all where unique[idea.id] == nil { unique[idea.id] = idea }
        ideas = unique.values
            .filter { statuses[$0.id] != .dismissed }
            .sorted { a, b in
                if a.kBeauty != b.kBeauty { return a.kBeauty }
                if (a.endsAt != nil) != (b.endsAt != nil) { return a.endsAt != nil }
                if let x = a.endsAt, let y = b.endsAt, x != y { return x < y }
                return a.found > b.found
            }
        newCount = ideas.filter { !seenIDs.contains($0.id) }.count
        save()
    }

    /// She opened the window: everything showing counts as seen.
    func markSeen() {
        seenIDs.formUnion(ideas.map(\.id))
        newCount = 0
        save()
    }

    func isNew(_ idea: Idea) -> Bool { !seenIDs.contains(idea.id) }

    func set(_ status: IdeaStatus?, for idea: Idea) {
        statuses[idea.id] = status
        rebuild()
    }

    /// Brings back everything she said "not for me" to.
    func restoreDismissed() {
        statuses = statuses.filter { $0.value != .dismissed }
        rebuild()
    }

    var dismissedCount: Int { statuses.values.filter { $0 == .dismissed }.count }

    private func save() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let saved = Saved(feeds: feeds, words: words, statuses: statuses, feedIdeas: feedIdeas,
                          lastChecked: lastChecked, seenIDs: Array(seenIDs.suffix(2000)))
        if let data = try? enc.encode(saved) { try? data.write(to: Self.fileURL, options: .atomic) }
    }
}
#endif
