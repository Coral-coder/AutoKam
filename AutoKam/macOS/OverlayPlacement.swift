#if os(macOS)
import SwiftUI

/// Settings > Final Cut: where the product photo and its ingredients go in the picture. One
/// box: the photo on its left, the ingredients list in its own box on its right. Drag on the
/// frame to draw it, drag it to move it, drag its corner to scale it. Shown over a frame from
/// her latest take, or an empty outline of the frame when there's none yet.
struct OverlayPlacement: View {
    @ObservedObject var model: ReceiverModel
    @State private var frame: CGImage?
    @State private var moveStart: CGRect?
    @State private var sizeStart: CGRect?

    private let width: CGFloat = 520

    var body: some View {
        let aspect = frame.map { CGFloat($0.width) / CGFloat(max($0.height, 1)) } ?? 16.0 / 9.0
        let height = width / aspect
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Where the photo and its ingredients go").font(.headline)
                Spacer()
                Button("Reset") { model.resetOverlayBox() }
                    .help("Back to the left third of the picture")
            }
            Text("Drag on the picture to draw the box, drag the box to move it, or drag its corner to make it bigger or smaller.")
                .font(.caption).foregroundStyle(.secondary)
            ZStack(alignment: .topLeading) {
                background(width: width, height: height)
                    .gesture(DragGesture(minimumDistance: 3).onChanged { value in
                        let a = CGPoint(x: value.startLocation.x / width, y: value.startLocation.y / height)
                        let b = CGPoint(x: value.location.x / width, y: value.location.y / height)
                        model.overlayBox = Self.clamped(CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
                                                               width: abs(a.x - b.x), height: abs(a.y - b.y)))
                    })
                box(width: width, height: height)
            }
            .frame(width: width, height: height)
            .clipped()
            Text("The whole photo and the whole ingredients list always go in, fitted inside their halves: nothing is cut or cropped. It applies from the next send.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .task { frame = await model.latestFrame() }
    }

    @ViewBuilder private func background(width: CGFloat, height: CGFloat) -> some View {
        if let frame {
            Image(decorative: frame, scale: 1).resizable().frame(width: width, height: height)
        } else {
            Rectangle().fill(Color.secondary.opacity(0.08))
                .overlay(Rectangle().strokeBorder(Color.secondary, lineWidth: 1))
                .overlay(Text("No take on this Mac yet: this is the frame's outline")
                    .font(.caption).foregroundStyle(.secondary))
                .frame(width: width, height: height)
        }
    }

    private func part(_ rect: CGRect, _ label: String, _ color: Color, in outer: CGRect,
                      width: CGFloat, height: CGFloat) -> some View {
        Rectangle()
            .fill(color.opacity(0.2))
            .overlay(Rectangle().strokeBorder(color, lineWidth: 1.5))
            .overlay(alignment: .topLeading) {
                Text(label).font(.caption2.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 3).background(color)
            }
            .frame(width: rect.width * width, height: rect.height * height)
            .offset(x: (rect.minX - outer.minX) * width, y: (rect.minY - outer.minY) * height)
    }

    private func box(width: CGFloat, height: CGFloat) -> some View {
        let r = model.overlayBox
        let (photo, list) = ReceiverModel.overlayParts(r)
        return ZStack(alignment: .topLeading) {
            part(photo, "Photo", .blue, in: r, width: width, height: height)
            part(list, "Ingredients", .orange, in: r, width: width, height: height)
            Rectangle().strokeBorder(Color.white, lineWidth: 2)
                .frame(width: r.width * width, height: r.height * height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1).onChanged { value in
                    let start = moveStart ?? r
                    if moveStart == nil { moveStart = r }
                    model.overlayBox = Self.clamped(start.offsetBy(dx: value.translation.width / width,
                                                                   dy: value.translation.height / height))
                }.onEnded { _ in moveStart = nil })
            // The corner: drag to scale.
            Rectangle().fill(Color.white).frame(width: 12, height: 12)
                .offset(x: r.width * width - 12, y: r.height * height - 12)
                .gesture(DragGesture(minimumDistance: 1).onChanged { value in
                    let start = sizeStart ?? r
                    if sizeStart == nil { sizeStart = r }
                    var sized = start
                    sized.size.width += value.translation.width / width
                    sized.size.height += value.translation.height / height
                    model.overlayBox = Self.clamped(sized)
                }.onEnded { _ in sizeStart = nil })
                .help("Drag to make it bigger or smaller")
        }
        .frame(width: r.width * width, height: r.height * height, alignment: .topLeading)
        .offset(x: r.minX * width, y: r.minY * height)
    }

    /// Inside the picture, at least a tenth of it each way.
    static func clamped(_ rect: CGRect) -> CGRect {
        let w = min(1, max(0.1, rect.width)), h = min(1, max(0.1, rect.height))
        let x = min(1 - w, max(0, rect.minX)), y = min(1 - h, max(0, rect.minY))
        return CGRect(x: x, y: y, width: w, height: h)
    }
}
#endif
