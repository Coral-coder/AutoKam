#if os(iOS)
import SwiftUI

/// The focus target. Green on a face (automatic), white on the middle of the frame or a tapped
/// point, yellow while the lens is moving.
struct FocusReticle: View {
    @ObservedObject var focus: FocusTracker

    var body: some View {
        GeometryReader { _ in
            if let rect = focus.rect {
                let color: Color = focus.adjusting ? .yellow
                    : focus.mode == .face ? .green
                    : focus.mode == .object ? .cyan : .white
                ZStack(alignment: .topLeading) {
                    FocusBrackets()
                        .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .shadow(color: .black.opacity(0.5), radius: 2)
                    if focus.mode == .object {
                        Text("OBJECT")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(color)
                            .offset(x: 4, y: -14)
                    } else if focus.mode == .manual {
                        Text("AF")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(color)
                            .offset(x: 4, y: -14)
                    }
                }
                .frame(width: rect.width, height: rect.height)
                .scaleEffect(focus.adjusting ? 1.1 : 1)
                .position(x: rect.midX, y: rect.midY)
                .animation(.easeOut(duration: 0.2), value: rect)
                .animation(.easeInOut(duration: 0.25), value: focus.adjusting)
            }
        }
    }
}

/// The box where one-hand gestures are read. Lights up when a hand is in it. Drag it to move
/// it; drag the round handle to resize it.
struct GestureZone: View {
    let rect: CGRect
    let active: Bool
    var onChange: (CGRect) -> Void

    @State private var move = CGSize.zero
    @State private var resize = CGSize.zero

    var body: some View {
        GeometryReader { geo in
            let handleOnLeft = rect.midX > geo.size.width / 2
            let shown = current(handleOnLeft: handleOnLeft)
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 14)
                    .fill(active ? Color.green.opacity(0.18) : Color.white.opacity(0.001))
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(active ? Color.green : Color.white.opacity(0.7),
                                  style: StrokeStyle(lineWidth: active ? 3 : 2, dash: active ? [] : [8, 6]))
                Text(active ? "HAND SEEN" : "GESTURES HERE")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(active ? Color.green : Color.white)
                    .shadow(color: .black.opacity(0.6), radius: 1)
                    .padding(.top, 6)
            }
            .frame(width: shown.width, height: shown.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { move = $0.translation }
                    .onEnded { value in
                        move = .zero
                        onChange(rect.offsetBy(dx: value.translation.width, dy: value.translation.height))
                    }
            )
            .overlay(alignment: handleOnLeft ? .bottomLeading : .bottomTrailing) {
                Circle()
                    .fill(Color.white)
                    .frame(width: 22, height: 22)
                    .overlay(Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 10, weight: .bold)).foregroundStyle(.black))
                    .shadow(radius: 2)
                    .offset(x: handleOnLeft ? -8 : 8, y: 8)
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { resize = $0.translation }
                            .onEnded { _ in
                                let final = current(handleOnLeft: handleOnLeft)
                                resize = .zero
                                onChange(final)
                            }
                    )
            }
            .position(x: shown.midX, y: shown.midY)
            .animation(.easeOut(duration: 0.15), value: active)
        }
    }

    private func current(handleOnLeft: Bool) -> CGRect {
        var r = rect.offsetBy(dx: move.width, dy: move.height)
        if handleOnLeft {
            r.origin.x += resize.width
            r.size.width -= resize.width
        } else {
            r.size.width += resize.width
        }
        r.size.height += resize.height
        r.size.width = max(r.size.width, 70)
        r.size.height = max(r.size.height, 70)
        return r
    }
}

/// The product box: only things held up inside it count as products. Only its label (drag to
/// move) and corner handle (drag to resize) take touches, so tap-to-focus still works inside
/// it. Locked while recording.
struct ProductZone: View {
    let rect: CGRect
    let locked: Bool
    var onChange: (CGRect) -> Void

    @State private var move = CGSize.zero
    @State private var resize = CGSize.zero
    private let tint = Color(red: 1.0, green: 0.8, blue: 0.2)

