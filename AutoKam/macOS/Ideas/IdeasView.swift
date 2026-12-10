#if os(macOS)
import SwiftUI

/// Toolbar button that opens the Ideas window, with how many ideas are new.
struct IdeasButton: View {
    @ObservedObject var store: IdeasStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button { openWindow(id: "ideas") } label: {
            Label(store.newCount > 0 ? "Project Halcyon (\(store.newCount) new)" : "Project Halcyon", systemImage: "lightbulb")
        }
        .help("Project Halcyon, video ideas: K-beauty trends, skincare deals, coupon stacks and follow-ups")
    }
}

struct IdeasMenuItem: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Project Halcyon") { openWindow(id: "ideas") }
            .keyboardShortcut("i", modifiers: [.command, .shift])
    }
}

/// The shops' own sale and offers pages, opened in her browser (AutoKam doesn't read them).
enum ShopDealPages {
    static let all: [(title: String, url: URL)] = [
        ("Sephora: on sale", URL(string: "https://www.sephora.com/sale")!),
        ("Sephora: offers and codes", URL(string: "https://www.sephora.com/beauty/beauty-offers")!),
        ("Ulta: on sale", URL(string: "https://www.ulta.com/promotion/sale")!),
        ("Ulta: current offers and coupons", URL(string: "https://www.ulta.com/promotion/all")!),
    ]
}

/// The Ideas window: pick a video idea, and its outline goes into her filming notes.
struct IdeasView: View {
    @ObservedObject var store: IdeasStore
    @ObservedObject var model: ReceiverModel
    @State private var filter: IdeaKind?
    @State private var savedOnly = false
    @State private var selectedID: String?
    @State private var showSources = false
    @State private var newAtOpen = Set<String>()
    @State private var confirmFilm: Idea?
    @State private var filmedNote: String?

    private var shown: [Idea] {
        store.ideas.filter { idea in
            (filter == nil || idea.kind == filter) && (!savedOnly || store.statuses[idea.id] == .saved)
        }
    }

