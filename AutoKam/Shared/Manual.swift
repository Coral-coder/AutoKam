import SwiftUI

/// Each hand sign's colour, the same on the iPhone, the Mac and in the manual, so she can tell
/// them apart at a glance. Follows what the sign does (she can swap which hand shape does what).
extension GestureAction {
    var tint: Color {
        switch self {
        case .start: return Color(red: 1.0, green: 0.584, blue: 0.0)   // orange
        case .cut: return Color(red: 0.204, green: 0.78, blue: 0.349)  // green
        case .keep: return Color(red: 0.039, green: 0.518, blue: 1.0)  // blue
        }
    }

    /// A few words for the cheat sheet.
    var short: String {
        switch self {
        case .start: return "Start / redo"
        case .cut: return "Good, next part"
        case .keep: return "Good, all done"
        }
    }
}

/// One page of the manual or of the Mac's help.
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

/// The instruction manual, written for whoever is filming, in the order things happen. Shown on
/// the iPhone (the ? button, or Settings) and at the top of the Mac's Help window.
enum Manual {
    static let topics: [HelpTopic] = [
        HelpTopic(id: "start", title: "Before you start", symbol: "sparkles", sections: [
            ("What AutoKam does", "The iPhone is the camera and the Mac is the receiver. You film on the iPhone, and each take goes to the Mac **while you film**. The Mac saves it in a folder, writes its captions, and puts it into Final Cut when you ask."),
            ("Set up once", "1. Install **TestFlight** on the iPhone and on the Mac, then install AutoKam from it on both. Turn on **Automatic Updates** in TestFlight.\n2. Open AutoKam on the Mac. In the **Final Cut Pro** card, press **Choose Library…** and pick your library (it's also in **Settings → Final Cut**).\n3. If the Mac asks, allow **Speech Recognition** (for captions) and **Local Network** (to find the iPhone)."),
            ("Every time you film", "1. Open AutoKam on the **Mac first** and leave it open.\n2. Open AutoKam on the iPhone. The dot at the top turns **green** and shows the Mac's name when they're connected.\n3. New video? On the Mac press **New Session**. That starts a fresh folder and a fresh event in Final Cut."),
        ]),
        HelpTopic(id: "filming", title: "Filming", symbol: "hand.raised.fill", sections: [
            ("The gesture box", "A box sits in the **top right corner** of the iPhone screen. To control the camera, make a hand sign **inside that box** and hold it still for about a second. A **double beep** means it worked. Hands anywhere else are ignored, so you can talk and hold things freely."),
            ("The hand signs", "There are three. The **cheat sheet** at the top of the iPhone screen always shows them, each in its own color: **orange** start or redo, **green** next part, **blue** keep and stop.\n✋ **Open hand**: start filming. While filming, it means \"I goofed\": that try is set aside and the same part starts again.\n✌️ **Peace sign**: that part is good. It's kept, and you move on to the next part.\n👍 **Thumbs up**: keep this one and stop.\nTo stop without keeping, tap the record button on the iPhone, or Stop on the Mac."),
            ("Peace sign: keep going or wait", "You choose what happens after the peace sign in **Settings → Gestures**, with the switch **\"✌️ waits for ✋ before the next part\"**.\n**Off** (the usual): the part is kept and the next part counts in straight away, so you keep filming.\n**On**: the part is kept, then filming stops. Take a breath, check your notes, and show an open hand when you're ready for the next part.\nThe cheat sheet says which way it's set: \"Next part, keep going\" or \"Next part, then wait\"."),
            ("Parts and tries", "A video is made of **parts** (called segments), and each part can take a few tries. The screen shows where you are, like **Seg 02 · Take 03**. Every try is saved; the good ones are marked."),
            ("If someone is helping", "The Mac shows a live view of the camera and one row of buttons: **Redo**, **Record / Stop**, **Next part** and **Keep**."),
            ("Back, play and forward buttons", "Like a music player. **Back** (Left Arrow): while filming, stops this try, keeps its file and starts the same part again; when not filming, starts a take. **Play/pause** (Return or Enter): starts filming, or stops (and cancels a count-in). **Forward** (Right Arrow): while filming, stops right there with nothing trimmed, keeps the take and counts in the next part; when not filming, moves to the next part. **Up Arrow** goes to the next part and **Down Arrow** to the one before, only while stopped. None of these trim the take; only a hand sign does.\nOn the Mac: **Redo**, **Record / Stop** and **Next part** in the row of buttons, the arrow and Return keys (only while AutoKam is the app in front, and not while you\u{2019}re typing in a box; click anywhere outside the box, or press Escape, to stop typing and get the keys back), Option-Command with Left Arrow, P or Right Arrow, and the media keys (F7, F8, F9). On the iPhone: the same arrow and Return keys from a Bluetooth remote or keyboard paired with it, and the volume buttons start and stop filming while AutoKam is open (they don\u{2019}t change the volume then)."),
            ("If you say a line twice", "When you stop for a moment and then say a line you just said, an orange note pops up on the iPhone: **You said that again**. It's only a suggestion: make the open-hand sign for a fresh try at this part, so the edit stays clean. Nothing is cut by itself. It's turned on or off on the Mac, in **Settings → Captions → Repeated lines**."),
            ("Pause the hand signs", "Tap the cheat sheet on the iPhone screen to pause them, and tap again to turn them back on."),
            ("Make the signs bigger", "If you can't read the cheat sheet from where you stand, go to **Settings → On screen → Cheat sheet size** and pick **Large** or **Extra large**. There's also a one-page card with the three signs to print and stick by the mirror."),
            ("Notes to read while filming", "Type what you want to say in the **Notes to read while filming** box on the Mac, or in **Settings → My notes** on the iPhone. Write one paragraph per part, with a blank line between parts.\nWhile you film, the iPhone shows the notes for the part you're on, in big letters at the top. The peace sign moves to the next part, and the next paragraph comes up with it.\nChange the size in **Settings → Notes size**, or switch them off with **Show my notes while filming**. Whatever you type on one goes to the other."),
            ("Move things out of your way", "Drag the **notes** or the **cheat sheet** with one finger to anywhere on the screen, and they stay there next time. Make the notes narrower with **Settings → Notes width** so your face stays clear. **Settings → On screen → Put my notes and cheat sheet back** returns them. For a smaller cheat sheet, turn on **Icons only (no words)**. The gesture box and the product box move the same way, by dragging their label."),
            ("Watch a take on the iPhone", "Tap the **takes** button and tap any take with a play symbol: it plays right there. Takes already sent to the Mac and cleared from the iPhone say **on the Mac only**. Hand signs are ignored while a take is playing."),
        ]),
        HelpTopic(id: "products", title: "Showing a product", symbol: "shippingbox", sections: [
            ("The product box", "A **yellow dashed box** on the iPhone screen marks where products are looked for. Only things you hold up **inside it** count."),
            ("Move or resize it", "Drag the box's **label** to move it, and drag its **corner** to make it bigger or smaller. It can't be changed while filming. To start over: **Settings → Focus → Put the product box back in the middle**."),
            ("Showing it", "Hold the product up inside the box with the **label or barcode facing the camera** for a second or two. The camera focuses on it. Lower your hand and focus goes back to your face. Nothing is identified while filming: once the take reaches the Mac, the Mac finds the product in that part of the take."),
            ("Barcodes", "A barcode is the surest way: hold it inside the box, close enough to fill about a third of the box, and keep it still. The Mac reads it from the take once it arrives and shows the product's name on the take, or the number (**UPC …**) if no product list knows it. Tapping the barcode on the screen focuses on it. It needs **Spot the product** turned on in the Mac app."),
            ("Turning things off", "**Settings → Focus → Only products inside the product box** lets products count anywhere in the picture."),
        ]),
        HelpTopic(id: "finalcut", title: "Getting it into Final Cut", symbol: "film", sections: [
            ("Send the rough cut", "When you're done filming, on the Mac press **Send rough cut to Final Cut**. Final Cut asks you to **Confirm once**, and that's it. Every take of the session comes in, plus a rough cut with the parts in order."),
            ("Trying a different take", "In the rough cut, each part with more than one try is an **audition**. The kept try plays and the others wait inside it. To swap: click the clip and press **Y**, click another try (or use the left and right arrow keys), then click **Done**."),
            ("Each send is a new copy", "Final Cut doesn't let other apps change a project that's already there. So each time you press Send rough cut, you get a new project named with the time. Work in the newest and delete older ones if you like."),
            ("Add new takes to your edit", "Already editing, and filmed more? After the first send the button reads **Resend rough cut**, and under it is **Append from last send**: a tile with only the takes that are new or changed since the last send. Drag the tile onto your project's timeline in Final Cut, where the takes should go. They land as one compound clip at that spot; double-click it to see the takes inside. Your edits stay as they are and no new project is made."),
            ("Finding things", "In the Final Cut event, each part has a keyword like **Seg 02**, and kept takes are marked **Favorite**. On the Mac, everything is in **Movies → AutoKam →** the session name: **Good Takes** has only the keepers, **All Takes** has everything."),
            ("Chapter markers", "Off unless you turn them on: on the Mac open **Settings → Final Cut** and switch on **Chapter markers in the rough cut**. Then each part in the rough cut starts with a **chapter marker**, named from the first line of that part's notes (or **Part 1**, **Part 2**…). The marker sits on the clip, so it moves when you move or trim the clip. Final Cut shows them in the **Timeline Index → Tags**."),
            ("Ad break ideas", "The rough cut also gets red to-do markers named **Ad break?** where an ad would fit: between parts, and at long pauses, at least two and a half minutes apart. YouTube can't read them from the video, so the session folder gets **Chapters and ad breaks.txt** with the times. Those are rough-cut times: after you edit, read the markers' new times in the Timeline Index. Mid-roll ads are only for monetized videos of 8 minutes or more, and you place them in **YouTube Studio**."),
            ("Split a long take into parts (trial)", "Filmed it all in one go? On the Mac, right-click the take and choose **Split into Parts**. It looks for the pauses in the captions (as many parts as your notes have, if you wrote notes) and the next rough cut puts each part in as its own section with its own chapter. The video file isn't cut. **Undo Split** puts it back the way it was."),
        ]),
        HelpTopic(id: "captions", title: "Captions", symbol: "captions.bubble", sections: [
            ("What you get", "The Mac listens to each take, so you can search what you said, split long takes and name chapters. Nothing is uploaded anywhere. Caption files (.srt) are **off** unless you want them: turn on **Also save caption files (.srt) next to the videos** in the Mac's **Settings → Captions**, and each video gets one."),
            ("Adding captions in Final Cut", "Captions aren't added to the timeline by themselves. With caption files on, to add a video's captions: in Final Cut choose **File → Import → Captions** and pick that video's .srt file."),
            ("The words in a take", "On the Mac, right-click a take and choose **Copy Transcript** to get everything that was said."),
        ]),
        HelpTopic(id: "halcyon", title: "Project Halcyon: video ideas", symbol: "lightbulb", sections: [
            ("Open it", "On the Mac, press **Project Halcyon** in the toolbar, or press **Shift-Command-I**. The button shows how many ideas are new."),
            ("What's in it", "Ideas for videos, from real sources only: skincare deals from the deal feeds it reads, coupon stacks, new shops, sale events, and follow-ups on products you showed in earlier takes. Each one names where it came from. Tap a colored filter at the top to see one kind."),
            ("Film one", "Pick an idea and press **Film this**. Its outline goes into the notes, one part per paragraph, so it shows on the iPhone while you film. **Save for later** keeps it, and **Not for me** hides it."),
            ("Deals and prices", "**Shop deals** opens Sephora's and Ulta's own sale and offers pages in your browser. AutoKam doesn't read those shops' sites."),
        ]),
        HelpTopic(id: "trouble", title: "When something goes wrong", symbol: "wrench.and.screwdriver", sections: [
            ("The iPhone can't find the Mac", "Make sure AutoKam is open on the Mac and both have Wi‑Fi on. The same Wi‑Fi network is fastest. On the Mac, allow AutoKam in **System Settings → Privacy & Security → Local Network**."),
            ("The iPhone gets hot", "AutoKam eases off by itself: a note at the top says so, hands are read less often, the live view slows and sending to the Mac pauses until it cools. Filming stays at your frame rate and heat never stops a take. If the iPhone got hot during a take, it plays a **low three-note tone** when the take ends."),
            ("Less work for the iPhone while filming", "Turn on **Settings → On screen → Hide the picture while filming**. During each take the iPhone's screen goes black and the take keeps recording; the picture comes back when the take stops. Hand signs and the Mac still work as usual."),
            ("A take lost frames", "A take never stops for lost frames. While filming, a yellow line on the iPhone and the Mac says how many it has lost so far. When the take ends, the alert tone plays and a notice says how many it lost; tap **OK** on either one, or just start the next take."),
            ("The app closed in the middle of a take", "Nothing is lost up to that point. The Mac already has most of the take, and the iPhone keeps its own copy. Open the app again and it finishes sending. If a take keeps closing the app while sending, it waits: tap **Settings → Storage → Send waiting takes now** to try again."),
            ("A take is marked \"cut off\"", "It was interrupted. **Saved up to that point** means it plays up to where it stopped. **Can't be played** means the file is kept, but it stays out of Final Cut."),
            ("A take has no sound", "Check the mic. The mic name and sound meter on the iPhone screen show what it hears; a yellow note appears if the external mic isn't plugged in."),
            ("A hand sign doesn't work", "Make the sign inside the gesture box and hold still a moment longer. **Settings → Gestures → Show what it sees** shows what the camera reads."),
            ("Final Cut asks which library", "On the Mac, press **Choose Library…** in **Settings → Final Cut** and pick it again (needed after moving or renaming the library)."),
            ("My takes disappeared on the Mac", "They're still there. Pick **Everything** above the list to see every take. **Sessions** (next to New Session) goes back to an earlier session, and **Open Session Folder…** opens one from anywhere, even after moving the folder: each session folder has a file called **AutoKam Session.json** that remembers every take. **Rename** renames the session and its folder and keeps every take with it."),
        ]),
    ]
}

#if os(iOS)
/// The manual on the iPhone: a searchable list of pages.
struct ManualView: View {
    var onWalkthrough: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var topics: [HelpTopic] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return Manual.topics }
        return Manual.topics.filter { topic in words.allSatisfy { topic.searchableText.contains($0) } }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(topics) { topic in
                        NavigationLink(value: topic) {
                            Label(topic.title, systemImage: topic.symbol)
                        }
                    }
                }
                Section {
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { onWalkthrough() }
                    } label: {
                        Label("Quick walkthrough", systemImage: "play.rectangle")
                    }
                }
            }
            .searchable(text: $query, prompt: "Search the manual")
            .navigationTitle("Manual")
            .navigationDestination(for: HelpTopic.self) { ManualPage(topic: $0) }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

struct ManualPage: View {
    var topic: HelpTopic

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(Step.forTopic(topic.id)) { StepAnimationView(step: $0) }
                ForEach(Array(topic.sections.enumerated()), id: \.offset) { _, section in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(section.heading).font(.headline)
                        Text((try? AttributedString(markdown: section.body,
                                                    options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                             ?? AttributedString(section.body))
                            .font(.body)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(topic.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
