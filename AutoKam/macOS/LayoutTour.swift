#if os(macOS)
import SwiftUI

/// A short guided tour of the Mac screen's layout: it dims the window, lights up one area at a
/// time and says what's there. It runs once by itself, the first time this layout opens (after
/// the walkthrough on a brand-new Mac), and again from Help › Tour of the Main Screen.
final class LayoutTour: ObservableObject {
    static let shared = LayoutTour()

    /// Bump the version when the layout moves things again, so the tour runs once more.
    static let seenKey = "layoutTour.v1.seen"

    enum Pane { case phone, takes, window }

    struct Step {
        let pane: Pane
        /// The area lit up, named with .layoutTourTarget. nil: nothing in the panes (the card
        /// sits by the toolbar).
        let target: String?
        let title: String
        let text: String
    }

    static let steps: [Step] = [
        Step(pane: .phone, target: "controls", title: "Filming buttons",
             text: "Redo, Record or Stop, Next part and Keep, all in one row. They match your remote: Left is Redo, Return is Record or Stop, Right is Next part."),
        Step(pane: .phone, target: "gestures", title: "Hand signs",
             text: "What each hand sign does right now, on one line. Hover over it for more."),
        Step(pane: .phone, target: "notes", title: "Your notes",
             text: "Same as before: one paragraph per part. The phone shows the part you're on."),
        Step(pane: .phone, target: "phone", title: "Phone status",
             text: "The short version is here. The info button shows every detail: CPU, heat, hand checks and storage."),
        Step(pane: .takes, target: "session", title: "Sessions",
             text: "Type a name and press Return to rename it. New Session starts a fresh folder. Sessions goes back to an earlier one."),
        Step(pane: .takes, target: "finalcut", title: "Send to Final Cut",
             text: "One button sends every take and the rough cut. After a send, the drag tile for new takes shows up right here."),
        Step(pane: .takes, target: "search", title: "Find a take",
             text: "Search what you said or the product. Folders opens All Takes and Good Takes in Finder."),
        Step(pane: .window, target: nil, title: "Settings moved",
             text: "Final Cut options, captions, repeated lines, ingredients and where takes are saved are in Settings now: the gear up here, or Command-comma."),
        Step(pane: .window, target: nil, title: "Projects and Help",
             text: "Projects is still up here. Help has the walkthrough and this tour whenever you want it again."),
    ]

    @Published private(set) var step: Int?

    var current: Step? { step.map { Self.steps[$0] } }

    var seen: Bool { UserDefaults.standard.bool(forKey: Self.seenKey) }

    func start() { step = 0 }

    /// Starts the tour if it has never run. Waits a moment so the window has laid itself out.
    func startIfNew() {
        guard !seen, step == nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [self] in
            if !seen, step == nil { step = 0 }
        }
    }

    func next() {
        guard let step else { return }
        if step + 1 < Self.steps.count { self.step = step + 1 } else { finish() }
    }

    func back() {
        guard let step, step > 0 else { return }
        self.step = step - 1
    }

    /// Done or skipped: it won't come back by itself.
    func finish() {
        step = nil
        UserDefaults.standard.set(true, forKey: Self.seenKey)
    }
}

private struct LayoutTourAnchors: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    /// Marks an area the tour can light up.
    func layoutTourTarget(_ id: String) -> some View {
        anchorPreference(key: LayoutTourAnchors.self, value: .bounds) { [id: $0] }
    }

    /// Draws the tour over one pane: dims it, and when the step is in this pane, lights up its
    /// area and puts the card next to it. Each pane draws its own, because the split view keeps
    /// the panes' areas apart.
    func layoutTourPane(_ pane: LayoutTour.Pane) -> some View {
        overlayPreferenceValue(LayoutTourAnchors.self) { anchors in
            LayoutTourPaneOverlay(pane: pane, anchors: anchors)
        }
    }
}

private struct LayoutTourPaneOverlay: View {
    let pane: LayoutTour.Pane
    let anchors: [String: Anchor<CGRect>]
    @ObservedObject private var tour = LayoutTour.shared

    var body: some View {
        if let step = tour.current {
            GeometryReader { proxy in
                let full = CGRect(origin: .zero, size: proxy.size)
                let mine = step.pane == pane
                let hole: CGRect? = mine ? step.target.flatMap { anchors[$0] }.map { proxy[$0].insetBy(dx: -6, dy: -6) } : nil
                ZStack(alignment: .topLeading) {
                    Path { path in
                        path.addRect(full)
                        if let hole { path.addRoundedRect(in: hole, cornerSize: CGSize(width: 10, height: 10)) }
                    }
                    .fill(Color.black.opacity(0.5), style: FillStyle(eoFill: true))
                    // Nothing underneath takes a click while the tour is up.
                    .contentShape(Rectangle())
                    .onTapGesture {}

                    if let hole {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(Color.accentColor, lineWidth: 3)
                            .frame(width: hole.width, height: hole.height)
                            .offset(x: hole.minX, y: hole.minY)
                            .allowsHitTesting(false)
                    }
                    if mine {
                        LayoutTourCard(tour: tour)
                            .frame(width: min(330, max(full.width - 24, 200)))
                            .position(cardCenter(hole: hole, in: full))
                    }
                }
            }
        }
    }

    /// Under the lit area if there's room, otherwise above it, kept inside the pane. With no
    /// area found, the middle of the pane.
    private func cardCenter(hole: CGRect?, in full: CGRect) -> CGPoint {
        let half = CGSize(width: min(330, max(full.width - 24, 200)) / 2, height: 95)
        guard let hole else { return CGPoint(x: full.midX, y: full.midY) }
        var y: CGFloat
        if full.maxY - hole.maxY > half.height * 2 + 16 {
            y = hole.maxY + 12 + half.height
        } else {
            y = hole.minY - 12 - half.height
        }
        y = min(max(y, half.height + 8), full.maxY - half.height - 8)
        let x = min(max(hole.midX, half.width + 12), full.maxX - half.width - 12)
        return CGPoint(x: x, y: y)
    }
}

/// The card for steps about the toolbar and menu bar, at the window's top right under them.
struct LayoutTourFloatingCard: View {
    @ObservedObject private var tour = LayoutTour.shared

    var body: some View {
        if let step = tour.current, step.pane == .window {
            VStack {
                HStack {
                    Spacer()
                    LayoutTourCard(tour: tour)
                        .frame(width: 340)
                }
                Spacer()
            }
            .padding(16)
        }
    }
}

private struct LayoutTourCard: View {
    @ObservedObject var tour: LayoutTour

    var body: some View {
        if let index = tour.step {
            let step = LayoutTour.steps[index]
            let last = index == LayoutTour.steps.count - 1
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(step.title).font(.headline)
                    Spacer()
                    Text("\(index + 1) of \(LayoutTour.steps.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(step.text)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    if !last {
                        Button("Skip tour") { tour.finish() }
                            .buttonStyle(.link)
                    }
                    Spacer()
                    if index > 0 {
                        Button("Back") { tour.back() }
                    }
                    Button(last ? "Done" : "Next") { tour.next() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 1))
            .shadow(radius: 8)
        }
    }
}
#endif
