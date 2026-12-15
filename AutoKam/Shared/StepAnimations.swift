import SwiftUI

/// Short looping animations, drawn in code, that show each step of using AutoKam. They sit
/// at the top of the manual's pages. Drawn on a 640 × 480 canvas, scaled to fit.
enum Step: String, CaseIterable, Identifiable {
    case connect, handSigns, partsAndTries, productBox, showProduct, sendRoughCut, swapTake, captions
    var id: String { rawValue }

    var caption: String {
        switch self {
        case .connect: return "Open the Mac app first, then the iPhone. A green dot with the Mac\u{2019}s name means ready."
        case .handSigns: return "Three hand signs go inside the corner box. Each has its own color, and two beeps say it worked."
        case .partsAndTries: return "Each part can take a few tries. Goofed? Start a fresh try instead of redoing the line."
        case .productBox: return "Drag the label to move the yellow product box, and the corner to resize it."
        case .showProduct: return "Hold the product up inside the box, label to the camera. A box and its name appear."
        case .sendRoughCut: return "On the Mac, click Send rough cut to Final Cut, then Confirm once in Final Cut."
        case .swapTake: return "In Final Cut: click a part, press Y, pick another try, then click Done."
        case .captions: return "File \u{203A} Import \u{203A} Captions, then pick the video\u{2019}s .srt file."
        }
    }

    /// Seconds before it starts over.
    var length: Double {
        switch self {
        case .connect: return 5
        case .handSigns: return 9
        case .partsAndTries: return 9
        case .productBox, .showProduct, .sendRoughCut, .captions: return 6
        case .swapTake: return 8
        }
    }

    /// The moment shown when motion is turned down (Settings › Accessibility › Reduce Motion).
    var still: Double {
        switch self {
        case .connect: return 4
        case .handSigns: return 2.5
        case .partsAndTries: return 8.5
        case .productBox: return 5.5
        case .showProduct: return 5
        case .sendRoughCut: return 5.5
        case .swapTake: return 6
        case .captions: return 5.5
        }
    }

    /// Which steps go with a page of the manual.
    static func forTopic(_ id: String) -> [Step] {
        switch id {
        case "start": return [.connect]
        case "filming": return [.handSigns, .partsAndTries]
        case "products": return [.productBox, .showProduct]
        case "finalcut": return [.sendRoughCut, .swapTake]
        case "captions": return [.captions]
        default: return []
        }
    }
}

/// One step's animation with its caption.
struct StepAnimationView: View {
    var step: Step
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startedAt = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
                let t = reduceMotion ? step.still
                    : context.date.timeIntervalSince(startedAt).truncatingRemainder(dividingBy: step.length)
                Canvas { gc, size in
                    let scale = min(size.width / 640, size.height / 480)
                    gc.translateBy(x: (size.width - 640 * scale) / 2, y: (size.height - 480 * scale) / 2)
                    gc.scaleBy(x: scale, y: scale)
                    StepDrawing(gc: gc).draw(step, t)
                }
            }
            .aspectRatio(4 / 3, contentMode: .fit)
            .background(Color(white: 0.96), in: RoundedRectangle(cornerRadius: 14))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .accessibilityLabel(step.caption)
            Text(step.caption)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { startedAt = Date() }
    }
}

// MARK: - Drawing

private struct StepDrawing {
    var gc: GraphicsContext

    static let ink = Color(white: 0.13)
    static let grey = Color(white: 0.55)
    static let light = Color(white: 0.85)
    static let yellow = Color(red: 1.0, green: 0.8, blue: 0.0)
    static let productBlue = Color(red: 0.25, green: 0.6, blue: 1.0)
    static func tint(_ a: GestureAction) -> Color { a.tint }

    // Helpers ---------------------------------------------------------------

    func ease(_ x: Double) -> Double {
        let c = min(max(x, 0), 1)
        return c * c * (3 - 2 * c)
    }

    func lerp(_ a: Double, _ b: Double, _ p: Double) -> Double { a + (b - a) * min(max(p, 0), 1) }