    var body: some View {
        let shown = current
        ZStack {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(tint.opacity(locked ? 0.45 : 0.9), style: StrokeStyle(lineWidth: 2, dash: [10, 6]))
                .frame(width: shown.width, height: shown.height)
                .position(x: shown.midX, y: shown.midY)
                .allowsHitTesting(false)
            Label("PRODUCTS HERE", systemImage: locked ? "shippingbox" : "arrow.up.and.down.and.arrow.left.and.right")
                .font(.system(size: 10, weight: .heavy))
                .foregroundStyle(.black)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(tint.opacity(locked ? 0.5 : 0.95), in: Capsule())
                .position(x: shown.midX, y: shown.minY)
                .allowsHitTesting(!locked)
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { move = $0.translation }
                        .onEnded { value in
                            move = .zero
                            onChange(rect.offsetBy(dx: value.translation.width, dy: value.translation.height))
                        }
                )
            if !locked {
                Circle()
                    .fill(tint)
                    .frame(width: 24, height: 24)
                    .overlay(Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 10, weight: .bold)).foregroundStyle(.black))
                    .shadow(radius: 2)
                    .position(x: shown.maxX, y: shown.maxY)
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { resize = $0.translation }
                            .onEnded { _ in
                                let final = current
                                resize = .zero
                                onChange(final)
                            }
                    )
            }
        }
        .animation(.easeOut(duration: 0.15), value: locked)
    }

    private var current: CGRect {
        var r = rect.offsetBy(dx: move.width, dy: move.height)
        r.size.width = max(r.size.width + resize.width, 80)
        r.size.height = max(r.size.height + resize.height, 80)
        return r
    }
}

/// Four corner brackets.
struct FocusBrackets: Shape {
    func path(in rect: CGRect) -> Path {
        let l = min(rect.width, rect.height) * 0.25
        var p = Path()
        // top-left
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + l)); p.addLine(to: CGPoint(x: rect.minX, y: rect.minY)); p.addLine(to: CGPoint(x: rect.minX + l, y: rect.minY))
        // top-right
        p.move(to: CGPoint(x: rect.maxX - l, y: rect.minY)); p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY)); p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + l))
        // bottom-right
        p.move(to: CGPoint(x: rect.maxX, y: rect.maxY - l)); p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY)); p.addLine(to: CGPoint(x: rect.maxX - l, y: rect.maxY))
        // bottom-left
        p.move(to: CGPoint(x: rect.minX + l, y: rect.maxY)); p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY)); p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - l))
        return p
    }
}

/// Stereo level meter (−60 to 0 dBFS) with peak hold. A mono mic shows on both bars.
struct VUMeter: View {
    @ObservedObject var meter: AudioMeter

    var body: some View {
        let silent = AudioMeter.Channel(average: -160, peak: -160)
        let left = meter.channels.first ?? silent
        let right = meter.channels.count >= 2 ? meter.channels[1] : left
        VStack(spacing: 5) {
            HStack(alignment: .bottom, spacing: 4) {
                VUBar(level: left)
                VUBar(level: right)
            }
            .frame(width: 30, height: 190)
            Text(meter.isStereo ? "L  R" : "MONO")
                .font(.system(size: 9, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
        }
        .padding(6)
        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
        .allowsHitTesting(false)
    }
}

private struct VUBar: View {
    let level: AudioMeter.Channel

    private func fraction(_ db: Float) -> CGFloat {
        CGFloat(min(1, max(0, (db + 60) / 60)))
    }

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.15))
                LinearGradient(stops: [
                    .init(color: .green, location: 0),
                    .init(color: .green, location: 0.7),
                    .init(color: .yellow, location: 0.85),
                    .init(color: .red, location: 1),
                ], startPoint: .bottom, endPoint: .top)
                .mask(alignment: .bottom) {
                    Rectangle().frame(height: h * fraction(level.average))
                }
                Rectangle()
                    .fill(level.peak > -3 ? Color.red : Color.white)
                    .frame(height: 2)
                    .offset(y: -h * fraction(level.peak))
                    .opacity(level.peak > -60 ? 1 : 0)
            }
            .clipShape(RoundedRectangle(cornerRadius: 3))
        }
        // No animation: each reading is drawn as it comes (4 to 10 a second).
    }
}

/// Which microphone is recording: green when it's the external one. Watches only the mic,
/// not the sound level, so it doesn't redraw with the meter.
struct MicChip: View {
    @ObservedObject var mic: MicRoute

