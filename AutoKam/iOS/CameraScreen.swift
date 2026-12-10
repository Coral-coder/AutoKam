#if os(iOS)
import SwiftUI
import AVFoundation
import AVKit

final class PreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let onLayer: (AVCaptureVideoPreviewLayer) -> Void

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.backgroundColor = .black
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspect // show exactly what's recorded
        let layer = view.previewLayer
        DispatchQueue.main.async { onLayer(layer) }
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {}
}

/// Shows what's in HandState and redraws only its own content when that changes (up to 4
/// times a second), not the whole camera screen.
struct HandReader<Content: View>: View {
    @ObservedObject var hand: HandState
    @ViewBuilder var content: (HandState) -> Content

    var body: some View { content(hand) }
}

struct CameraScreen: View {
    @ObservedObject var model: CameraAppModel
    @ObservedObject var link: PhoneLink
    @ObservedObject var store: TakeStore
    @State private var showSettings = false
    @State private var showManual = false
    @State private var showTakes = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            // The iPhone's own buttons start and stop filming (touches pass through it).
            CaptureButtons(enabled: model.cameraReady) { model.mediaControl(.playPause) }
            // A Bluetooth remote or keyboard: Left redoes the take, Right goes to the next part,
            // Return starts and stops (touches pass through it; text fields still get keys).
            KeyRemote { model.mediaControl($0) }
            CameraPreview(session: model.camera.session) { layer in
                model.attachPreview(layer)
            }
            .ignoresSafeArea()
            .onTapGesture(coordinateSpace: .local) { location in
                model.focusTap(at: location)
            }
            .onLongPressGesture(minimumDuration: 0.6) {
                model.resetFocus()
            }

