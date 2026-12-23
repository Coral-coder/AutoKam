#if os(macOS)
import SwiftUI

/// Which help page to show (shared, so links anywhere can open a page).
final class HelpState: ObservableObject {
    static let shared = HelpState()
    @Published var selected: String? = "start"
}

/// Opens the Help window, optionally at a page.
struct HelpLink: View {
    var topic: String?
    var title: String
    var icon: String = "questionmark.circle"
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button {
            if let topic { HelpState.shared.selected = topic }
            openWindow(id: "help")
        } label: {
            Label(title, systemImage: icon)
        }
        .help("Open AutoKam Help")
    }
}

struct HelpMenuItem: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("AutoKam Help") { openWindow(id: "help") }
            .keyboardShortcut("?", modifiers: .command)
        Button("Tour of the Main Screen") { LayoutTour.shared.start() }
    }
}

struct HelpView: View {
    @ObservedObject private var state = HelpState.shared
    @State private var query = ""

    private var topics: [HelpTopic] {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return Help.topics }
        let words = q.split(separator: " ").map(String.init)
        return Help.topics.filter { topic in words.allSatisfy { topic.searchableText.contains($0) } }
    }

    var body: some View {
        NavigationSplitView {
            List(topics, selection: $state.selected) { topic in
                Label(topic.title, systemImage: topic.symbol).tag(topic.id as String?)
            }
            .searchable(text: $query, placement: .sidebar, prompt: "Search help")
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } detail: {
            if let topic = Help.topics.first(where: { $0.id == state.selected }) ?? topics.first {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Label(topic.title, systemImage: topic.symbol)
                            .font(.largeTitle.weight(.bold))
                        ForEach(Step.forTopic(topic.id)) { StepAnimationView(step: $0).frame(maxWidth: 480) }
                        ForEach(Array(topic.sections.enumerated()), id: \.offset) { _, section in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(section.heading).font(.title3.weight(.semibold))
                                Text(highlighted(section.body))
                                    .font(.body)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(28)
                    .frame(maxWidth: 720, alignment: .leading)
                }
            } else {
                Text("No help matches “\(query)”.").foregroundStyle(.secondary)
            }
        }
    }

    /// Markdown body with the search words marked.
    private func highlighted(_ body: String) -> AttributedString {
        var text = (try? AttributedString(markdown: body, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(body)
        let words = query.lowercased().split(separator: " ").map(String.init).filter { $0.count >= 2 }
        let plain = String(text.characters).lowercased()
        for word in words {
            var search = plain.startIndex
            while let r = plain.range(of: word, range: search ..< plain.endIndex) {
                let start = plain.distance(from: plain.startIndex, to: r.lowerBound)
                let lower = text.characters.index(text.characters.startIndex, offsetBy: start)
                let upper = text.characters.index(lower, offsetBy: word.count)
                text[lower ..< upper].backgroundColor = .yellow.opacity(0.45)
                search = r.upperBound
            }
        }
        return text
    }
}

enum Help {
    /// The manual first, then pages only the Mac needs.
    static let topics: [HelpTopic] = Manual.topics + [
        HelpTopic(id: "macfinalcut", title: "More about Final Cut (Mac)", symbol: "gearshape.2", sections: [
            ("Copying into the library", "With **Copy takes into the library** on, Final Cut keeps its own copy of each take, and AutoKam offers to delete its copy once the project is in the library."),
            ("Importing as you go", "**Also import each take as it arrives** and **Also rebuild the rough cut whenever a take is kept** are off by default, because Final Cut asks to confirm every time. **Send rough cut to Final Cut** first shows which photos are on which takes and anything to fix, then brings everything in with one confirm. These switches are in **Settings → Final Cut**."),
            ("Captions engine", "Takes are transcribed on this Mac. **Whisper large-v3 turbo** is the default (about 1.6 GB, downloaded once the first time, then works offline); Apple's built-in recognizer is the alternative and the automatic fallback. Turn captions off with **Caption every take on this Mac** in **Settings → Captions**."),
            ("HDR takes", "Takes filmed with **HDR** on arrive tagged as Rec. 2020 HLG, and the rough cut project is made as **Wide Gamut HDR \u{2013} Rec. 2020 HLG**. The library itself must be set to Wide Gamut HDR once (select the library, then **Modify** in the inspector); in a Standard library HDR takes look blown out. On a normal monitor turn on **Show HDR as Tone Mapped** in the viewer's View menu."),
            ("Searching", "The search field above the take list finds takes by **what was said**, the **product**, the take name or the session. Use **Everything** to search all sessions."),
        ]),
        HelpTopic(id: "ingredients", title: "Products, ingredients & photos (Mac)", symbol: "drop.fill", sections: [
            ("When it looks", "Only when you present a product: saying something like \"new product…\", \"I've got this…\", \"check this out\", \"I've been using…\", or holding it up so the phone focuses on it. Once the take arrives, the Mac takes a frame from the file a second after that moment. Takes without a product stay blank — nothing is made up."),
            ("How it identifies it", "On its own, with no keys or accounts. It reads the label in that frame (and a barcode if one shows), searches the free product databases INCIDecoder and Open Beauty Facts with the biggest print on the pack, and keeps the product whose name is actually printed on the label. What you say only breaks ties, because speech recognition often mishears brand names. Hold the label toward the camera for a second or two."),
            ("Barcodes (UPC)", "If the barcode shows in that frame, AutoKam reads it and looks the number up: Open Beauty Facts first (which has ingredients), then UPCitemdb and Open Products Facts for the name, with the ingredients found by that name. A barcode match is treated as certain. You can also type the number under the barcode into **Edit\u{2026}** on a take and press **Look up UPC**. The UPC is kept with the product."),
            ("Optional: Google image search", "Not needed. For packs with little readable text you can add a Google Cloud key in **Settings → Ingredients** (enable **Cloud Vision API** and **Custom Search API**; search engine ID from programmablesearchengine.google.com). Those frames are then sent to Google."),
            ("Ingredients", "They usually come straight from the database that identified the product. Otherwise it tries the brand's own website first, then the product databases, each site in the **Ingredients** list in order (Sephora, Ulta, YesStyle, INCIDecoder, Skinsort to start — add any supplier), the whole web and Open Beauty Facts, and last the FDA drug label on DailyMed (only for over-the-counter products such as sunscreens). A list that isn't found stays empty. The ingredients show as a list beside the product photo, at the same time: the photo on the left, the list on the right, together in the box set in **Settings → Final Cut** (the left third to start; move or scale it there). The whole list always goes in; a long one gets smaller text to fit."),
            ("Fixing a take", "Each take shows the product it found. **Edit…** to correct the name or ingredients, or search again under a name you type."),
            ("Product photos", "Drop your photos on the take list any time, before filming too, or drop one on a take. **Photos** shows them: what each one was identified as, its ingredients and where they came from, and its take. Change a name there if it's wrong or wasn't found. Each photo goes on the take whose product or words clearly match once that take is here; when it isn't clear, it waits, and you can drag it onto the take. In the rough cut the whole photo, as the original file, shows in its box when the product is mentioned, with its ingredients beside it in theirs. Move or scale the pair in **Settings → Final Cut**."),
            ("Photos in HDR", "Photos are standard (SDR) pictures. When your takes are HDR, AutoKam sets Final Cut's **Color Conform** on each photo (**Manual**, **SDR to 75% HDR (HLG)**), so Final Cut converts it to HDR and you don't have to do it by hand. Pick 75%, 100% or **Leave as they are** in **Settings → Final Cut**; you can still change it on any photo in Final Cut's Video inspector. It needs Final Cut Pro 10.7 or later, and a photo that is already HDR is left alone."),
            ("Photos after the rough cut", "Photos you drop in after sending the rough cut show an **Import photos** button under it. It puts only those photos into the session's event in Final Cut, with the same HDR setting, and changes nothing else."),
        ]),
        HelpTopic(id: "space", title: "Freeing space & deleting projects", symbol: "externaldrive", sections: [
            ("Projects", "Click **Projects** in the toolbar to see every session folder, how much space it uses and whether Final Cut has its own copy. The trash button deletes the entire project from this Mac after a warning — it can't be undone."),
            ("Delete after import", "With **Copy takes into the library** on (**Settings → Final Cut**), Final Cut copies each take into your library when it imports. Once a whole project is in the library and the shoot is over (a rough cut was sent, or you started a new session), AutoKam asks whether to delete its own copy."),
            ("Your Final Cut library is never touched", "AutoKam only reads the library to check its copies. It never deletes or changes anything in a Final Cut library, and refuses to delete a folder that holds one."),
            ("Takes imported earlier", "Takes imported before copying was on are used by Final Cut straight from the AutoKam folder. Projects shows these in orange; deleting them makes those clips show as missing in Final Cut. In Final Cut you can use **File → Consolidate Event Media** to copy them into the library first."),
        ]),
        HelpTopic(id: "mactrouble", title: "More troubleshooting (Mac)", symbol: "wrench.and.screwdriver", sections: [
            ("The phone doesn't find this Mac", "Keep AutoKam open on the Mac. Both need Wi‑Fi on; the same network is fastest. On the Mac, allow AutoKam in **System Settings → Privacy & Security → Local Network**."),
            ("Final Cut asks which library", "Choose the library in **Settings → Final Cut** (**Choose Library…**). If you moved or renamed the library, choose it again."),
            ("No captions", "Allow AutoKam in **System Settings → Privacy & Security → Speech Recognition**. The first Whisper download needs internet."),
            ("A take has no sound", "The take shows \"No sound in this take\". Check the mic on the phone — the mic chip and meter on the phone screen show what it hears."),
            ("Transfers are slow", "Put the phone and Mac on the same Wi‑Fi (5 GHz / Wi‑Fi 6). 4K 60 at High makes big files; Quality → Standard on the phone makes them about a third smaller."),
            ("Ingredients not found", "Some shop sites block automated visits. Add other supplier domains to the list, or use **Edit…** to type the product name and search again."),
        ]),
    ]
}
#endif
