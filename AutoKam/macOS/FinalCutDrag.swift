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
            Text("How: 1. Open your edited project in Final Cut. 2. Drag the tile onto its timeline where the new takes should go, for example right after the last clip. 3. They land as one compound clip; double-click it to see the takes inside. Your edits stay as they are, and no new project is made.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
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
        /// document is FCPXML 1.10.
        private static let types: [NSPasteboard.PasteboardType] = [
            .init("com.apple.finalcutpro.xml.v1-10"), .init("com.apple.finalcutpro.xml"),
        ]

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) { pressed = event }

        override func mouseUp(with event: NSEvent) { pressed = nil }

        override func mouseDragged(with event: NSEvent) {
            guard let start = pressed, !xml.isEmpty else { return }
            pressed = nil
            let item = NSPasteboardItem()
            for type in Self.types { item.setData(xml, forType: type) }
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