            if model.settings.showProductBox, let box = model.productBox, box.rect.width > 0 {
                let color: Color = box.known ? Color(red: 0.25, green: 0.6, blue: 1.0) : Color(red: 1.0, green: 0.35, blue: 0.7)
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(color, lineWidth: 3)
                        .frame(width: box.rect.width, height: box.rect.height)
                        .position(x: box.rect.midX, y: box.rect.midY)
                    if box.labelled, let name = box.name {
                        Text(name)
                            .font(.footnote.weight(.semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(color.opacity(0.9), in: Capsule())
                            .foregroundStyle(.white)
                            .frame(maxWidth: max(box.rect.width * 1.6, 220))
                            .position(x: box.rect.midX, y: box.rect.maxY + 24)
                    }
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .animation(.easeInOut(duration: 0.2), value: box)
            }

            if let spot = model.whiteSpotOnScreen {
                ZStack {
                    Circle().stroke(Color.black.opacity(0.6), lineWidth: 4)
                    Circle().stroke(model.whiteSpotProblem == nil ? Color.white : Color.orange, lineWidth: 2)
                    Text("W").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                        .shadow(color: .black, radius: 1)
                }
                .frame(width: 26, height: 26)
                .position(spot)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
            if model.pickingWhiteSpot {
                VStack {
                    Text("Tap something white or grey in the picture")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(Color.black.opacity(0.75), in: Capsule())
                        .foregroundStyle(.white)
                        .padding(.top, 70)
                    Spacer()
                }
                .allowsHitTesting(false)
            }

            if model.settings.showFocusTarget {
                FocusReticle(focus: model.focus)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            if model.settings.showLevel {
                LevelIndicator(level: model.level)
            }

            if let productZone = model.productZoneScreenRect {
                ProductZone(rect: productZone, locked: model.isRecording) { newRect in
                    model.setProductZone(newRect)
                }
                .ignoresSafeArea()
            }

            if let zone = model.zoneScreenRect {
                HandReader(hand: model.hand) { hand in
                    GestureZone(rect: zone, active: hand.inZone || hand.progress != nil) { newRect in
                        model.setZone(newRect)
                    }
                }
                .ignoresSafeArea()
            }

            if model.isRecording {
                Rectangle()
                    .strokeBorder(Color.red, lineWidth: 6)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
            if let flash = model.flashColor {
                flash.opacity(0.35).ignoresSafeArea().allowsHitTesting(false)
            }

            GeometryReader { geo in
                if geo.size.width > geo.size.height {
                    // Landscape: controls run down the right-hand side.
                    HStack(spacing: 12) {
                        VStack(spacing: 10) {
                            topBar
                            if model.settings.showGestureBar { gestureStrip }
                            noticeView
                            middle
                            toastView
                        }
                        controls(vertical: true)
                            .frame(width: 84)
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                } else {
                    VStack(spacing: 12) {
                        topBar
                        if model.settings.showGestureBar { gestureStrip }
                        noticeView
                        middle
                        toastView
                        controls(vertical: false)
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }
            }

            if model.accessDenied {
                permissionMessage
            }

            if let alert = model.dropAlert {
                dropAlertView(alert)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.phase)
        .animation(.easeInOut(duration: 0.2), value: model.dropAlert)
        .animation(.easeInOut(duration: 0.2), value: model.toast)
        .statusBarHidden()
        .onAppear { model.start() }
        .sheet(isPresented: $showSettings) {
            SettingsView(model: model, link: link, store: store)
        }
        .sheet(isPresented: $showTakes) {
            TakesView(model: model, store: store)
        }
        .sheet(isPresented: $showManual) {
            ManualView { model.showWalkthrough = true }
        }
        .fullScreenCover(isPresented: $model.showWalkthrough) {
            WalkthroughView { model.walkthroughDone() }
        }
    }

    // MARK: - Pieces

    private var noticeView: some View {
        VStack(spacing: 6) {
            if let debug = model.gestureDebugText {
                Text(debug)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(.white)
            }
            HStack(spacing: 6) {
                if model.settings.showMicChip { MicChip(mic: model.meter.route) }
                if model.settings.showStorage, let storage = model.storage {
                    Label("\(StorageText.size(storage.freeBytes)) \u{00B7} \(StorageText.time(storage.secondsLeft))", systemImage: "internaldrive")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .lineLimit(1)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(storage.secondsLeft < 180 ? Color.red.opacity(0.9)
                                    : storage.secondsLeft < 600 ? Color.orange.opacity(0.9) : Color.black.opacity(0.5), in: Capsule())
                        .foregroundStyle(.white)
                }
                if let mode = model.activeMode {
                    Text(mode.label)
                        .font(.caption.weight(.bold).monospacedDigit())
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Color.black.opacity(0.5), in: Capsule())
                        .foregroundStyle(.white)
                }
            }
            if let warning = model.audioWarning {
                Button { model.dismissWarning() } label: {
                    Label(warning, systemImage: "mic.badge.xmark")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Color.yellow.opacity(0.9), in: Capsule())
                        .foregroundStyle(.black)
                }
                .transition(.opacity)
            }
            if let notice = model.versionNotice {
                Button { model.openTestFlight() } label: {
                    Label(notice, systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                        .font(.footnote.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Color.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(.white)
                }
            } else if model.updateAvailable, model.phase != .recording {
                Button { model.openTestFlight() } label: {
                    Label("A newer AutoKam is ready \u{2014} tap to update in TestFlight", systemImage: "arrow.down.circle.fill")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Color.blue.opacity(0.85), in: Capsule())
                        .foregroundStyle(.white)
                }
            }
            if let notice = model.turnNotice {
                Button { model.fixScreenTurn() } label: {
                    Label(notice, systemImage: "rotate.right.fill")
                        .font(.footnote.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Color.orange.opacity(0.9), in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(.white)
                }
            }
            if let notice = model.colourNotice {
                Label(notice, systemImage: "paintpalette.fill")
                    .font(.footnote.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.purple.opacity(0.85), in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.white)
            }
            if let line = model.repeatNotice {
                VStack(spacing: 4) {
                    Label("The last take has a line said twice", systemImage: "arrow.uturn.backward.circle.fill")
                        .font(.headline)
                    Text("\u{201C}\(line)\u{201D}")
                        .font(.footnote)
                        .lineLimit(2)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(GestureAction.start.tint.opacity(0.95), in: RoundedRectangle(cornerRadius: 14))
                .foregroundStyle(.white)
                .transition(.opacity)
            }
            if let notice = model.sidewaysNotice {
                Label(notice, systemImage: "rectangle.portrait.rotate")
                    .font(.footnote.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.orange.opacity(0.9), in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.white)
                    .transition(.opacity)
            }
            cameraNoticeView
        }
        .animation(.easeInOut(duration: 0.2), value: model.audioWarning)
        .animation(.easeInOut(duration: 0.2), value: model.sidewaysNotice)
        .animation(.easeInOut(duration: 0.2), value: model.repeatNotice)
    }

    /// Countdown, the big "gesture recognised" pop-up, and the VU meter on the right.
    private var middle: some View {
        ZStack {
            if let notes = model.currentNotes {
                VStack {
                    notesView(notes)
                        .movable($model.settings.notesOffset)
                    Spacer(minLength: 0)
                }
            }
            VStack {
                Spacer()
                countdownView
                Spacer()
            }
            if model.recognized == nil {
                HandReader(hand: model.hand) { hand in
                    if let seen = hand.progress {
                        // Seen — hold it a beat. Appears the instant the phone spots the hand.
                        ZStack {
                            Circle()
                                .stroke(Color.white.opacity(0.25), lineWidth: 8)
                            Circle()
                                .trim(from: 0, to: CGFloat(seen.progress))
                                .stroke(Color.green, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Text(model.settings.gestureMode == .bothHands ? seen.gesture.emoji + seen.gesture.emoji : seen.gesture.emoji)
                                .font(.system(size: model.settings.gestureMode == .bothHands ? 44 : 64))
                        }
                        .frame(width: 130, height: 130)
                        .background(Color.black.opacity(0.55), in: Circle())
                        .transition(.opacity)
                    }
                }
            }
            if let recognized = model.recognized {
                VStack(spacing: 4) {
                    ZStack(alignment: .bottomTrailing) {
                        Text(recognized.gesture.emoji)
                            .font(.system(size: 96))
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 40))
                            .foregroundStyle(.white, .green)
                    }
                    Text(recognized.action)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 28).padding(.vertical, 16)
                .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 28))
                .transition(.scale(scale: 0.6).combined(with: .opacity))
                .id(recognized.id)
            }
            HStack {
                Spacer()
                if model.settings.showVUMeter { VUMeter(meter: model.meter) }
            }
        }
        .frame(maxHeight: .infinity)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: model.recognized)
    }

    /// A take lost 5 or more frames and was stopped. Nothing films until OK (here or on the Mac).
    private func dropAlertView(_ alert: CameraAppModel.DropAlert) -> some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.yellow)
                Text("Take \(alert.take) lost \(alert.frames) frames")
                    .font(.title2.weight(.bold))
                Text("It was stopped and saved. Nothing films until you tap OK.")
                    .font(.body)
                    .multilineTextAlignment(.center)
                Button {
                    model.acknowledgeDrops()
                } label: {
                    Text("OK")
                        .font(.title3.weight(.bold))
                        .frame(minWidth: 140)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(.yellow)
                .foregroundStyle(.black)
            }
            .foregroundStyle(.white)
            .padding(28)
            .frame(maxWidth: 420)
            .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 20))
            .padding()
        }
        .transition(.opacity)
    }

    @ViewBuilder
    private var cameraNoticeView: some View {
        if let notice = model.cameraNotice ?? model.heatNotice {
            Button { model.resumeCamera() } label: {
                Label(notice, systemImage: notice.hasPrefix("On a call") ? "phone.fill"
                      : notice.hasPrefix("iPhone is") ? "thermometer.high" : "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.orange.opacity(0.85), in: Capsule())
                    .foregroundStyle(.white)
            }
        }
    }

    @ViewBuilder
    private var countdownView: some View {
        if case let .countdown(n) = model.phase {
            Text("\(n)")
                .font(.system(size: 160, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .shadow(radius: 12)
                .transition(.scale)
                .id(n)
        }
    }

    @ViewBuilder
    private var toastView: some View {
        if let toast = model.toast {
            Text(toast.text)
                .font(.headline)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Color.black.opacity(0.55), in: Capsule())
                .foregroundStyle(toast.color)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var orientationButton: some View {
        Button { model.cycleOrientation() } label: {
            HStack(spacing: 5) {
                Image(systemName: model.orientationMode == .auto
                      ? (model.recordsLandscape ? "rectangle" : "rectangle.portrait")
                      : model.orientationMode.symbol)
                Text(model.orientationMode == .auto
                     ? "Auto · \(model.recordsLandscape ? "16:9" : "9:16")"
                     : model.orientationMode.shortLabel)
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.black.opacity(0.55), in: Capsule())
        }
        .foregroundStyle(.white)
        .disabled(model.phase != .idle)
    }

    private var topBar: some View {
        HStack(alignment: .top) {
            Button { showSettings = true } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(link.isConnected ? Color.green : (link.connectingName != nil ? Color.yellow : Color.gray))
                        .frame(width: 9, height: 9)
                    Text(link.connectedName ?? (link.connectingName.map { "Connecting to \($0)…" } ?? "Looking for your Mac…"))
                        .lineLimit(1)
                }
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Color.black.opacity(0.55), in: Capsule())
            }
            .foregroundStyle(.white)

            orientationButton

            Button { showManual = true } label: {
                Image(systemName: "questionmark.circle")
                    .font(.title3)
                    .padding(6)
                    .background(Color.black.opacity(0.55), in: Circle())
            }
            .foregroundStyle(.white)

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 6) {
                    if model.phase == .idle {
                        Button { model.changeSegment(by: -1) } label: { Image(systemName: "chevron.left") }
                            .disabled(model.segment <= 1)
                    }
                    Text(String(format: "Seg %02d · Take %02d", model.segment, model.segmentTake))
                        .font(.headline.monospacedDigit())
                    if model.phase == .idle {
                        Button { model.changeSegment(by: 1) } label: { Image(systemName: "chevron.right") }
                    }
                }
                if model.isRecording, let start = model.recordingStart {
                    TimelineView(.periodic(from: start, by: 0.5)) { context in
                        Text(Self.format(context.date.timeIntervalSince(start)))
                            .font(.subheadline.monospacedDigit().weight(.bold))
                            .foregroundStyle(.red)
                    }
                } else if !model.sessionName.isEmpty {
                    Text(model.sessionName)
                        .font(.caption)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    /// Her notes for the part she's on, big enough to read from where she stands.
    private func notesView(_ notes: (part: Int, of: Int, text: String)) -> some View {
        let size = model.settings.notesSize
        return VStack(alignment: .leading, spacing: 4) {
            Text("Part \(notes.part) of \(notes.of)")
                .font(.system(size: max(13, size * 0.45), weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
            Text(notes.text)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.35)
        }
        .padding(12)
        .frame(maxWidth: model.settings.notesWidth, maxHeight: 300, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
        .contentShape(RoundedRectangle(cornerRadius: 14))
    }

    /// The hand-sign cheat sheet: each sign in its own colour (the same colours as the manual
    /// and the Mac), with what it does right now. Tap to pause hand signs.
    private var gestureStrip: some View {
        Button { model.toggleGestures() } label: {
            // Only this redraws as a sign is held (HandState), not the whole screen.
            HandReader(hand: model.hand) { hand in
                if model.settings.gesturesEnabled, model.settings.cheatSheetIconsOnly {
                    let signs = HandGesture.allCases.filter { model.isGestureOn($0) }
                    let emoji: CGFloat = [26, 40, 54][min(model.settings.cheatSheetSize, 2)]
                    HStack(spacing: 8) {
                        ForEach(signs, id: \.self) { gesture in
                            let active = hand.progress?.gesture == gesture
                            ZStack {
                                Circle().fill(model.action(for: gesture).tint.opacity(active ? 1 : 0.85))
                                Circle()
                                    .trim(from: 0, to: CGFloat(active ? (hand.progress?.progress ?? 0) : 0))
                                    .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                                Text(gesture.emoji).font(.system(size: emoji))
                            }
                            .frame(width: emoji * 1.6, height: emoji * 1.6)
                            .accessibilityLabel(label(for: gesture))
                        }
                    }
                } else if model.settings.gesturesEnabled {
                    let signs = HandGesture.allCases.filter { model.isGestureOn($0) }
                    let big = model.settings.cheatSheetSize
                    let columns = big > 0 ? 1 : (signs.count > 2 ? 2 : max(signs.count, 1))
                    let emoji: CGFloat = [15, 30, 44][min(big, 2)]
                    let ringSize: CGFloat = [28, 46, 64][min(big, 2)]
                    let labelFont: Font = [Font.caption.weight(.bold), .title3.weight(.bold), .title.weight(.heavy)][min(big, 2)]
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6) {
                        ForEach(signs, id: \.self) { gesture in
                            let action = model.action(for: gesture)
                            let active = hand.progress?.gesture == gesture
                            HStack(spacing: 6) {
                                ZStack {
                                    Circle()
                                        .trim(from: 0, to: CGFloat(active ? (hand.progress?.progress ?? 0) : 0))
                                        .stroke(Color.white, style: StrokeStyle(lineWidth: big > 0 ? 4 : 3, lineCap: .round))
                                        .rotationEffect(.degrees(-90))
                                        .frame(width: ringSize, height: ringSize)
                                    Text(model.settings.gestureMode == .bothHands ? gesture.emoji + gesture.emoji : gesture.emoji)
                                        .font(.system(size: active ? emoji * 1.15 : emoji))
                                }
                                Text(label(for: gesture))
                                    .font(labelFont)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, big > 0 ? 12 : 8).padding(.vertical, big > 0 ? 5 : 3)
                            .background(action.tint.opacity(active ? 1 : 0.85), in: Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(active ? 0.9 : 0), lineWidth: 2))
                        }
                    }
                    .frame(maxWidth: model.settings.cheatSheetSize > 0 ? 560 : 380)
                } else {
                    Label("Hand signs paused \u{2014} tap to turn on", systemImage: "hand.raised.slash")
                        .font(.caption.weight(.semibold))
                        .padding(.vertical, 6)
                        .padding(.horizontal, 12)
                        .background(Color.black.opacity(0.55), in: Capsule())
                }
            }
        }
        .foregroundStyle(.white)
        .movable($model.settings.cheatSheetOffset)
    }

    private func label(for gesture: HandGesture) -> String {
        let action = model.action(for: gesture)
        if action == .start { return model.isRecording ? "Redo this part" : "Start" }
        if action == .cut { return model.settings.peaceWaits ? "Next part, then wait" : "Next part, keep going" }
        return action.short
    }

    private func controls(vertical: Bool) -> some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            Button { showTakes = true } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "film.stack")
                        .font(.title2)
                        .frame(width: 56, height: 56)
                        .background(Color.black.opacity(0.55), in: Circle())
                    if store.pendingCount > 0 {
                        Text("\(store.pendingCount)")
                            .font(.caption2.bold())
                            .padding(5)
                            .background(Color.orange, in: Circle())
                    }
                }
            }

            Spacer()

            if model.isRecording {
                Button { model.retake() } label: {
                    Label("Retake", systemImage: "arrow.counterclockwise")
                        .labelStyle(.iconOnly)
                        .font(.title2)
                        .frame(width: 56, height: 56)
                        .background(Color.black.opacity(0.55), in: Circle())
                }
                Spacer()
            }

            Button { model.recordButtonTapped() } label: {
                ZStack {
                    Circle().stroke(Color.white, lineWidth: 5).frame(width: 82, height: 82)
                    if model.isRecording {
                        RoundedRectangle(cornerRadius: 8).fill(Color.red).frame(width: 34, height: 34)
                    } else {
                        Circle().fill(Color.red).frame(width: 66, height: 66)
                    }
                }
            }
            .disabled(!model.cameraReady)

            Spacer()

            Button {
                if model.isRecording { model.stopTake(good: true) } else { model.markLastGood() }
            } label: {
                Image(systemName: "hand.thumbsup.fill")
                    .font(.title2)
                    .frame(width: 56, height: 56)
                    .background(Color.black.opacity(0.55), in: Circle())
            }

            if !model.isRecording {
                Spacer()
                Button { model.flipCamera() } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.camera")
                        .font(.title2)
                        .frame(width: 56, height: 56)
                        .background(Color.black.opacity(0.55), in: Circle())
                }
                .disabled(model.phase != .idle)
            }
        }
        .foregroundStyle(.white)
    }

    private var permissionMessage: some View {
        VStack(spacing: 12) {
            Image(systemName: "video.slash").font(.largeTitle)
            Text("AutoKam needs the camera and microphone.")
                .font(.headline)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(24)
        .foregroundStyle(.white)
        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 20))
    }

    static func format(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Choose which hand shape does what, with what each one leads to in Final Cut.
struct GestureGuide: View {
    @ObservedObject var model: CameraAppModel

    var body: some View {
        Form {
            Section {
                Text("Give each action the hand shape that\u{2019}s easiest for you. Picking a shape that\u{2019}s already used swaps the two.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(GestureAction.allCases) { action in
                Section {
                    Picker("Hand shape", selection: Binding(
                        get: { model.gesture(for: action) },
                        set: { model.assign($0, to: action) }
                    )) {
                        ForEach(HandGesture.allCases, id: \.self) { Text($0.emoji).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    VStack(alignment: .leading, spacing: 4) {
                        Label("On the phone", systemImage: "iphone").font(.caption.weight(.semibold))
                        Text(action.onPhone).font(.footnote)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Label("In Final Cut", systemImage: "film.stack").font(.caption.weight(.semibold))
                        Text(action.inFinalCut).font(.footnote)
                    }
                    if action == .cut {
                        PeaceWaitsToggle(model: model)
                    }
                    if !model.isGestureOn(model.gesture(for: action)) {
                        Label("This gesture is switched off in Settings", systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.orange)
                    }
                } header: {
                    Text("\(model.gesture(for: action).emoji)  \(action.title)")
                }
            }
            Section {
                Button("Back to the standard gestures") { model.resetGestures() }
                    .disabled(model.gesturesAreStandard)
            } footer: {
                Text("Standard: ✋ start / redo · ✌️ next part · 👍 keep and stop. To stop without keeping, tap the record button or Stop on the Mac.")
            }
        }
        .navigationTitle("Gestures")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct SettingsView: View {
    @ObservedObject var model: CameraAppModel
    @ObservedObject var link: PhoneLink
    @ObservedObject var store: TakeStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmReset = false

    private var st: Binding<CaptureSettings> { $model.settings }

    var body: some View {
        NavigationStack {
            Form {
                computer
                gestures
                countIn
                takes
                video
                focus
                sound
                screen
                notesSection
                liveView
                storage
                Section {
                    NavigationLink {
                        List(Manual.topics) { topic in
                            NavigationLink {
                                ManualPage(topic: topic)
                            } label: {
                                Label(topic.title, systemImage: topic.symbol)
                            }
                        }
                        .navigationTitle("Manual")
                    } label: {
                        Label("Manual", systemImage: "book")
                    }
                    Button("Show the walkthrough") {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { model.showWalkthrough = true }
                    }
                    Button("Reset all settings", role: .destructive) { confirmReset = true }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog("Reset every setting to its default?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Reset", role: .destructive) { model.resetAllSettings() }
            }
        }
    }

    // MARK: Sections

    private var computer: some View {
        Section {
            if link.macs.isEmpty {
                HStack {
                    ProgressView()
                    Text("Looking for AutoKam on your Mac…").foregroundStyle(.secondary)
                }
            }
            ForEach(link.macs) { mac in
                Button { link.choose(mac) } label: {
                    HStack {
                        Image(systemName: "desktopcomputer")
                        Text(mac.name)
                        Spacer()
                        if link.connectedName == mac.name {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        } else if link.connectingName == mac.name {
                            ProgressView()
                        }
                    }
                }
                .foregroundStyle(.primary)
            }
            LabeledContent("Session folder", value: model.sessionName.isEmpty ? "—" : model.sessionName)
        } header: {
            Text("Computer")
        } footer: {
            Text("Open AutoKam on the Mac. Both need Wi‑Fi on; the same network is fastest.")
        }
    }

    private var gestures: some View {
        Section {
            Toggle("Hand gestures", isOn: st.gesturesEnabled)
            Picker("Mode", selection: st.gestureMode) {
                ForEach(GestureMode.allCases) { Text($0.label).tag($0) }
            }
            if model.settings.gestureMode == .corner {
                Button("Put the gesture box back in the top right") { model.settings.resetZone() }
            }
            SliderRow(title: "Hold for", value: st.holdSeconds, range: 0.2 ... 2.5, step: 0.05, format: "%.2f s")
            NavigationLink {
                GestureGuide(model: model)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Change gestures")
                    Text("Pick the hand shape for each action, and see what each does in Final Cut")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(HandGesture.allCases, id: \.self) { gesture in
                Toggle("\(gesture.emoji)  \(model.action(for: gesture).meaning)", isOn: Binding(
                    get: { model.isGestureOn(gesture) },
                    set: { model.setGesture(gesture, on: $0) }
                ))
                .font(.subheadline)
            }
            PeaceWaitsToggle(model: model)
            HStack {
                Text("Shape preset")
                Spacer()
                ForEach(GesturePreset.allCases) { preset in
                    Button(preset.label) { model.applyPreset(preset) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            DisclosureGroup("Fine tuning") {
                SliderRow(title: "Joint certainty", value: st.jointConfidence, range: 0.05 ... 0.8, step: 0.01, format: "%.2f")
                SliderRow(title: "Straight finger ≥", value: st.straightAngle, range: 110 ... 175, step: 1, format: "%.0f°")
                SliderRow(title: "Folded finger ≤", value: st.bentAngle, range: 80 ... 160, step: 1, format: "%.0f°")
                SliderRow(title: "Hand may lean", value: st.maxTilt, range: 20 ... 90, step: 1, format: "%.0f°")
                SliderRow(title: "Allowed drift", value: st.stillness, range: 0.2 ... 2.5, step: 0.05, format: "%.2f hands")
                SliderRow(title: "Frames needed", value: intBinding(st.minFrames), range: 1 ... 12, step: 1, format: "%.0f")
                SliderRow(title: "Pause between gestures", value: st.cooldownSeconds, range: 0.3 ... 4, step: 0.1, format: "%.1f s")
                SliderRow(title: "Ignore gestures after a take starts", value: st.lockoutSeconds, range: 0 ... 3, step: 0.1, format: "%.1f s")
            }
            Toggle("Show what it sees", isOn: st.gestureDebug)
        } header: {
            Text("Gestures")
        } footer: {
            Text("In the corner mode, drag the box on the camera screen to move it and its round handle to resize it. \(model.gesture(for: .start).emoji) start / redo · \(model.gesture(for: .cut).emoji) next part · \(model.gesture(for: .keep).emoji) keep and stop.")
        }
    }

    private var countIn: some View {
        Section("Count-in and beeps") {
            Stepper("Count-in: \(model.settings.countdown == 0 ? "off" : "\(model.settings.countdown) s")",
                    value: st.countdown, in: 0 ... 10)
            Stepper("After a retake or cut: at least \(model.settings.minCountIn) s", value: st.minCountIn, in: 0 ... 10)
            Toggle("Count-in beeps", isOn: st.countInBeeps)
            Toggle("Beep when a gesture registers", isOn: st.confirmBeep)
            SliderRow(title: "Beep volume", value: st.beepVolume, range: 0 ... 1, step: 0.05, format: "%.0f%%", scale: 100)
        }
    }

    private var takes: some View {
        Section("Takes") {
            Toggle("Cut the gesture off kept takes", isOn: st.trimGesture)
            if model.settings.trimGesture {
                SliderRow(title: "Cut this much before it", value: st.trimOffset, range: 0 ... 2, step: 0.05, format: "%.2f s")
            }
            HStack {
                Text("Segment")
                Spacer()
                Button { model.changeSegment(by: -1) } label: { Image(systemName: "minus.circle") }
                    .disabled(model.segment <= 1)
                Text("\(model.segment)").monospacedDigit().frame(minWidth: 28)
                Button { model.changeSegment(by: 1) } label: { Image(systemName: "plus.circle") }
            }
            .buttonStyle(.borderless)
        }
    }

    @ViewBuilder
    private var video: some View {
        Section {
            SliderRow(title: "Brightness", value: st.exposureBias, range: -2 ... 1, step: 0.1, format: "%+.1f stops")
            Toggle("Protect bright highlights", isOn: st.protectHighlights)
            Toggle("Turn brightness down when highlights blow out", isOn: st.autoHighlights)
            if model.settings.autoHighlights, model.autoTrim < 0 {
                LabeledContent("Turned down by itself", value: String(format: "%+.1f stops", model.autoTrim))
            }
            Toggle("White balance from the whitest thing in view", isOn: st.whiteFromWhitest)
            Button(model.settings.whiteSpot.isEmpty ? "Pick a white spot (like the white stripe on a flag)" : "Pick a different white spot") {
                model.pickingWhiteSpot = true
                dismiss()
            }
            Toggle("Find my flags and use them", isOn: st.useFlags)
            LabeledContent("White balance is using", value: model.whiteSource)
            if model.settings.useFlags {
                Button(model.settings.rainbowReference.isEmpty ? "Save this colour as my reference look" : "Save this colour as my new reference look") {
                    model.saveColourReference()
                }
                .disabled(!model.rainbowInView)
                if !model.rainbowInView {
                    Text("The rainbow flag isn\u{2019}t in view").font(.caption).foregroundStyle(.secondary)
                }
                if !model.settings.rainbowReference.isEmpty {
                    Button("Forget my reference look", role: .destructive) { model.settings.rainbowReference = [] }
                }
            }
            if !model.settings.whiteSpot.isEmpty {
                Button("Clear the white spot", role: .destructive) { model.clearWhiteSpot() }
                if let problem = model.whiteSpotProblem {
                    Label(problem, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                }
            }
        } header: {
            Text("Exposure")
        } footer: {
            Text("If shiny skin or a product glows white, slide Brightness down a little (\u{2212}0.3 to \u{2212}0.7). Protect bright highlights uses the camera\u{2019}s extended range where it has one. With the automatic options on, the app watches the picture every 2 seconds: it turns the brightness down when shiny spots go pure white, and sets the colour so the whitest thing in view is neutral. Both hold still during a take (brightness can only go down). With Find my flags on, the ace flag\u{2019}s white and grey stripes set the white balance, and the rainbow flag is compared with the look you saved so you hear about it if the colour drifts.")
        }
        Section("Video") {
            Picker("Shape", selection: $model.orientationMode) {
                ForEach(OrientationMode.allCases) { Text($0.label).tag($0) }
            }
            .disabled(model.phase != .idle)
            Picker("Camera", selection: st.frontCamera) {
                Text("Front (selfie)").tag(true)
                Text("Back").tag(false)
            }
            .disabled(model.phase != .idle)
            Picker("Resolution", selection: st.uhd) {
                Text("4K").tag(true)
                Text("1080p HD").tag(false)
            }
            .disabled(model.phase != .idle)
            Picker("Frame rate", selection: st.fps) {
                Text("60 fps").tag(60)
                Text("30 fps").tag(30)
            }
            .disabled(model.phase != .idle)
            Picker("Quality", selection: st.quality) {
                ForEach(VideoQuality.allCases) { Text($0.label).tag($0) }
            }
            Toggle("Smaller files (HEVC)", isOn: st.hevc)
                .disabled(model.settings.hdr)
            Toggle("HDR (10-bit HLG)", isOn: st.hdr)
                .disabled(model.phase != .idle)
            Toggle("Mirror the front camera on this screen", isOn: st.mirrorPreview)
            if let mode = model.activeMode {
                LabeledContent("Camera is running", value: mode.label)
            }
        }
    }

    private var focus: some View {
        Section {
            Toggle("Show the focus target", isOn: st.showFocusTarget)
            Toggle("Focus on things I hold up", isOn: st.focusOnShownObjects)
            if model.settings.focusOnShownObjects {
                Toggle("Only products inside the product box", isOn: st.useProductZone)
                if model.settings.useProductZone {
                    Button("Put the product box back in the middle") { model.settings.resetProductZone() }
                }
                SliderRow(title: "Hold steady for", value: st.objectHoldSeconds, range: 0.1 ... 2, step: 0.05, format: "%.2f s")
                SliderRow(title: "Back to the face after", value: st.objectReleaseSeconds, range: 0.2 ... 3, step: 0.1, format: "%.1f s")
            }
        } header: {
            Text("Focus")
        } footer: {
            Text("Tap the picture to focus there; hold a finger down to go back to automatic.")
        }
    }

    private var sound: some View {
        Section("Sound") {
            Toggle("Warn when the external mic isn't connected", isOn: st.warnNoExternalMic)
            SliderRow(title: "\"No sound\" below", value: st.silenceThreshold, range: -90 ... -30, step: 1, format: "%.0f dB")
            SliderRow(title: "Warn after", value: st.silenceSeconds, range: 1 ... 15, step: 0.5, format: "%.1f s")
        }
    }

    private var screen: some View {
        Section("On screen") {
            Toggle("Level", isOn: st.showLevel)
            Toggle("Warn when my face is sideways", isOn: st.warnSidewaysFace)
            Toggle("Box and name around products", isOn: st.showProductBox)
            Toggle("Sound meter", isOn: st.showVUMeter)
            Toggle("Mic name", isOn: st.showMicChip)
            Toggle("Free space and filming time left", isOn: st.showStorage)
            Toggle("Hand-sign cheat sheet (color-coded)", isOn: st.showGestureBar)
            if model.settings.showGestureBar {
                Picker("Cheat sheet size", selection: st.cheatSheetSize) {
                    Text("Small").tag(0)
                    Text("Large").tag(1)
                    Text("Extra large").tag(2)
                }
                Toggle("Icons only (no words)", isOn: st.cheatSheetIconsOnly)
            }
            Button("Put my notes and cheat sheet back") {
                model.settings.notesOffset = [0, 0]
                model.settings.cheatSheetOffset = [0, 0]
            }
            .disabled(model.settings.notesOffset == [0, 0] && model.settings.cheatSheetOffset == [0, 0])
        }
    }

    private var notesSection: some View {
        Section {
            NavigationLink {
                NotesEditor(model: model)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("My notes")
                    let parts = FilmingNotes.parts(model.settings.notes).count
                    Text(parts == 0 ? "None yet. Type them here or on the Mac." : "\(parts) part\(parts == 1 ? "" : "s")")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Toggle("Show my notes while filming", isOn: st.showNotes)
            SliderRow(title: "Notes size", value: st.notesSize, range: 18 ... 72, step: 2, format: "%.0f pt")
            SliderRow(title: "Notes width", value: st.notesWidth, range: 240 ... 1000, step: 20, format: "%.0f pt")
        } header: {
            Text("Notes to read while filming")
        } footer: {
            Text("One paragraph per part, with a blank line between parts. The screen shows the notes for the part you're on. Drag the notes, the cheat sheet and the boxes anywhere on the screen; they stay where you put them.")
        }
    }

    private var liveView: some View {
        Section("Live view on the Mac") {
            Toggle("Send live view", isOn: st.sendPreview)
            if model.settings.sendPreview {
                SliderRow(title: "Frames per second", value: st.previewFPS, range: 2 ... 30, step: 1, format: "%.0f")
                Picker("Size", selection: st.previewSize) {
                    Text("Small (480)").tag(480.0)
                    Text("Medium (720)").tag(720.0)
                    Text("Large (1080)").tag(1080.0)
                }
            }
        }
    }

    private var storage: some View {
        Section {
            Toggle("Send to the Mac while filming", isOn: st.sendWhileFilming)
            Toggle("Delete from iPhone once on Mac", isOn: st.deleteAfterTransfer)
            LabeledContent("Waiting to send", value: "\(store.pendingCount)")
            Button("Send waiting takes now") { model.retryTransfers() }
                .disabled(!link.isConnected || store.pendingCount == 0)
        } header: {
            Text("Storage")
        } footer: {
            Text("While filming, the take goes to the Mac as it's made, so the Mac records its own copy; the rest follows when it stops. This iPhone always keeps its own copy until the Mac has checked the finished take. Sending pauses while the iPhone is hot. Anything that couldn't be sent is kept here and sent when the Mac is back.")
        }
    }

    private func intBinding(_ binding: Binding<Int>) -> Binding<Double> {
        Binding(get: { Double(binding.wrappedValue) }, set: { binding.wrappedValue = Int($0.rounded()) })
    }
}

/// A labelled slider with its value shown.
struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: String
    var scale: Double = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: format, value * scale)).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range, step: step)
        }
    }
}

struct TakesView: View {
    @ObservedObject var model: CameraAppModel
    @ObservedObject var store: TakeStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if store.takes.isEmpty {
                    Text("No takes yet.").foregroundStyle(.secondary)
                }
                ForEach(store.takes.reversed()) { take in
                    HStack(spacing: 12) {
                        if playable(take) {
                            NavigationLink {
                                TakePlayerView(model: model, url: store.fileURL(for: take.id), title: take.info.displayName)
                            } label: {
                                rowText(take, playable: true)
                            }
                        } else {
                            rowText(take, playable: false)
                        }
                        Spacer()
                        status(for: take)
                        Button {
                            model.setGood(take.id, !take.info.good)
                        } label: {
                            Image(systemName: take.info.good ? "hand.thumbsup.fill" : "hand.thumbsup")
                                .foregroundStyle(take.info.good ? .green : .secondary)
                        }
                        .buttonStyle(.borderless)
                    }
                    .swipeActions {
                        Button(role: .destructive) { model.deleteTake(take.id) } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
            .navigationTitle("Takes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    /// Still on this iPhone, finished, and not cut off so badly it won't open.
    private func playable(_ take: LocalTake) -> Bool {
        !take.fileDeleted && take.info.finished && take.info.damaged != true && !model.isRecording
            && FileManager.default.fileExists(atPath: store.fileURL(for: take.id).path)
    }

    private func rowText(_ take: LocalTake, playable: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: playable ? "play.circle.fill" : "play.slash")
                .font(.title2)
                .foregroundStyle(playable ? Color.accentColor : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(take.info.displayName).font(.headline)
                Text("\(take.info.session.isEmpty ? "No session" : take.info.session) · \(CameraScreen.format(take.info.duration))\(take.fileDeleted ? " · on the Mac only" : "")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func status(for take: LocalTake) -> some View {
        if take.info.damaged == true {
            Label("Cut off, can\u{2019}t be played (kept on this iPhone)", systemImage: "exclamationmark.triangle.fill")
                .labelStyle(.iconOnly).foregroundStyle(.red)
        } else if take.info.interrupted == true && !take.synced {
            Label("Cut off, saved up to that point", systemImage: "scissors")
                .labelStyle(.iconOnly).foregroundStyle(.yellow)
        } else if take.synced {
            Label("On Mac", systemImage: "checkmark.circle.fill")
                .labelStyle(.iconOnly).foregroundStyle(.green)
        } else if !take.info.finished {
            Label("Recording", systemImage: "record.circle")
                .labelStyle(.iconOnly).foregroundStyle(.red)
        } else {
            Label("Waiting", systemImage: "arrow.up.circle")
                .labelStyle(.iconOnly).foregroundStyle(.orange)
        }
    }
}

/// What the next-part sign (✌️ unless she changed it) does after it keeps the part.
struct PeaceWaitsToggle: View {
    @ObservedObject var model: CameraAppModel

    var body: some View {
        let sign = model.gesture(for: .cut).emoji
        let start = model.gesture(for: .start).emoji
        VStack(alignment: .leading, spacing: 4) {
            Toggle("\(sign) waits for \(start) before the next part", isOn: Binding(
                get: { model.settings.peaceWaits },
                set: { model.settings.peaceWaits = $0 }
            ))
            .font(.subheadline)
            Text(model.settings.peaceWaits
                 ? "On: \(sign) keeps this part, then stops. Show \(start) when you're ready to film the next part."
                 : "Off: \(sign) keeps this part and counts you straight into the next one.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Where she types her notes on the phone (they go to the Mac as well).
struct NotesEditor: View {
    @ObservedObject var model: CameraAppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("One paragraph per part. Leave a blank line between parts.")
                .font(.footnote).foregroundStyle(.secondary)
            TextEditor(text: Binding(get: { model.settings.notes }, set: { model.settings.notes = $0 }))
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
        }
        .padding()
        .navigationTitle("My notes")
        .navigationBarTitleDisplayMode(.inline)
    }
}


/// Lets her drag something on the camera screen out of the way; where she leaves it is saved.
/// A tap still goes through (the cheat sheet's tap pauses hand signs).
private struct Movable: ViewModifier {
    @Binding var offset: [Double]
    @State private var drag: CGSize = .zero
    @State private var dragging = false

    func body(content: Content) -> some View {
        let base = CGSize(width: offset.count > 1 ? offset[0] : 0, height: offset.count > 1 ? offset[1] : 0)
        content
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.yellow, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .opacity(dragging ? 1 : 0)
                    .allowsHitTesting(false)
            )
            .offset(x: base.width + drag.width, y: base.height + drag.height)
            .simultaneousGesture(
                DragGesture(minimumDistance: 12, coordinateSpace: .global)
                    .onChanged { value in
                        dragging = true
                        drag = value.translation
                    }
                    .onEnded { value in
                        // Never so far that it's lost off the screen.
                        let limit = 1400.0
                        offset = [min(max(base.width + value.translation.width, -limit), limit),
                                  min(max(base.height + value.translation.height, -limit), limit)]
                        drag = .zero
                        dragging = false
                    }
            )
    }
}

extension View {
    func movable(_ offset: Binding<[Double]>) -> some View { modifier(Movable(offset: offset)) }
}


/// Plays a take that's still on this iPhone. Hand signs are ignored while it's open.
struct TakePlayerView: View {
    @ObservedObject var model: CameraAppModel
    let url: URL
    let title: String
    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let player {
                VideoPlayer(player: player)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            model.watchingTake = true
            let p = AVPlayer(url: url)
            player = p
            p.play()
        }
        .onDisappear {
            player?.pause()
            player = nil
            model.watchingTake = false
        }
    }
}

#endif
