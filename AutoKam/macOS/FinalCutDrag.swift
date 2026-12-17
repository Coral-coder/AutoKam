#if os(macOS)
import SwiftUI
import AppKit

/// Append from last send: a tile she drags onto the project that's open in Final Cut. It carries
/// the takes that are new or changed since the last send as one compound clip, which Final Cut
/// inserts where she drops it (Apple, "Supporting Drag and Drop for Data Sent to Final Cut Pro").
/// Final Cut can't be told from outside to add to a project that's already there, so a drag is
/// the way in without making a new project every time.
struct AppendFromLastSend: View {
    @ObservedObject var model: ReceiverModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Append from last send").font(.headline)
            if let drag = model.appendDrag {
                ZStack {
                    HStack(spacing: 10) {
                        Image(systemName: "film.stack").font(.title2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(drag.count) new or changed take\(drag.count == 1 ? "" : "s")")
                                .font(.body.weight(.semibold))
                            Text("Drag this onto your Final Cut timeline")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "hand.draw").foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.12)))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [5, 3])))
                    FinalCutDragSource(xml: drag.xml) { model.appendDragDropped(drag) }
                }
                .frame(height: 56)
                .help("Drag onto the project that's open in Final Cut. The takes land as one compound clip where you drop it.")
            } else if let note = model.appendNote {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
        .help("Open your edited project in Final Cut and drag the tile onto its timeline where the new takes should go. They land as one compound clip (double-click it to see the takes). Your edits stay as they are, and no new project is made.")
        .task(id: model.appendKey) { await model.prepareAppendDrag() }
    }
}

/// An invisible AppKit view over the tile that starts the drag with Final Cut's pasteboard types.
private struct FinalCutDragSource: NSViewRepresentable {
    let xml: Data
    let dropped: () -> Void

    func makeNSView(context: Context) -> DragView {
        let view = DragView()
        view.xml = xml
        view.dropped = dropped
        return view
    }

    func updateNSView(_ view: DragView, context: Context) {
        view.xml = xml
        view.dropped = dropped
    }

    final class DragView: NSView, NSDraggingSource {
        var xml = Data()
        var dropped: () -> Void = {}
        private var pressed: NSEvent?

        /// Final Cut takes the highest versioned type it knows, else the generic one. The
        /// document is FCPXML 1.10, or 1.11 when product photos carry a Color Conform (SDR to
        /// HDR). Then the 1.11 type gets it as it is, and the 1.10 and generic types get the
        /// same document without the Color Conform, for a Final Cut that doesn't read 1.11.
        private static let v1_11 = NSPasteboard.PasteboardType("com.apple.finalcutpro.xml.v1-11")
        private static let v1_10 = NSPasteboard.PasteboardType("com.apple.finalcutpro.xml.v1-10")
        private static let generic = NSPasteboard.PasteboardType("com.apple.finalcutpro.xml")

        private var payloads: [(type: NSPasteboard.PasteboardType, data: Data)] {
            guard let text = String(data: xml, encoding: .utf8), FinalCut.usesColorConform(text) else {
                return [(Self.v1_10, xml), (Self.generic, xml)]
            }
            let plain = Data(FinalCut.withoutColorConform(text).utf8)
            return [(Self.v1_11, xml), (Self.v1_10, plain), (Self.generic, plain)]
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) { pressed = event }

        override func mouseUp(with event: NSEvent) { pressed = nil }

        override func mouseDragged(with event: NSEvent) {
            guard let start = pressed, !xml.isEmpty else { return }
            pressed = nil
            let item = NSPasteboardItem()
            for payload in payloads { item.setData(payload.data, forType: payload.type) }
            let dragging = NSDraggingItem(pasteboardWriter: item)
            let image = NSImage(systemSymbolName: "film.stack", accessibilityDescription: "Takes")
                ?? NSImage(size: NSSize(width: 32, height: 32))
            let point = convert(start.locationInWindow, from: nil)
            dragging.setDraggingFrame(NSRect(x: point.x - 20, y: point.y - 20, width: 40, height: 40), contents: image)
            beginDraggingSession(with: [dragging], event: start, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .outsideApplication ? .copy : []
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            if operation != [] { dropped() }
        }
    }
}
#endif