    private var selected: Idea? {
        shown.first { $0.id == selectedID } ?? shown.first
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HSplitView {
                list.frame(minWidth: 520)
                Group {
                    if let idea = selected { detail(idea) } else { emptyDetail }
                }
                .frame(minWidth: 320, idealWidth: 380, maxWidth: 460)
            }
        }
        .frame(minWidth: 900, minHeight: 560)
        .onAppear {
            store.start(model: model)
            newAtOpen = Set(store.ideas.filter(store.isNew).map(\.id))
            store.markSeen()
        }
        .sheet(isPresented: $showSources) { IdeaSourcesView(store: store) }
        .confirmationDialog("Your notes already have text", isPresented: Binding(get: { confirmFilm != nil }, set: { if !$0 { confirmFilm = nil } }),
                            presenting: confirmFilm) { idea in
            Button("Replace the notes") { film(idea, replace: true) }
            Button("Add after what's there") { film(idea, replace: false) }
            Button("Cancel", role: .cancel) { confirmFilm = nil }
        } message: { _ in
            Text("Each part of the outline becomes one paragraph, so the phone shows it as one part.")
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Project Halcyon").font(.title2.weight(.semibold))
                Text("K-beauty, skincare deals, coupon stacks, follow-ups").foregroundStyle(.secondary)
                Spacer()
                if store.checking {
                    ProgressView().controlSize(.small)
                    Text("Checking…").foregroundStyle(.secondary)
                } else if let last = store.lastChecked {
                    Text("Checked \(last, style: .relative) ago").foregroundStyle(.secondary)
                }
                Button { Task { await store.refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .disabled(store.checking)
                Menu {
                    ForEach(ShopDealPages.all, id: \.title) { page in
                        Link(page.title, destination: page.url)
                    }
                } label: {
                    Label("Shop deals", systemImage: "tag")
                }
                .fixedSize()
                .help("Opens the shop's own sale page in your browser")
                Button("Sources…") { showSources = true }
            }
            HStack(spacing: 6) {
                chip("All", color: nil, on: filter == nil && !savedOnly) { filter = nil; savedOnly = false }
                ForEach(IdeaKind.allCases) { kind in
                    chip(kind.title, color: kind.color, on: filter == kind) { filter = kind; savedOnly = false }
                }
                chip("Saved", color: nil, on: savedOnly) { savedOnly = true; filter = nil }
                Spacer()
            }
            if !store.problems.isEmpty {
                Text("Couldn't read: \(store.problems.joined(separator: ", ")). Showing what it had last time.")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private func chip(_ title: String, color: Color?, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let color { Circle().fill(color).frame(width: 7, height: 7) }
                Text(title)
            }
            .font(.callout.weight(.medium))
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(Capsule().fill(on ? Color.primary : Color.secondary.opacity(0.12)))
            .foregroundStyle(on ? Color(nsColor: .windowBackgroundColor) : Color.primary)
        }
        .buttonStyle(.plain)
    }

    // MARK: Cards

    private var list: some View {
        ScrollView {
            if shown.isEmpty {
                emptyList.padding(40)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260, maximum: 420), spacing: 12)], spacing: 12) {
                    ForEach(shown) { idea in
                        card(idea)
                            .onTapGesture { selectedID = idea.id }
                    }
                }
                .padding(16)
            }
        }
    }

    private func card(_ idea: Idea) -> some View {
        let isSelected = idea.id == selected?.id
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                badge(idea.kind)
                if idea.kBeauty { smallTag("K-beauty", .purple) }
                if newAtOpen.contains(idea.id) { smallTag("New", .red) }
                if let status = store.statuses[idea.id], status != .dismissed {
                    smallTag(status == .saved ? "Saved" : "Filmed", .secondary)
                }
                Spacer()
                if let price = idea.price {
                    Text(IdeaMaker.money(price)).font(.headline).foregroundStyle(.green)
                }
            }
            Text(idea.title).font(.headline).lineLimit(2)
            Text(idea.why).font(.callout).foregroundStyle(.secondary).lineLimit(3)
            Spacer(minLength: 0)
            HStack {
                Text(idea.meta).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                Spacer()
                Button(idea.kind.action) { startFilm(idea) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(14)
        .frame(minHeight: 150, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12)
            .strokeBorder(isSelected ? Color.accentColor : Color.secondary.opacity(0.2), lineWidth: isSelected ? 2 : 1))
        .contentShape(Rectangle())
    }

    private func badge(_ kind: IdeaKind) -> some View {
        Label(kind.title, systemImage: kind.symbol)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(kind.color.opacity(0.16)))
            .foregroundStyle(kind.color)
    }

    private func smallTag(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
            .foregroundStyle(color)
    }

    private var emptyList: some View {
        VStack(spacing: 10) {
            Image(systemName: "lightbulb").font(.largeTitle).foregroundStyle(.secondary)
            if savedOnly {
                Text("Nothing saved yet. Save for later puts an idea here.")
            } else if filter == .trend || filter == .newShop {
                Text("Trends and new shops come from news feeds. Add a K-beauty news feed or a YouTube channel's feed in Sources.")
                    .multilineTextAlignment(.center)
                Button("Sources…") { showSources = true }
            } else if filter == .saleEvent || filter == .deal || filter == .couponStack {
                Text("Nothing in the feeds right now. These only come from live feeds, never sample data.")
                    .multilineTextAlignment(.center)
            } else if filter == .followUp {
                Text("Follow-ups appear a month, three months and six months after a product shows up in your takes.")
                    .multilineTextAlignment(.center)
            } else {
                Text(store.checking ? "Checking the feeds…" : "No ideas right now. Refresh, or add feeds in Sources.")
            }
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
    }

    // MARK: Detail

    private var emptyDetail: some View {
        Text("Pick an idea to see its outline.").foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func detail(_ idea: Idea) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    badge(idea.kind)
                    Text(idea.title).font(.title2.weight(.bold)).fixedSize(horizontal: false, vertical: true)
                    Text(idea.meta).font(.callout).foregroundStyle(.secondary)
                    if let ship = idea.ship {
                        Text(ship.text).font(.callout.weight(.medium))
                            .foregroundStyle(ship == .fromUS ? Color.green : Color.orange)
                    }
                    Text(idea.why).fixedSize(horizontal: false, vertical: true)

                    Text("VIDEO OUTLINE").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 6)
                    ForEach(Array(idea.outline.enumerated()), id: \.offset) { i, line in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("\(i + 1)").font(.caption.weight(.semibold))
                                .frame(width: 20, height: 20)
                                .background(Circle().fill(Color.secondary.opacity(0.14)))
                            Text(line).fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    if idea.sourceTitle != nil || idea.link != nil {
                        Text("SOURCE").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 6)
                        if let title = idea.sourceTitle {
                            Text("\u{201C}\(title)\u{201D}").font(.callout).foregroundStyle(.secondary)
                        }
                        if let link = idea.link {
                            Link(destination: link) {
                                Label("Open on \(idea.sourceName ?? link.host ?? "the web")", systemImage: "arrow.up.right.square")
                            }
                        }
                    } else if let source = idea.sourceName {
                        Text("SOURCE").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 6)
                        Text(source).font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            VStack(spacing: 8) {
                if let note = filmedNote {
                    Text(note).font(.callout).foregroundStyle(.green).frame(maxWidth: .infinity, alignment: .leading)
                }
                Button { startFilm(idea) } label: {
                    Text("\(idea.kind.action): put the outline in your notes").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                HStack {
                    let saved = store.statuses[idea.id] == .saved
                    Button { store.set(saved ? nil : .saved, for: idea) } label: {
                        Text(saved ? "Saved" : "Save for later").frame(maxWidth: .infinity)
                    }
                    Button { store.set(.dismissed, for: idea); selectedID = nil } label: {
                        Text("Not for me").frame(maxWidth: .infinity)
                    }
                }
                .controlSize(.large)
            }
            .padding(16)
        }
    }

    // MARK: Film this

    private func startFilm(_ idea: Idea) {
        selectedID = idea.id
        if model.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            film(idea, replace: true)
        } else {
            confirmFilm = idea
        }
    }

    private func film(_ idea: Idea, replace: Bool) {
        let outline = idea.outline.joined(separator: "\n\n")
        model.notes = replace ? outline : model.notes.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" + outline
        store.set(.filmed, for: idea)
        confirmFilm = nil
        filmedNote = "In your notes: \(idea.outline.count) parts. The phone shows them while you film."
    }
}

