#if os(macOS)
import SwiftUI

/// One help page.
struct HelpTopic: Identifiable, Hashable {
    var id: String
    var title: String
    var symbol: String
    var sections: [(heading: String, body: String)]

    static func == (a: HelpTopic, b: HelpTopic) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var searchableText: String {
        ([title] + sections.flatMap { [$0.heading, $0.body] }).joined(separator: " ").lowercased()
    }
}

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
    static let topics: [HelpTopic] = [
        HelpTopic(id: "start", title: "Getting started", symbol: "sparkles", sections: [
            ("The idea", "The iPhone is the camera; this Mac is the receiver. Every take is recorded on the phone and lands here the moment it stops, saved into a folder, captioned, and imported into Final Cut — no AirDrop, no dragging files."),
            ("Set up once", "1. Install **TestFlight** on the iPhone and on this Mac, and install AutoKam from it on both. Turn on **Automatic Updates** in TestFlight.\n2. Open AutoKam on this Mac and leave it open while filming.\n3. Open AutoKam on the iPhone — it finds this Mac by itself (same Wi‑Fi is fastest). The dot at the top of the phone turns green.\n4. In the **Final Cut Pro** box here, press **Choose Library…** and pick your library.\n5. Allow **Speech Recognition** if asked (for captions)."),
            ("Each session", "Press **New Session** (top right) to start a fresh folder and a fresh event in Final Cut. Everything you film goes into that session until you start another."),
        ]),
        HelpTopic(id: "recording", title: "Recording with gestures", symbol: "hand.raised.fill", sections: [
            ("The gesture box", "A box sits in a corner of the phone's camera screen. Make a gesture with one hand **inside the box** and hold it for one second; a double beep says it registered. Hands anywhere else are ignored. Drag the box to move it, drag its round handle to resize it."),
            ("The gestures", "✋ **Open hand** — start recording; while recording: goofed, redo this segment.\n✊ **Fist** — cut: keep this take and count in the next segment.\n👍 **Thumbs up** — keep this take and stop.\n✌️ **Peace sign** — stop without keeping."),
            ("Segments and takes", "A video is built from segments; each segment can take several tries. Files are named like **Seg 02 - Take 03**. Kept takes (✊ and 👍) are copied to **Good Takes** with the gesture trimmed off."),
            ("Tuning", "Everything is adjustable on the phone in **Settings**: hold time, which gestures are on, count-in length, beeps, and fine tuning. If a gesture won't register, turn on **Settings → Gestures → Show what it sees**."),
        ]),
        HelpTopic(id: "finalcut", title: "Final Cut Pro", symbol: "film", sections: [
            ("What happens automatically", "• Every take is imported into your chosen library, into an **event named after the session**, as it arrives.\n• Each clip has a **keyword per segment** (\"Seg 02\") and kept takes are marked **Favorite**.\n• Whenever a take is kept, a **rough-cut project** is built in that event."),
            ("The rough cut", "Segments run end to end in order, with no gaps. A segment with several takes is an **audition**: the take you kept (otherwise the latest) plays, and the others wait inside it. To swap: select the clip and press **Y**. Captions are attached to each take, so they move with it, as two-line captions."),
            ("Why there are several rough cuts", "Final Cut doesn't let another app change a project that's already there, so each rebuild arrives as a new project named with the time, e.g. \"Session — Rough Cut 14.32.05\". Work in the newest; delete the older ones. Prefer fewer? Turn off **Rebuild the rough-cut timeline when a take is kept** and press **Send rough cut now** when you're done."),
            ("No library prompts", "Imports always go to the library you chose. Until a library is chosen, imports wait (Final Cut would otherwise ask every time) — press **Choose Library…** and they go in."),
            ("Captions when exporting", "In Final Cut: **File → Share**, then in the share settings choose **Roles → Captions → Burn in captions** (or include them as a separate track for YouTube)."),
        ]),
        HelpTopic(id: "search", title: "Searching", symbol: "magnifyingglass", sections: [
            ("In AutoKam", "The search field above the take list finds takes by **what she said** (the transcript), the **product**, the take name or the session. Use **Everything** to search all sessions."),
            ("In Final Cut", "• **Keyword collections**: in the event, each segment has a keyword collection (\"Seg 02\") listing its takes.\n• **Favorites**: set the browser filter to Favorites to see only kept takes.\n• **Captions**: open the Timeline Index (⇧⌘2) → **Captions** to search the words in the rough cut and jump to them."),
            ("In Finder", "Takes are in **Movies → AutoKam → <session>**. **Rough cut captions.srt** in that folder holds every caption of the rough cut as plain text, so Spotlight finds the session by its words too."),
        ]),
        HelpTopic(id: "captions", title: "Captions", symbol: "captions.bubble", sections: [
            ("How", "Each take is transcribed on this Mac as it arrives — nothing is uploaded. **Whisper large-v3 turbo** is the default (best accuracy, very fast on Apple Silicon); Apple's built-in recognizer is the alternative and the automatic fallback."),
            ("First time", "Whisper's model (about 1.6 GB) downloads once the first time it's needed; the Final Cut box shows progress. After that it works offline."),
            ("Where they go", "Captions on the rough cut in Final Cut (two lines each), one **Rough cut captions.srt** for the whole rough cut in the session folder, and the transcript in the take list (right-click → Copy Transcript). Final Cut always shows each caption as its own small clip; it can't hold them as one block."),
            ("HDR takes", "Takes filmed with **HDR** on arrive tagged as Rec. 2020 HLG, and the rough cut project is made as **Wide Gamut HDR \u{2013} Rec. 2020 HLG** at the takes' size and frame rate, so nothing needs setting by hand. The library itself must be set to Wide Gamut HDR once (select the library, then **Modify** in the inspector); in a Standard library HDR takes look blown out. On a normal monitor turn on **Show HDR as Tone Mapped** in the viewer's View menu."),
        ]),
        HelpTopic(id: "products", title: "Products, ingredients & photos", symbol: "drop.fill", sections: [
            ("When it looks", "Only when she presents a product: saying something like \"new product…\", \"I've got this…\", \"check this out\", \"I've been using…\", or holding it up so the phone focuses on it. The phone then sends a sharp close-up to the Mac. Takes without a product stay blank — nothing is made up."),
            ("How it identifies it", "On its own, with no keys or accounts. It reads the label in the close-up (and a barcode if one shows), searches the free product databases INCIDecoder and Open Beauty Facts with the biggest print on the pack, and keeps the product whose name is actually printed on the label. What she says only breaks ties, because speech recognition often mishears brand names. Hold the label toward the camera for a second or two."),
            ("Barcodes (UPC)", "If the barcode shows in a close-up, AutoKam reads it and looks the number up: Open Beauty Facts first (which has ingredients), then UPCitemdb and Open Products Facts for the name, with the ingredients found by that name. A barcode match is treated as certain. You can also type the number under the barcode into **Edit\u{2026}** on a take and press **Look up UPC**. The UPC is kept with the product."),
            ("Optional: Google image search", "Not needed. For packs with little readable text you can add a Google Cloud key in the Ingredients box (enable **Cloud Vision API** and **Custom Search API**; search engine ID from programmablesearchengine.google.com). Close-ups are then sent to Google."),
            ("Ingredients", "They usually come straight from the database that identified the product. Otherwise it searches each site in the **Ingredients** list in order (Sephora, Ulta, YesStyle, INCIDecoder, Skinsort to start — add any supplier), then the whole web, then Open Beauty Facts. The ingredients appear as a title in the rough cut where the gesture box is, when the product comes in."),
            ("Fixing a take", "Each take shows the product it found. **Edit…** to correct the name or ingredients, or search again under a name you type."),
            ("Product photos", "Drag photos onto the take list — each goes to the take whose product matches the text on the photo or its file name (or drop it on a specific take). In the rough cut the photo pops up in the gesture-box spot when the product is mentioned, then the ingredients."),
        ]),
        HelpTopic(id: "space", title: "Freeing space & deleting projects", symbol: "externaldrive", sections: [
            ("Projects", "Click **Projects** in the toolbar to see every session folder, how much space it uses and whether Final Cut has its own copy. The trash button deletes the entire project from this Mac after a warning — it can't be undone."),
            ("Delete after import", "With **Copy takes into the library** on (Final Cut box), Final Cut copies each take into your library when it imports. Once a whole project is in the library and the shoot is over (a rough cut was sent, or you started a new session), AutoKam asks whether to delete its own copy."),
            ("Your Final Cut library is never touched", "AutoKam only reads the library to check its copies. It never deletes or changes anything in a Final Cut library, and refuses to delete a folder that holds one."),
            ("Takes imported earlier", "Takes imported before copying was on are used by Final Cut straight from the AutoKam folder. Projects shows these in orange; deleting them makes those clips show as missing in Final Cut. In Final Cut you can use **File → Consolidate Event Media** to copy them into the library first."),
        ]),
        HelpTopic(id: "trouble", title: "Troubleshooting", symbol: "wrench.and.screwdriver", sections: [
            ("The phone doesn't find this Mac", "Keep AutoKam open on the Mac. Both need Wi‑Fi on; the same network is fastest. On the Mac, allow AutoKam in **System Settings → Privacy & Security → Local Network**."),
            ("Final Cut asks which library", "Choose the library in the Final Cut box (**Choose Library…**). If you moved or renamed the library, choose it again."),
            ("No captions", "Allow AutoKam in **System Settings → Privacy & Security → Speech Recognition**. The first Whisper download needs internet."),
            ("A take has no sound", "The take shows \"No sound in this take\". Check the mic on the phone — the mic chip and meter on the phone screen show what it hears."),
            ("Transfers are slow", "Put the phone and Mac on the same Wi‑Fi (5 GHz / Wi‑Fi 6). 4K 60 at High makes big files; Quality → Standard on the phone makes them about a third smaller."),
            ("Ingredients not found", "Some shop sites block automated visits. Add other supplier domains to the list, or use **Edit…** to type the product name and search again."),
        ]),
    ]
}
#endif