    func box(_ r: CGRect, _ radius: CGFloat = 10, fill: Color? = nil, stroke: Color? = nil, width: CGFloat = 2, dash: [CGFloat] = []) {
        let path = Path(roundedRect: r, cornerRadius: radius)
        if let fill { gc.fill(path, with: .color(fill)) }
        if let stroke { gc.stroke(path, with: .color(stroke), style: StrokeStyle(lineWidth: width, dash: dash)) }
    }

    func text(_ s: String, _ x: Double, _ y: Double, _ size: CGFloat = 16, _ color: Color = ink, bold: Bool = false,
              anchor: UnitPoint = .topLeading) {
        gc.draw(Text(s).font(.system(size: size, weight: bold ? .bold : .regular)).foregroundColor(color),
                at: CGPoint(x: x, y: y), anchor: anchor)
    }

    func dot(_ x: Double, _ y: Double, _ r: Double, _ color: Color) {
        gc.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(color))
    }

    func ring(_ r: CGRect, progress: Double, _ color: Color, width: CGFloat = 6) {
        var path = Path()
        path.addArc(center: CGPoint(x: r.midX, y: r.midY), radius: min(r.width, r.height) / 2,
                    startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * min(max(progress, 0), 1)), clockwise: false)
        gc.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    /// An iPhone; returns its screen.
    @discardableResult
    func phone(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect {
        box(CGRect(x: x, y: y, width: w, height: h), 28, fill: Color(white: 0.12))
        let screen = CGRect(x: x + 9, y: y + 9, width: w - 18, height: h - 18)
        box(screen, 21, fill: Color(red: 0.55, green: 0.62, blue: 0.68))
        return screen
    }

    /// A Mac screen; returns the screen.
    @discardableResult
    func mac(_ x: Double, _ y: Double, _ w: Double = 300, _ h: Double = 200) -> CGRect {
        box(CGRect(x: x, y: y, width: w, height: h), 12, fill: Color(red: 0.16, green: 0.16, blue: 0.18))
        var stand = Path()
        stand.move(to: CGPoint(x: x + w / 2 - 30, y: y + h))
        stand.addLine(to: CGPoint(x: x + w / 2 + 30, y: y + h))
        stand.addLine(to: CGPoint(x: x + w / 2 + 45, y: y + h + 30))
        stand.addLine(to: CGPoint(x: x + w / 2 - 45, y: y + h + 30))
        gc.fill(stand, with: .color(Color(white: 0.6)))
        let screen = CGRect(x: x + 8, y: y + 8, width: w - 16, height: h - 16)
        box(screen, 6, fill: Color(white: 0.98))
        return screen
    }

    /// Her, as a simple head and shoulders.
    func person(_ cx: Double, _ cy: Double) {
        dot(cx, cy, 34, Color(red: 0.96, green: 0.8, blue: 0.68))
        var body = Path()
        body.addRoundedRect(in: CGRect(x: cx - 62, y: cy + 40, width: 124, height: 90), cornerSize: CGSize(width: 40, height: 40))
        gc.fill(body, with: .color(Color(red: 0.85, green: 0.45, blue: 0.6)))
    }

    func hand(_ action: GestureAction, _ x: Double, _ y: Double, _ size: CGFloat = 40) {
        text(action.standardGesture.emoji, x, y, size, anchor: .center)
    }

    func pointer(_ x: Double, _ y: Double, pressed: Bool = false) {
        var arrow = Path()
        arrow.move(to: CGPoint(x: x, y: y))
        arrow.addLine(to: CGPoint(x: x, y: y + 22))
        arrow.addLine(to: CGPoint(x: x + 6, y: y + 17))
        arrow.addLine(to: CGPoint(x: x + 11, y: y + 27))
        arrow.addLine(to: CGPoint(x: x + 15, y: y + 25))
        arrow.addLine(to: CGPoint(x: x + 10, y: y + 15))
        arrow.addLine(to: CGPoint(x: x + 17, y: y + 15))
        arrow.closeSubpath()
        gc.fill(arrow, with: .color(.black))
        gc.stroke(arrow, with: .color(.white), lineWidth: 1.5)
        if pressed { gc.stroke(Path(ellipseIn: CGRect(x: x - 12, y: y - 12, width: 24, height: 24)), with: .color(Self.productBlue), lineWidth: 3) }
    }

    func button(_ title: String, _ r: CGRect, _ color: Color, pressed: Bool = false) {
        box(r, r.height / 2, fill: pressed ? color.opacity(0.7) : color)
        text(title, r.midX, r.midY, 14, .white, bold: true, anchor: .center)
    }

    // Scenes ----------------------------------------------------------------

    func draw(_ step: Step, _ t: Double) {
        switch step {
        case .connect: connect(t)
        case .handSigns: handSigns(t)
        case .partsAndTries: partsAndTries(t)
        case .productBox: productBox(t)
        case .showProduct: showProduct(t)
        case .sendRoughCut: sendRoughCut(t)
        case .swapTake: swapTake(t)
        case .captions: captions(t)
        }
    }

    private func connect(_ t: Double) {
        let green = Self.tint(.cut)
        let screen = mac(40, 110)
        text("AutoKam", screen.minX + 12, screen.minY + 10, 16, bold: true)
        if t > 0.6 {
            let ready = t > 2.6
            text(ready ? "iPhone connected" : "Waiting for the iPhone\u{2026}", screen.minX + 12, screen.minY + 40, 14,
                 ready ? green : Self.grey, bold: true)
        }
        let p = phone(400, 70, 180, 330)
        if t > 1.6 {
            let ready = t > 2.6
            box(CGRect(x: p.minX + 12, y: p.minY + 16, width: p.width - 24, height: 28), 14, fill: .white)
            dot(p.minX + 28, p.minY + 30, 6, ready ? green : Self.yellow)
            text(ready ? "Studio Mac" : "Looking\u{2026}", p.minX + 40, p.minY + 21, 13, bold: true)
        }
        if t > 2.6 {
            for k in 0 ..< 3 {
                let f = (t * 1.2 + Double(k) / 3).truncatingRemainder(dividingBy: 1)
                dot(lerp(395, 335, f), 205, 4, green)
            }
        }
        text("Green dot with the Mac\u{2019}s name = ready to film.", 20, 440, 17, bold: true)
    }

    private func handSigns(_ t: Double) {
        let order: [GestureAction] = [.start, .cut, .keep]
        let action = order[min(order.count - 1, Int(t / 3))]
        let local = t.truncatingRemainder(dividingBy: 3)
        let p = phone(40, 66, 230, 400)
        person(p.midX - 20, p.minY + 170)
        let corner = CGRect(x: p.maxX - 92, y: p.minY + 14, width: 82, height: 90)
        let inside = local > 0.8
        box(corner, 10, stroke: inside ? Self.tint(action) : .white, width: 3, dash: [8, 6])
        hand(action, lerp(p.maxX + 60, corner.midX, ease(local / 0.8)), corner.midY + 6)
        if inside { ring(corner.insetBy(dx: 8, dy: 12), progress: (local - 0.8) / 1.0, Self.tint(action)) }
        if local >= 1.8 { text("beep beep", p.minX + 16, p.maxY - 40, 16, .white, bold: true) }
        for (j, a) in order.enumerated() {
            let r = CGRect(x: 300, y: 110 + Double(j) * 100, width: 320, height: 80)
            box(r, 14, fill: .white, stroke: a == action ? Self.tint(a) : Self.light, width: a == action ? 4 : 2)
            hand(a, r.minX + 40, r.midY, 30)
            text(a.short, r.minX + 80, r.minY + 14, 18, Self.tint(a), bold: true)
            text(a.title, r.minX + 80, r.minY + 42, 14)
        }
    }

    private func partsAndTries(_ t: Double) {
        let rows: [(String, GestureAction, String)] = [
            ("Part 1 \u{00B7} Try 1", .start, "Goofed? Open hand, try again"),
            ("Part 1 \u{00B7} Try 2", .cut, "Good? Peace sign, on to the next part"),
            ("Part 2 \u{00B7} Try 1", .keep, "Last part good? Thumbs up, done"),
        ]
        let shown = min(2, Int(t / 2.6))
        for j in 0 ... shown {
            let (name, action, line) = rows[j]
            let local = j == shown ? t - Double(j) * 2.6 : 3
            let y = 70 + Double(j) * 120 + (1 - ease(local / 0.5)) * 20
            let r = CGRect(x: 40, y: y, width: 560, height: 96)
            box(r, 16, fill: .white, stroke: Self.tint(action), width: 3)
            box(CGRect(x: r.minX + 16, y: r.minY + 16, width: 120, height: 64), 8, fill: Color(red: 0.55, green: 0.62, blue: 0.68))
            text(name, r.minX + 156, r.minY + 18, 18, bold: true)
            text(line, r.minX + 156, r.minY + 52, 16, Self.tint(action), bold: true)
            hand(action, r.maxX - 44, r.midY, 36)
        }
        if t > 8 { text("Every try is kept. The best one plays in the rough cut.", 40, 440, 16, bold: true) }
    }

    private func productBox(_ t: Double) {
        let p = phone(60, 50, 230, 400)
        person(p.midX, p.minY + 120)
        // Drag the label (move), then the corner (resize).
        let move = ease((t - 0.8) / 1.6), grow = ease((t - 3.2) / 1.6)
        let x = lerp(p.minX + 40, p.minX + 20, move), y = lerp(p.minY + 200, p.minY + 230, move)
        let w = lerp(120, 170, grow), h = lerp(110, 140, grow)
        let zone = CGRect(x: x, y: y, width: w, height: h)
        box(zone, 10, stroke: Self.yellow, width: 3)
        box(CGRect(x: zone.minX, y: zone.minY - 22, width: 74, height: 20), 6, fill: Self.yellow)
        text("Product", zone.minX + 8, zone.minY - 20, 12, bold: true)
        dot(zone.maxX, zone.maxY, 7, Self.yellow)
        let finger = t < 3 ? CGPoint(x: zone.minX + 36, y: zone.minY - 6) : CGPoint(x: zone.maxX + 6, y: zone.maxY + 8)
        text("\u{1F446}", finger.x, finger.y + 14, 30, anchor: .center)
        text("Drag the label to move it.", 330, 170, 18, bold: true)
        text("Drag the corner to resize it.", 330, 210, 18, bold: true)
        text("It locks while you film.", 330, 270, 16, Self.grey)
    }

    private func showProduct(_ t: Double) {
        let p = phone(60, 50, 230, 400)
        person(p.midX, p.minY + 110)
        let zone = CGRect(x: p.minX + 30, y: p.minY + 190, width: 150, height: 150)
        box(zone, 10, stroke: Self.yellow, width: 3)
        // The product rises into the box.
        let rise = ease((t - 0.5) / 1.5)
        let bottle = CGRect(x: zone.midX - 28, y: lerp(p.maxY + 40, zone.minY + 18, rise), width: 56, height: 110)
        box(bottle, 12, fill: Color(red: 0.97, green: 0.93, blue: 0.86), stroke: Self.ink, width: 2)
        box(CGRect(x: bottle.minX + 10, y: bottle.minY + 46, width: 36, height: 22), 2, fill: .white)
        for k in 0 ..< 9 { box(CGRect(x: bottle.minX + 13 + Double(k) * 3.6, y: bottle.minY + 49, width: k % 3 == 0 ? 2 : 1.2, height: 16), 0, fill: .black) }
        text("\u{270A}", bottle.midX, bottle.maxY + 4, 34, anchor: .center)
        if t > 2.6 {
            let found = bottle.insetBy(dx: -8, dy: -8)
            box(found, 10, stroke: Self.productBlue, width: 3)
            if t > 3.4 {
                let label = CGRect(x: found.midX - 70, y: found.maxY + 8, width: 140, height: 26)
                box(label, 13, fill: Self.productBlue)
                text("Glow Serum", label.midX, label.midY, 13, .white, bold: true, anchor: .center)
            }
        }
        text("Hold it inside the yellow box,", 320, 170, 18, bold: true)
        text("label (or barcode) to the camera.", 320, 198, 18, bold: true)
        text("The Mac reads it and names it.", 320, 250, 16, Self.grey)
    }

    private func sendRoughCut(_ t: Double) {
        let screen = mac(60, 60, 520, 340)
        text("AutoKam", screen.minX + 16, screen.minY + 12, 18, bold: true)
        let send = CGRect(x: screen.minX + 16, y: screen.maxY - 56, width: 200, height: 36)
        button("Send rough cut", send, Self.tint(.keep), pressed: t > 1.5 && t < 1.8)
        if t > 2.0 {
            // Final Cut asks once.
            let dialog = CGRect(x: screen.midX - 150, y: screen.minY + 60, width: 300, height: 140)
            if t < 4.0 {
                box(dialog, 12, fill: .white, stroke: Self.light, width: 2)
                text("Final Cut Pro", dialog.minX + 16, dialog.minY + 14, 16, bold: true)
                text("Import the takes and the rough cut?", dialog.minX + 16, dialog.minY + 44, 14)
                button("Confirm", CGRect(x: dialog.maxX - 116, y: dialog.maxY - 46, width: 100, height: 32), Self.tint(.keep),
                       pressed: t > 3.4 && t < 3.7)
            } else {
                for k in 0 ..< 4 {
                    let w = lerp(0, 90, ease((t - 4 - Double(k) * 0.2) / 0.4))
                    box(CGRect(x: screen.minX + 40 + Double(k) * 100, y: screen.minY + 150, width: w, height: 40), 6,
                        fill: [Self.tint(.start), Self.tint(.cut), Self.tint(.keep), Self.productBlue][k].opacity(0.8))
                }
                text("Your rough cut, in order", screen.minX + 40, screen.minY + 110, 16, bold: true)
            }
        }
        let pointerAt: CGPoint = t < 1.6 ? CGPoint(x: lerp(400, send.midX, ease(t / 1.4)), y: lerp(300, send.midY, ease(t / 1.4)))
            : t < 3.6 ? CGPoint(x: lerp(send.midX, screen.midX + 100, ease((t - 2) / 1.2)), y: lerp(send.midY, screen.minY + 176, ease((t - 2) / 1.2)))
            : CGPoint(x: screen.midX + 100, y: screen.minY + 176)
        pointer(pointerAt.x, pointerAt.y, pressed: (t > 1.5 && t < 1.8) || (t > 3.4 && t < 3.7))
        text("One click, one Confirm.", 60, 440, 17, bold: true)
    }

    private func swapTake(_ t: Double) {
        let screen = mac(40, 40, 560, 360)
        text("Final Cut Pro \u{00B7} timeline", screen.minX + 16, screen.minY + 12, 15, bold: true)
        let parts = [Self.tint(.start), Self.tint(.cut), Self.tint(.keep)]
        for (k, color) in parts.enumerated() {
            let r = CGRect(x: screen.minX + 30 + Double(k) * 170, y: screen.maxY - 90, width: 160, height: 44)
            let selected = k == 1 && t > 1.0
            box(r, 6, fill: color.opacity(0.75), stroke: selected ? Self.yellow : nil, width: 4)
            text("Part \(k + 1)", r.minX + 10, r.minY + 12, 14, .white, bold: true)
        }
        if t > 1.8 && t < 2.6 {
            box(CGRect(x: screen.midX - 30, y: screen.minY + 70, width: 60, height: 60), 10, fill: Self.ink)
            text("Y", screen.midX, screen.minY + 100, 30, .white, bold: true, anchor: .center)
        }
        if t > 2.6 {
            let panel = CGRect(x: screen.midX - 170, y: screen.minY + 50, width: 340, height: 150)
            box(panel, 12, fill: .white, stroke: Self.light, width: 2)
            text("Audition \u{00B7} Part 2", panel.minX + 14, panel.minY + 10, 14, bold: true)
            let pick = t > 4.2 ? 0 : 1
            for k in 0 ..< 3 {
                let r = CGRect(x: panel.minX + 14 + Double(k) * 108, y: panel.minY + 42, width: 96, height: 60)
                box(r, 6, fill: Color(red: 0.55, green: 0.62, blue: 0.68), stroke: k == pick ? Self.yellow : nil, width: 4)
                text("Try \(k + 1)", r.midX, r.midY, 13, .white, bold: true, anchor: .center)
            }
            button("Done", CGRect(x: panel.maxX - 84, y: panel.maxY - 40, width: 70, height: 28), Self.tint(.keep), pressed: t > 5.4 && t < 5.7)
            if t > 5.7 { text("Try 1 now plays in Part 2.", panel.minX + 14, panel.maxY - 34, 13, Self.tint(.cut), bold: true) }
        }
        let target: CGPoint = t < 1.0 ? CGPoint(x: 420, y: 420) : t < 3.6 ? CGPoint(x: screen.minX + 280, y: screen.maxY - 68)
            : t < 4.4 ? CGPoint(x: screen.midX - 110, y: screen.minY + 122) : CGPoint(x: screen.midX + 130, y: screen.minY + 186)
        pointer(target.x, target.y, pressed: (t > 0.9 && t < 1.2) || (t > 4.1 && t < 4.4) || (t > 5.4 && t < 5.7))
        text("Click a part, press Y, pick a try, Done.", 40, 440, 17, bold: true)
    }

    private func captions(_ t: Double) {
        let screen = mac(40, 40, 560, 360)
        text("Final Cut Pro", screen.minX + 16, screen.minY + 12, 15, bold: true)
        if t > 0.6 && t < 3.4 {
            let menu = CGRect(x: screen.minX + 16, y: screen.minY + 36, width: 160, height: 104)
            box(menu, 6, fill: .white, stroke: Self.light, width: 1)
            text("File", menu.minX + 10, menu.minY + 6, 13, bold: true)
            text("Import  \u{203A}", menu.minX + 10, menu.minY + 34, 13, t > 1.2 ? Self.productBlue : Self.ink, bold: t > 1.2)
            if t > 1.4 {
                let sub = CGRect(x: menu.maxX, y: menu.minY + 28, width: 120, height: 64)
                box(sub, 6, fill: .white, stroke: Self.light, width: 1)
                text("Media\u{2026}", sub.minX + 10, sub.minY + 8, 13)
                text("Captions\u{2026}", sub.minX + 10, sub.minY + 34, 13, t > 2.0 ? Self.productBlue : Self.ink, bold: t > 2.0)
            }
        }
        if t > 3.4 && t < 4.6 {
            let file = CGRect(x: screen.midX - 150, y: screen.minY + 80, width: 300, height: 80)
            box(file, 10, fill: .white, stroke: Self.light, width: 2)
            text("Part 1 \u{00B7} Try 2.srt", file.minX + 16, file.minY + 14, 15, bold: true)
            button("Import", CGRect(x: file.maxX - 96, y: file.maxY - 38, width: 80, height: 28), Self.tint(.keep), pressed: t > 4.2)
        }
        let video = CGRect(x: screen.minX + 30, y: screen.maxY - 80, width: 480, height: 40)
        box(video, 6, fill: Self.tint(.cut).opacity(0.75))
        if t > 4.6 {
            for k in 0 ..< 5 {
                let w = lerp(0, 82, ease((t - 4.6 - Double(k) * 0.12) / 0.3))
                box(CGRect(x: video.minX + Double(k) * 96, y: video.minY - 34, width: w, height: 26), 4, fill: Color(red: 0.6, green: 0.4, blue: 0.85))
            }
            text("Captions", video.minX, video.minY - 56, 13, Self.grey, bold: true)
        }
        text("One caption file per video.", 40, 440, 17, bold: true)
    }
}