    var body: some View {
        let detail = mic.isExternal ? (mic.isStereo ? " · stereo" : " · mono") : ""
        Label(mic.micName + detail, systemImage: mic.isExternal ? "mic.fill" : "iphone")
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(mic.isExternal ? Color.green.opacity(0.8) : Color.black.opacity(0.5), in: Capsule())
            .foregroundStyle(.white)
    }
}
#endif

#if os(iOS)
import CoreMotion

/// The one motion sensor connection for the whole app (iOS wants only one).
enum PhoneMotion {
    static let shared = CMMotionManager()
}

/// How far the phone is tilted off level (roll), whichever way it's held.
final class LevelMeter: ObservableObject {
    /// Degrees off level; nil when the phone is lying flat and roll means nothing, or while the
    /// line is hidden during a take.
    @Published private(set) var degrees: Double?
    private let motion = PhoneMotion.shared
    private var smoothed: Double?
    /// During a take: the line isn't drawn, the tilt is read 5 times a second, and the line
    /// comes back only if the phone is turned to another side or tilts more than 3 degrees
    /// from where it was when filming started.
    private var hidden = false
    private var reference: (side: Int, off: Double)?

    /// Shows the line, reading the tilt 30 times a second.
    func start() {
        hidden = false
        reference = nil
        run(every: 1.0 / 30)
    }

    /// For takes: hides the line but keeps watching (5 a second) for the phone being moved.
    func hideUntilMoved() {
        hidden = true
        reference = nil
        smoothed = nil
        if degrees != nil { degrees = nil }
        run(every: 1.0 / 5)
    }

    private func run(every interval: TimeInterval) {
        guard motion.isDeviceMotionAvailable else { return }
        if motion.isDeviceMotionActive {
            if abs(motion.deviceMotionUpdateInterval - interval) < 0.001 { return }
            motion.stopDeviceMotionUpdates()
        }
        motion.deviceMotionUpdateInterval = interval
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            // A reading already queued when the updates were stopped is dropped.
            guard let self, self.motion.isDeviceMotionActive, let g = data?.gravity else { return }
            if abs(g.z) > 0.9 {
                if self.degrees != nil { self.degrees = nil; self.smoothed = nil }
                return
            }
            // Direction of gravity on the screen, then how far it is from the nearest
            // straight down (portrait, upside down, or either landscape).
            let angle = atan2(g.y, g.x) * 180 / .pi
            var off = angle.truncatingRemainder(dividingBy: 90)
            if off > 45 { off -= 90 } else if off < -45 { off += 90 }
            if self.hidden {
                let side = Int(((angle - off) / 90).rounded())
                guard let reference = self.reference else {
                    self.reference = (side, off)
                    return
                }
                // Still where it was: keep the line off the screen.
                guard side != reference.side || abs(off - reference.off) > 3 else { return }
                self.start()
                return
            }
            let value = self.smoothed.map { $0 * 0.75 + off * 0.25 } ?? off
            self.smoothed = value
            if let current = self.degrees, abs(current - value) < 0.1 { return }
            self.degrees = value
        }
    }

    /// Stops reading the tilt and takes the line off the screen. Used when the line is
    /// switched off.
    func stop() {
        motion.stopDeviceMotionUpdates()
        hidden = false
        reference = nil
        smoothed = nil
        if degrees != nil { degrees = nil }
    }
}

/// A horizon line across the middle of the frame: it stays parallel to the real horizon and
/// turns green when the phone is level.
struct LevelIndicator: View {
    @ObservedObject var level: LevelMeter

    var body: some View {
        if let degrees = level.degrees {
            let isLevel = abs(degrees) < 0.7
            let color: Color = isLevel ? .green : .white
            ZStack {
                // Fixed marks: where level is.
                HStack {
                    Capsule().fill(color.opacity(0.9)).frame(width: 26, height: 3)
                    Spacer()
                    Capsule().fill(color.opacity(0.9)).frame(width: 26, height: 3)
                }
                .frame(width: 260)
                // The real horizon.
                Capsule()
                    .fill(color)
                    .frame(width: 180, height: isLevel ? 3 : 2)
                    .rotationEffect(.degrees(isLevel ? 0 : -degrees))
                    .shadow(color: .black.opacity(0.5), radius: 1)
                Text(isLevel ? "LEVEL" : String(format: "%.1f°", abs(degrees)))
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(color)
                    .shadow(color: .black.opacity(0.6), radius: 1)
                    .offset(y: 16)
            }
            .allowsHitTesting(false)
        }
    }
}
#endif