/// Which feeds the Ideas window reads, and the words that make a deal count as skincare.
struct IdeaSourcesView: View {
    @ObservedObject var store: IdeasStore
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var newURL = ""
    @State private var newKind: IdeaFeed.Kind = .news
    @State private var wordsText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Idea sources").font(.title3.weight(.semibold))
            Text("AutoKam reads feeds that sites publish for reading, about every \(Int(IdeasStore.checkEvery / 3600)) hours while it's open. It doesn't read Ulta's or Sephora's own pages to watch prices: both sites' terms forbid automated collection of their prices. Their affiliate programs (Sephora through Rakuten, Ulta through Impact or its UB Creates creator program) are the allowed way to get their deals, and can be added here once you've joined one.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            List {
                ForEach($store.feeds) { $feed in
                    HStack {
                        Toggle("", isOn: $feed.on).labelsHidden()
                        VStack(alignment: .leading) {
                            Text(feed.name)
                            Text(feed.url.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Picker("", selection: $feed.kind) {
                            ForEach(IdeaFeed.Kind.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden().frame(width: 170)
                    }
                }
                .onDelete { store.feeds.remove(atOffsets: $0) }
            }
            .frame(minHeight: 140)

            GroupBox("Add a feed") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        TextField("Name", text: $newName).frame(width: 180)
                        TextField("Feed address (RSS or Atom)", text: $newURL)
                    }
                    HStack {
                        Picker("Kind", selection: $newKind) {
                            ForEach(IdeaFeed.Kind.allCases) { Text($0.title).tag($0) }
                        }
                        .frame(width: 260)
                        Spacer()
                        Button("Add") {
                            guard let url = URL(string: newURL.trimmingCharacters(in: .whitespaces)),
                                  url.scheme == "https" || url.scheme == "http" else { return }
                            store.feeds.append(IdeaFeed(name: newName.isEmpty ? (url.host ?? "Feed") : newName, url: url, kind: newKind))
                            newName = ""; newURL = ""
                        }
                        .disabled(URL(string: newURL)?.host == nil)
                    }
                    Text("A YouTube channel's feed is youtube.com/feeds/videos.xml?channel_id= and the channel's ID.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(4)
            }

            GroupBox("Words that make a deal count as skincare (one per line)") {
                TextEditor(text: $wordsText).font(.callout).frame(height: 90)
            }

            HStack {
                if store.dismissedCount > 0 {
                    Button("Bring back \(store.dismissedCount) \"not for me\" ideas") { store.restoreDismissed() }
                }
                Spacer()
                Button("Done") {
                    let words = wordsText.split(whereSeparator: \.isNewline)
                        .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
                    if !words.isEmpty { store.words = words }
                    dismiss()
                    Task { await store.refresh() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 640, height: 640)
        .onAppear { wordsText = store.words.joined(separator: "\n") }
    }
}
#endif
