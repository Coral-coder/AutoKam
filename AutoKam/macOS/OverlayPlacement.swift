#if os(macOS)
import SwiftUI

/// Settings > Final Cut: where the product photo and the ingredients go in the picture. She
/// draws a box by dragging on the frame, or moves a box and sizes it by its corner. Shown over
/// a frame from her latest take, or an empty outline of the frame when there's none yet.
struct OverlayPlacement: View {
    @ObservedObject var model: ReceiverModel
    @State private var frame: CGImage?
    @State private var drawing: Which = .photo
    @State private var moving: (which: Which, start: CGRect)?
    @State private var sizing: (which: Which, start: CGRect)?

    enum Which: String, CaseIterable, Identifiable {
        case photo = "Photo", ingredients = "Ingredients"
        var id: String { rawValue }
        var color: Color { self == .photo ? .blue : .orange }
    }

    private let width: CGFloat = 520

    var body: some View {
        let aspect = frame.map { CGFloat($0.width) / CGFloat(max($0.height, 1)) } ?? 16.0 / 9.0
        let height = width / aspect
        VStack(alignment: .leading, spacing: 8) {
            Text("Where the photo and ingredients go").font(.headline)
            HStack {
                Text("Drag on the picture to draw the box for")
                Picker("", selection: $drawing) {
                    ForEach(Which.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                Button("Reset") { model.resetOverlayBoxes() }
                    .help("Both back to the top left and left middle: a third of the width, two thirds of the height")
            }
            ZStack(alignment: .topLeading) {
                background(width: width, height: height)
                    .gesture(DragGesture(minimumDistance: 3).onChanged { value in
                        let a = CGPoint(x: value.startLocation.x / width, y: value.startLocation.y / height)
                        let b = CGPoint(x: value.location.x / width, y: value.location.y / height)
                        set(drawing, Self.clamped(CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
                                                         width: abs(a.x - b.x), height: abs(a.y - b.y))))
                    })
                box(.photo, width: width, height: height)
                box(.ingredients, width: width, height: height)
            }
            .frame(width: width, height: height)
            .clipped()
            Text("The whole photo and the whole ingredients list always go in, fitted inside their box: nothing is cut or cropped. It applies from the next send.")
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

    private func current(_ which: Which) -> CGRect { which == .photo ? model.photoBox : model.ingredientsBox }

    private func set(_ which: Which, _ rect: CGRect) {
        if which == .photo { model.photoBox = rect } else { model.ingredientsBox = rect }
    }

    private func box(_ which: Which, width: CGFloat, height: CGFloat) -> some View {
        let r = current(which)
        return ZStack(alignment: .bottomTrailing) {
            Rectangle()
                .fill(which.color.opacity(0.18))
                .overlay(Rectangle().strokeBorder(which.color, lineWidth: 2))
                .overlay(alignment: which == .photo ? .topLeading : .bottomLeading) {
                    Text(which.rawValue).font(.caption.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 4).background(which.color)
                }
                .gesture(DragGesture(minimumDistance: 1).onChanged { value in
                    let start = moving?.which == which ? moving!.start : r
                    if moving?.which != which { moving = (which, r) }
                    set(which, Self.clamped(start.offsetBy(dx: value.translation.width / width, dy: value.translation.height / height)))
                }.onEnded { _ in moving = nil })
            // The corner: drag to size.
            Rectangle().fill(which.color).frame(width: 12, height: 12)
                .gesture(DragGesture(minimumDistance: 1).onChanged { value in
                    let start = sizing?.which == which ? sizing!.start : r
                    if sizing?.which != which { sizing = (which, r) }
                    var sized = start
                    sized.size.width += value.translation.width / width
                    sized.size.height += value.translation.height / height
                    set(which, Self.clamped(sized))
                }.onEnded { _ in sizing = nil })
                .help("Drag to make the box bigger or smaller")
        }
        .frame(width: r.width * width, height: r.height * height)
        .offset(x: r.minX * width, y: r.minY * height)
    }

    /// Inside the picture, at least a twentieth of it each way.
    static func clamped(_ rect: CGRect) -> CGRect {
        let w = min(1, max(0.05, rect.width)), h = min(1, max(0.05, rect.height))
        let x = min(1 - w, max(0, rect.minX)), y = min(1 - h, max(0, rect.minY))
        return CGRect(x: x, y: y, width: w, height: h)
    }
}
#endif
