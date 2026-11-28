#if os(iOS)
import SwiftUI
import AVFoundation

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

struct CameraScreen: View {
    @ObservedObject var model: CameraAppModel
    @ObservedObject var link: PhoneLink
    @ObservedObject var store: TakeStore
    @State private var showSettings = false
    @State private var showTakes = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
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

            FocusReticle(focus: model.focus)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            if model.settings.showLevel {
                LevelIndicator(level: model.level)
            }

            if let zone = model.zoneScreenRect {
                GestureZone(rect: zone, active: model.handInZone || model.gestureProgress != nil)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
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
                            gestureStrip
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
                        gestureStrip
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
        }
        .animation(.easeInOut(duration: 0.2), value: model.phase)
        .animation(.easeInOut(duration: 0.2), value: model.toast)
        .statusBarHidden()
        .onAppear { model.start() }
        .sheet(isPresented: $showSettings) {
            SettingsView(model: model, link: link, store: store)
        }
        .sheet(isPresented: $showTakes) {
            TakesView(model: model, store: store)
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
                MicChip(meter: model.meter)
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
            cameraNoticeView
        }
        .animation(.easeInOut(duration: 0.2), value: model.audioWarning)
    }

    /// Countdown, the big "gesture recognised" pop-up, and the VU meter on the right.
    private var middle: some View {
        ZStack {
            VStack {
                Spacer()
                countdownView
                Spacer()
            }
            if model.recognized == nil, let seen = model.gestureProgress {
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
                .background(.ultraThinMaterial, in: Circle())
                .transition(.opacity)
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
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28))
                .transition(.scale(scale: 0.6).combined(with: .opacity))
                .id(recognized.id)
            }
            HStack {
                Spacer()
                VUMeter(meter: model.meter)
            }
        }
        .frame(maxHeight: .infinity)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: model.recognized)
    }

    @ViewBuilder
    private var cameraNoticeView: some View {
        if let notice = model.cameraNotice {
            Button { model.resumeCamera() } label: {
                Label(notice, systemImage: notice.hasPrefix("On a call") ? "phone.fill" : "exclamationmark.triangle.fill")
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
                .background(.ultraThinMaterial, in: Capsule())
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
            .background(.ultraThinMaterial, in: Capsule())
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
                .background(.ultraThinMaterial, in: Capsule())
            }
            .foregroundStyle(.white)

            orientationButton

            Button { model.showWalkthrough = true } label: {
                Image(systemName: "questionmark.circle")
                    .font(.title3)
                    .padding(6)
                    .background(.ultraThinMaterial, in: Circle())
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
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var gestureStrip: some View {
        Button { model.toggleGestures() } label: {
            if model.settings.gesturesEnabled {
                HStack(spacing: 14) {
                    ForEach(HandGesture.allCases.filter { model.isGestureOn($0) }, id: \.self) { gesture in
                        let active = model.gestureProgress?.gesture == gesture
                        HStack(spacing: 4) {
                            ZStack {
                                Circle()
                                    .trim(from: 0, to: CGFloat(active ? (model.gestureProgress?.progress ?? 0) : 0))
                                    .stroke(Color.green, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                                    .frame(width: 30, height: 30)
                                Text(model.settings.gestureMode == .bothHands ? gesture.emoji + gesture.emoji : gesture.emoji)
                                    .font(.system(size: active ? 16 : 13))
                            }
                            Text(label(for: gesture))
                                .font(.caption2.weight(.semibold))
                        }
                        .opacity(active ? 1 : 0.75)
                    }
                }
            } else {
                Label("Gestures paused — tap to turn on", systemImage: "hand.raised.slash")
                    .font(.caption.weight(.semibold))
                    .padding(.vertical, 6)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12).padding(.vertical, 4)
        .background(.ultraThinMaterial, in: Capsule())
    }

    private func label(for gesture: HandGesture) -> String {
        switch gesture {
        case .openPalm: return model.isRecording ? "Retake" : "Start"
        case .fist: return "Cut"
        case .thumbsUp: return "Keep"
        case .peace: return "Stop"
        }
    }

    private func controls(vertical: Bool) -> some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            Button { showTakes = true } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "film.stack")
                        .font(.title2)
                        .frame(width: 56, height: 56)
                        .background(.ultraThinMaterial, in: Circle())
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
                        .background(.ultraThinMaterial, in: Circle())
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
                    .background(.ultraThinMaterial, in: Circle())
            }

            if !model.isRecording {
                Spacer()
                Button { model.flipCamera() } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.camera")
                        .font(.title2)
                        .frame(width: 56, height: 56)
                        .background(.ultraThinMaterial, in: Circle())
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
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    static func format(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

struct SettingsView: View {
    @ObservedObject var model: CameraAppModel
    @ObservedObject var link: PhoneLink
    @ObservedObject var store: TakeStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if link.macs.isEmpty {
                        HStack {
                            ProgressView()
                            Text("Looking for AutoKam on your Mac…")
                                .foregroundStyle(.secondary)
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
                } header: {
                    Text("Computer")
                } footer: {
                    Text("Open AutoKam on your Mac. Both devices need Wi-Fi turned on; they don't have to be on the same network.")
                }

                Section("Session") {
                    LabeledContent("Folder on Mac", value: model.sessionName.isEmpty ? "—" : model.sessionName)
                    LabeledContent("Next take", value: String(format: "%03d", model.currentNumber))
                }

                Section {
                    Toggle("Hand gestures", isOn: $model.settings.gesturesEnabled)
                    Picker("Gesture mode", selection: $model.settings.gestureMode) {
                        ForEach(GestureMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .disabled(!model.settings.gesturesEnabled)
                    if model.settings.gestureMode == .corner {
                        Picker("Corner", selection: $model.settings.cornerSide) {
                            ForEach(CornerSide.allCases) { side in
                                Text(side.label).tag(side)
                            }
                        }
                    }
                    ForEach(HandGesture.allCases, id: \.self) { gesture in
                        Toggle("\(gesture.emoji)  \(gesture.meaning)", isOn: Binding(
                            get: { model.isGestureOn(gesture) },
                            set: { model.setGesture(gesture, on: $0) }
                        ))
                        .font(.subheadline)
                        .disabled(!model.settings.gesturesEnabled)
                    }
                    Picker("Countdown", selection: $model.settings.countdown) {
                        Text("Off").tag(0)
                        Text("3 seconds").tag(3)
                        Text("5 seconds").tag(5)
                    }
                    Picker("Sensitivity", selection: $model.settings.gestureSpeed) {
                        ForEach(GestureSpeed.allCases) { speed in
                            Text(speed.label).tag(speed)
                        }
                    }
                    Toggle("Count-in beeps", isOn: $model.settings.countInBeeps)
                    // The "recognised" beep always plays.
                    Toggle("Show what it sees", isOn: $model.settings.gestureDebug)
                    Toggle("Cut the gesture off kept takes", isOn: $model.settings.trimGesture)
                } header: {
                    Text("Gestures")
                } footer: {
                    Text("Corner (default): hold the gesture with one hand inside the box in the top corner for one second — a double beep says it registered. Hands anywhere else are ignored. Both hands: both hands make the same shape at once. Anywhere: one hand, anywhere (most likely to fire by accident).\nSensitivity: High reacts fastest and accepts looser shapes; Low needs a clear pose held longer. Medium is the default. The hand has to stay still while it's read, so talking with your hands doesn't count. Tap the gesture bar on the camera screen to pause gestures.\n✋ Open hand: start — or, while recording, goofed: redo this segment.\n✊ Fist: cut — keep this take and count in the next segment.\n👍 Thumbs up: keep this take and stop.\n✌️ Peace sign: stop without keeping.\nRetakes and cuts always count in at least 2 seconds.")
                }

                Section {
                    Toggle("Warn when the external mic isn't connected", isOn: $model.settings.warnNoExternalMic)
                } header: {
                    Text("Sound")
                } footer: {
                    Text("A small note also appears if a take starts and no sound is coming in.")
                }

                Section("Video") {
                    Picker("Camera", selection: $model.settings.frontCamera) {
                        Text("Front (selfie)").tag(true)
                        Text("Back").tag(false)
                    }
                    .disabled(model.phase != .idle)
                    Picker("Resolution", selection: $model.settings.uhd) {
                        Text("4K").tag(true)
                        Text("1080p HD").tag(false)
                    }
                    .disabled(model.phase != .idle)
                    Picker("Frame rate", selection: $model.settings.fps) {
                        Text("60 fps").tag(60)
                        Text("30 fps").tag(30)
                    }
                    .disabled(model.phase != .idle)
                    Picker("Quality", selection: $model.settings.quality) {
                        ForEach(VideoQuality.allCases) { quality in
                            Text(quality.label).tag(quality)
                        }
                    }
                    if let mode = model.activeMode {
                        LabeledContent("Camera is running", value: mode.label)
                    }
                    Toggle("Smaller files (HEVC)", isOn: $model.settings.hevc)
                    Toggle("Live view on Mac", isOn: $model.settings.sendPreview)
                    Toggle("Show level", isOn: $model.settings.showLevel)
                    Toggle("Focus on things I hold up", isOn: $model.settings.focusOnShownObjects)
                }

                Section {
                    Toggle("Delete from iPhone once on Mac", isOn: $model.settings.deleteAfterTransfer)
                    LabeledContent("Waiting to send", value: "\(store.pendingCount)")
                    Button("Send waiting takes now") { model.retryTransfers() }
                    Button("Show the walkthrough") {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { model.showWalkthrough = true }
                    }
                        .disabled(!link.isConnected || store.pendingCount == 0)
                } header: {
                    Text("Storage")
                } footer: {
                    Text("Takes are streamed to the Mac while you record. Anything that couldn't be sent is kept here and sent as soon as the Mac is back.")
                }
            }
            .navigationTitle("AutoKam")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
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
                        VStack(alignment: .leading, spacing: 2) {
                            Text(take.info.displayName).font(.headline)
                            Text("\(take.info.session.isEmpty ? "No session" : take.info.session) · \(CameraScreen.format(take.info.duration))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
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

    @ViewBuilder
    private func status(for take: LocalTake) -> some View {
        if take.synced {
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
#endif
