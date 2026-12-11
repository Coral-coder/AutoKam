#if os(macOS)
import SwiftUI
import AppKit

struct ReceiverScreen: View {
    @ObservedObject var model: ReceiverModel
    @AppStorage("walkthroughSeen") private var walkthroughSeen = false
    @State private var showWalkthrough = false
    @State private var showProjects = false
    @State private var deleteError: String?

    var body: some View {
        HSplitView {
            PhonePane(model: model)
                .frame(minWidth: 380, idealWidth: 460, maxWidth: 640)
            TakesPane(model: model)
                .frame(minWidth: 460)
        }
        .toolbar {
            ToolbarItem {
                HelpLink(topic: nil, title: "Help", icon: "questionmark.circle")
            }
            ToolbarItem {
                Button { showProjects = true } label: {
                    Label("Projects", systemImage: "externaldrive")
                }
                .help("See how much space each project uses, and delete projects")
            }
            ToolbarItem {
                Button { showWalkthrough = true } label: {
                    Label("Walkthrough", systemImage: "play.rectangle")
                }
            }
        }
        .sheet(isPresented: $showWalkthrough) {
            WalkthroughView {
                walkthroughSeen = true
                showWalkthrough = false
            }
        }
        .sheet(isPresented: $showProjects) {
            ProjectsView(model: model)
        }
        .alert("Delete \(model.offerDelete?.name ?? "") from this Mac?",
               isPresented: Binding(get: { model.offerDelete != nil }, set: { if !$0 { model.offerDelete = nil } }),
               presenting: model.offerDelete) { project in
            Button("Delete from this Mac", role: .destructive) {
                deleteError = model.deleteProject(project)
                model.offerDelete = nil
            }
            Button("Keep", role: .cancel) { model.offerDelete = nil }
        } message: { project in
            Text("All \(project.takeCount) takes are now copied into your Final Cut library. Deleting AutoKam's copy frees about \(ByteCountFormatter.string(fromByteCount: project.bytes, countStyle: .file)) on this Mac. Your Final Cut library is not touched.")
        }
        .alert("Not deleted", isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })) {
            Button("OK") { deleteError = nil }
        } message: {
            Text(deleteError ?? "")
        }
        .onAppear {
            if !walkthroughSeen { showWalkthrough = true }
        }
    }
}

/// Every project (session folder) on this Mac, its size, and a way to delete it.
private struct ProjectsView: View {
    @ObservedObject var model: ReceiverModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirming: ProjectSummary?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Projects on this Mac").font(.headline)
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: model.projects.reduce(0) { $0 + $1.bytes }, countStyle: .file))
                    .foregroundStyle(.secondary)
            }
            Text("Deleting a project removes its folder from the AutoKam folder only. AutoKam never deletes anything from your Final Cut library.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            List(model.projects) { project in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(project.name).fontWeight(project.isCurrent ? .semibold : .regular)
                            if project.isCurrent { Text("current").font(.caption2).foregroundStyle(.secondary) }
                        }
                        Text(statusText(project)).font(.caption)
                            .foregroundStyle(project.safeToDelete ? Color.green : project.linkedCount > 0 ? Color.orange : Color.secondary)
                    }
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: project.bytes, countStyle: .file))
                        .monospacedDigit().foregroundStyle(.secondary)
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([project.folder])
                    } label: { Image(systemName: "folder") }
                        .buttonStyle(.borderless)
                    Button(role: .destructive) { confirming = project } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                }
                .padding(.vertical, 2)
            }
            .frame(minHeight: 260)
            HStack {
                Button("Refresh") { model.refreshProjects() }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 560, height: 440)
        .onAppear { model.refreshProjects() }
        .confirmationDialog("Delete the entire project \u{201C}\(confirming?.name ?? "")\u{201D}?",
                            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                            presenting: confirming) { project in
            Button("Delete Entire Project", role: .destructive) {
                error = model.deleteProject(project)
                confirming = nil
            }
            Button("Cancel", role: .cancel) { confirming = nil }
        } message: { project in
            Text(warning(project))
        }
        .alert("Not deleted", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func statusText(_ p: ProjectSummary) -> String {
        if p.safeToDelete { return "\(p.takeCount) takes · all copied into Final Cut — safe to delete" }
        if p.linkedCount > 0 { return "\(p.takeCount) takes · Final Cut uses \(p.linkedCount) file\(p.linkedCount == 1 ? "" : "s") from this folder" }
        if p.sentCount > 0 { return "\(p.takeCount) takes · \(p.copiedCount) of \(p.sentCount) copied into Final Cut" }
        return "\(p.takeCount) takes · not in Final Cut"
    }

    private func warning(_ p: ProjectSummary) -> String {
        var text = "This deletes the ENTIRE project from this Mac — every take, Good Take, caption, product shot and photo in it (\(ByteCountFormatter.string(fromByteCount: p.bytes, countStyle: .file))). It can't be undone."
        if p.safeToDelete {
            text += "\n\nEverything is copied into your Final Cut library, so Final Cut keeps working."
        } else if p.linkedCount > 0 {
            text += "\n\nWarning: Final Cut still uses \(p.linkedCount) file\(p.linkedCount == 1 ? "" : "s") from this folder instead of its own copy. Those clips will show as missing in Final Cut. (Your library itself is not changed.)"
        } else {
            text += "\n\nThese takes aren't in Final Cut, so this is the only copy."
        }
        if p.isCurrent { text += "\n\nThis is the current session — a new one will start." }
        return text
    }
}

/// A settings group that folds up: the title (and a one-line summary) stays visible, the
/// settings show when it's opened. Closed at first; each group remembers how she left it.
private struct FoldingBox<Accessory: View, Content: View>: View {
    let title: String
    var summary: String? = nil
    @AppStorage private var open: Bool
    private let accessory: Accessory
    private let content: Content

    init(_ title: String, id: String, summary: String? = nil, openAtFirst: Bool = false,
         @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content) {
        self.title = title
        self.summary = summary
        _open = AppStorage(wrappedValue: openAtFirst, "fold.\(id)")
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) { open.toggle() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.right")
                                .rotationEffect(.degrees(open ? 90 : 0))
                                .font(.caption.weight(.bold))
                                .frame(width: 12)
                            Text(title).font(.headline)
                            if !open, let summary {
                                Text(summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(open ? "Fold up" : "Show these settings")
                    accessory
                }
                if open {
                    content
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension FoldingBox where Accessory == EmptyView {
    init(_ title: String, id: String, summary: String? = nil, openAtFirst: Bool = false,
         @ViewBuilder content: () -> Content) {
        self.init(title, id: id, summary: summary, openAtFirst: openAtFirst, accessory: { EmptyView() }, content: content)
    }
}

private struct PhonePane: View {
    @ObservedObject var model: ReceiverModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let warning = model.versionWarning {
                HStack {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Update this Mac") { model.openUpdate() }
                }
                .font(.callout)
                .padding(10)
                .background(Color.red.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
            } else if model.updateAvailable {
                HStack {
                    Label("A newer AutoKam is available.", systemImage: "arrow.down.circle.fill")
                    Spacer()
                    Button("Get the update") { model.openUpdate() }
                }
                .font(.callout)
                .padding(10)
                .background(Color.blue.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
            }
            HStack(spacing: 8) {
                Image(systemName: "iphone")
                    .font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.phoneName ?? "Waiting for your iPhone…")
                        .font(.headline)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Mac View", isOn: $model.macView)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("Off: the iPhone sends this Mac no pictures at all, and no live picture shows here.")
                Circle()
                    .fill(model.hasPhone ? Color.green : (model.listening ? Color.orange : Color.red))
                    .frame(width: 10, height: 10)
            }

            if let frames = model.phoneStatus?.framesDropped {
                HStack {
                    Label("The last take lost \(frames) frames and was stopped. Nothing films until you OK it.",
                          systemImage: "exclamationmark.triangle.fill")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    // A click, on purpose: the remote's Return still means start/stop.
                    Button("OK") { model.send(.acknowledge) }
                }
                .font(.callout.weight(.semibold))
                .padding(10)
                .background(Color.yellow.opacity(0.85), in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(.black)
            }

            if let warning = model.phoneStatus?.warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color.yellow.opacity(0.85), in: Capsule())
                    .foregroundStyle(.black)
            }

            if model.macView {
            ZStack {
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.black)
                if let image = model.preview {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "video.badge.waveform")
                            .font(.system(size: 42))
                        Text(model.hasPhone ? "Live view is off on the iPhone" : "Open AutoKam on your iPhone.\nIt finds this Mac on its own.")
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(.secondary)
                }
                overlay
                if let note = model.repeatNote {
                    VStack {
                        Label(note, systemImage: "arrow.uturn.backward.circle.fill")
                            .font(.callout.weight(.semibold))
                            .lineLimit(2)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Color.orange.opacity(0.9), in: Capsule())
                            .foregroundStyle(.black)
                            .padding(.top, 12)
                        Spacer()
                    }
                }
            }
            .frame(maxHeight: .infinity)
            } else {
                if let note = model.repeatNote {
                    Label(note, systemImage: "arrow.uturn.backward.circle.fill")
                        .font(.callout.weight(.semibold))
                        .lineLimit(2)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.orange.opacity(0.9), in: Capsule())
                        .foregroundStyle(.black)
                }
                Spacer(minLength: 0)
            }

            controls
            MediaControlButtons(model: model)

            FoldingBox("Gestures", id: "gestures", summary: HandGesture.allCases.map(\.emoji).joined(separator: " ")) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(HandGesture.allCases, id: \.self) { gesture in
                        let said = model.phoneStatus?.gestureMeanings?[gesture.rawValue] ?? gesture.meaning
                        let action = GestureAction.allCases.first { $0.meaning == said }
                            ?? GestureAction.allCases.first { $0.standardGesture == gesture } ?? .start
                        let meaning = action == .cut && model.phoneStatus?.peaceWaits == true
                            ? said + ", then wait for \(GestureAction.start.standardGesture.emoji)" : said
                        HStack {
                            Text(gesture.emoji)
                                .frame(width: 30, height: 24)
                                .background(action.tint.opacity(0.85), in: Capsule())
                            Text(meaning)
                                .foregroundStyle(action.tint)
                                .fontWeight(.semibold)
                        }
                    }
                    Text("One hand inside the corner box on the phone screen, held for a moment. To stop without keeping, use Stop here or the record button on the phone. Every take lands in All Takes; kept takes (✌️ and 👍) are also copied to Good Takes with the gesture trimmed off — import that folder into your editor.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            FoldingBox("Notes to read while filming", id: "notes", summary: notesSummary, openAtFirst: true) {
                VStack(alignment: .leading, spacing: 6) {
                    TextEditor(text: $model.notes)
                        .font(.body)
                        .frame(minHeight: 90, maxHeight: 160)
                    let parts = FilmingNotes.parts(model.notes).count
                    Text(parts == 0
                         ? "Type what you want to say, one paragraph per part, with a blank line between parts. The phone shows the notes for the part you're on."
                         : "\(parts) part\(parts == 1 ? "" : "s"). The phone shows the notes for the part you're on.\(model.hasPhone ? "" : " They go to the phone when it connects.")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding()
    }

    private var notesSummary: String {
        let parts = FilmingNotes.parts(model.notes).count
        return parts == 0 ? "None yet" : "\(parts) part\(parts == 1 ? "" : "s")"
    }

    private var subtitle: String {
        if let error = model.listenerError { return "Network problem: \(error)" }
        guard let status = model.phoneStatus else {
            return model.listening ? "AutoKam is ready on this Mac" : "Starting…"
        }
        var parts = ["\(status.camera) camera", status.resolution]
        if let mic = status.micName { parts.append("🎙 \(mic)") }
        if let battery = status.battery { parts.append("Battery \(Int(battery * 100))%") }
        if let load = status.load {
            let heat = ["normal", "warm", "hot", "too hot"][min(max(load.heat, 0), 3)]
            parts.append(String(format: "App CPU %.0f%% · Heat %@ · Hand checks %.1f/s · Live view %.1f/s",
                                load.cpu, heat, load.handChecks, load.liveViews))
            if let stabilization = load.stabilization { parts.append("Stabilization \(stabilization)") }
        }
        if status.pendingUploads > 0 { parts.append("\(status.pendingUploads) waiting to send") }
        if let free = status.freeBytes, let rate = status.bytesPerSecond, rate > 0 {
            parts.append("iPhone \(StorageText.size(free)) free (\(StorageText.time(StorageText.secondsLeft(free: free, bytesPerSecond: rate))) of filming)")
            if let mac = StorageText.freeBytes(at: model.rootURL) {
                parts.append("This Mac \(StorageText.size(mac)) free (\(StorageText.time(StorageText.secondsLeft(free: mac, bytesPerSecond: rate, spare: 5_000_000_000))))")
            }
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var overlay: some View {
        if let status = model.phoneStatus {
            VStack {
                HStack {
                    if status.recording {
                        Label(String(format: "REC  %@  %d:%02d", Self.takeLabel(status), Int(status.elapsed) / 60, Int(status.elapsed) % 60),
                              systemImage: "record.circle.fill")
                            .font(.headline.monospacedDigit())
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.red, in: Capsule())
                            .foregroundStyle(.white)
                    } else {
                        Text("Next: \(Self.takeLabel(status))")
                            .font(.headline.monospacedDigit())
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    Spacer()
                    if let raw = status.gesture, let gesture = HandGesture(rawValue: raw) {
                        HStack(spacing: 6) {
                            Text(gesture.emoji).font(.title2)
                            ProgressView(value: status.gestureProgress)
                                .frame(width: 60)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                    }
                }
                Spacer()
                if let raw = status.lastGesture, let gesture = HandGesture(rawValue: raw),
                   let at = status.lastGestureAt, Date().timeIntervalSince1970 - at < 1.6 {
                    VStack(spacing: 2) {
                        Text(gesture.emoji).font(.system(size: 64))
                        Text(status.gestureMeanings?[gesture.rawValue] ?? gesture.meaning).font(.headline).multilineTextAlignment(.center)
                    }
                    .padding(14)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                    Spacer()
                }
                if let countdown = status.countdown {
                    Text("\(countdown)")
                        .font(.system(size: 120, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(radius: 10)
                    Spacer()
                }
            }
            .padding(10)
        }
    }

    static func takeLabel(_ status: PhoneStatus) -> String {
        if let segment = status.segment, let take = status.segmentTake {
            return String(format: "Seg %02d · Take %02d", segment, take)
        }
        return String(format: "Take %03d", status.takeNumber)
    }

    private var controls: some View {
        let recording = model.phoneStatus?.recording ?? false
        return HStack(spacing: 10) {
            Button {
                model.send(recording ? .stop : .record)
            } label: {
                Label(recording ? "Stop" : "Record", systemImage: recording ? "stop.fill" : "record.circle")
                    .frame(maxWidth: .infinity)
            }
            .keyboardShortcut("r", modifiers: .command)
            .tint(.red)

            Button {
                model.send(.retake)
            } label: {
                Label("Retake", systemImage: "arrow.counterclockwise")
                    .frame(maxWidth: .infinity)
            }
            .keyboardShortcut("t", modifiers: .command)

            Button {
                model.send(.cut)
            } label: {
                Label("Cut", systemImage: "scissors")
                    .frame(maxWidth: .infinity)
            }
            .keyboardShortcut("g", modifiers: .command)
            .help("Keep this take and count in the next segment (⌘G)")

            Button {
                model.send(.keep)
            } label: {
                Label("Keep", systemImage: "hand.thumbsup.fill")
                    .frame(maxWidth: .infinity)
            }
            .keyboardShortcut("k", modifiers: .command)
            .tint(.green)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(!model.hasPhone)
    }
}

private struct TakesPane: View {
    @ObservedObject var model: ReceiverModel
    @State private var search = ""
    @State private var dropTargeted = false
    @State private var draftSession = ""
    @State private var showAll = false
    @State private var renameProblem: String?

    private func rename() {
        renameProblem = model.renameSession(to: draftSession)
        if renameProblem != nil { draftSession = model.sessionName }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Session name", text: $draftSession)
                    .textFieldStyle(.roundedBorder)
                    .font(.title3)
                    .onSubmit { rename() }
                Button("Rename") { rename() }
                    .disabled(draftSession == model.sessionName)
                    .help("Renames this session and its folder. Every take stays with it.")
                Menu("Sessions") {
                    ForEach(model.knownSessions, id: \.self) { name in
                        Button {
                            model.setSession(name)
                        } label: {
                            if name == model.sessionName {
                                Label(name, systemImage: "checkmark")
                            } else {
                                Text(name)
                            }
                        }
                    }
                    Divider()
                    Button("Open Session Folder…") { model.openSession() }
                }
                .fixedSize()
                .help("Go back to an earlier session, or open a session folder from anywhere")
                Button("New Session") { model.newSession() }
            }
            if let renameProblem {
                Text(renameProblem)
                    .font(.callout)
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 8) {
                Image(systemName: "folder")
                Text(model.rootURL.path)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Change…") { model.chooseFolder() }
                Button("All Takes") { model.openSessionFolder() }
                Button("Good Takes") { model.openGoodFolder() }
            }
            .font(.callout)

            FinalCutBox(model: model)
            IngredientsBox(model: model)

            Picker("", selection: $showAll) {
                Text("This session").tag(false)
                Text("Everything").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 260)

            TextField("Search takes: words you said, product, take name", text: $search)
                .textFieldStyle(.roundedBorder)
            let all = showAll ? model.takes : model.sessionTakes
            let list = search.isEmpty ? all : all.filter { take in
                let q = search.lowercased()
                return take.info.displayName.lowercased().contains(q)
                    || (take.transcript?.lowercased().contains(q) ?? false)
                    || (take.product?.name.lowercased().contains(q) ?? false)
                    || take.info.session.lowercased().contains(q)
            }
            if list.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "film.stack").font(.system(size: 40))
                    Text("No takes yet").font(.headline)
                    Text("Takes show up here while they're being recorded.")
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
            } else {
                List(list) { take in
                    TakeRow(model: model, take: take, showSession: showAll)
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .dropDestination(for: URL.self) { urls, _ in
                    model.addPhotos(urls)
                    return true
                } isTargeted: { dropTargeted = $0 }
                .overlay {
                    if dropTargeted {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
                            .overlay(Text("Drop product photos — they go to the matching take")
                                .font(.headline).padding(8)
                                .background(.regularMaterial, in: Capsule()))
                            .allowsHitTesting(false)
                    }
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "photo.on.rectangle")
                Text(model.photoNote ?? "Drag product photos onto the list (or onto one take) to put them in the edit.")
                    .lineLimit(2)
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            let good = model.sessionTakes.filter { $0.info.good }.count
            Text("\(model.sessionTakes.count) takes in this session · \(good) kept")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .onAppear { draftSession = model.sessionName }
        .onChange(of: model.sessionName) { _, name in draftSession = name; renameProblem = nil }
    }
}

private struct TakeRow: View {
    @ObservedObject var model: ReceiverModel
    let take: ReceivedTake
    let showSession: Bool
    @State private var editingProduct = false

    var body: some View {
        HStack(spacing: 12) {
            statusIcon
                .frame(width: 22)
            if let photo = take.photoPath, let image = NSImage(contentsOfFile: photo) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .help("Product photo — shown in the edit when the product comes up")
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(take.info.displayName).font(.headline)
                    if take.info.good {
                        Text("GOOD")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.green.opacity(0.25), in: Capsule())
                    }
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(take.problem == nil ? Color.secondary : Color.red)
                if let splits = take.splits, !splits.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "scissors").foregroundStyle(.purple)
                        Text("\(splits.count + 1) parts in the rough cut, at " + splits.map { String(format: "%d:%02d", Int($0) / 60, Int($0) % 60) }.joined(separator: ", "))
                            .font(.caption)
                        Button("Undo Split") { model.undoSplit(take) }
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                }
                if take.product != nil || take.productNote != nil {
                    HStack(spacing: 6) {
                        Image(systemName: "drop.fill").foregroundStyle(.pink)
                        Text([take.product?.name, take.productNote].compactMap { $0 }.joined(separator: " — "))
                            .font(.caption)
                            .lineLimit(1)
                        Button("Edit…") { editingProduct = true }
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                }
                if let transcript = take.transcript, !transcript.isEmpty {
                    Text("“\(transcript)”")
                        .font(.caption)
                        .italic()
                        .lineLimit(2)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                if !take.saved && take.info.finished {
                    ProgressView(value: take.progress)
                        .frame(maxWidth: 220)
                }
            }
            Spacer()
            Button {
                model.toggleGood(take)
            } label: {
                Image(systemName: take.info.good ? "hand.thumbsup.fill" : "hand.thumbsup")
                    .foregroundStyle(take.info.good ? Color.green : Color.secondary)
                    .font(.title3)
            }
            .buttonStyle(.borderless)
            .help(take.info.good ? "Remove from Good Takes" : "Add to Good Takes")
            .disabled(!take.saved)

            Button {
                model.reveal(take)
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help("Show in Finder")
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.open(take) }
        .sheet(isPresented: $editingProduct) {
            ProductEditor(model: model, take: take)
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.addPhotos(urls, to: take)
            return true
        }
        .contextMenu {
            Button("Open") { model.open(take) }.disabled(take.finalPath == nil)
            Button("Show in Finder") { model.reveal(take) }
            Button("Product & Ingredients…") { editingProduct = true }
            if take.photoPath != nil {
                Button("Remove Product Photo") { model.removePhoto(take) }
            }
            if let transcript = take.transcript, !transcript.isEmpty {
                Button("Copy Transcript") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(transcript, forType: .string)
                }
            }
            Button(take.info.good ? "Remove from Good Takes" : "Add to Good Takes") { model.toggleGood(take) }
                .disabled(!take.saved)
            Menu("Set Segment") {
                ForEach(model.segmentChoices(for: take), id: \.self) { n in
                    Button {
                        model.setSegment(take, to: n)
                    } label: {
                        if take.info.segment == n {
                            Label("Segment \(n)", systemImage: "checkmark")
                        } else {
                            Text("Segment \(n)")
                        }
                    }
                    .disabled(take.info.segment == n)
                }
            }
            Divider()
            if let splits = take.splits, !splits.isEmpty {
                Button("Undo Split (\(splits.count + 1) parts)") { model.undoSplit(take) }
            } else {
                Button("Split into Parts (trial)") { model.splitIntoParts(take) }
                    .disabled(take.captions?.isEmpty ?? true)
            }
            Divider()
            Button("Remove from List") { model.forget(take) }
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        if take.problem != nil {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        } else if take.saved {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        } else if !take.info.finished {
            Image(systemName: "record.circle.fill").foregroundStyle(.red)
        } else {
            Image(systemName: "arrow.down.circle").foregroundStyle(.blue)
        }
    }

    private var detail: String {
        if let problem = take.problem { return problem }
        var parts: [String] = []
        if showSession { parts.append(take.info.session) }
        if !take.info.finished {
            parts.append("Recording on the iPhone…")
        } else {
            let seconds = Int(take.info.duration.rounded())
            parts.append(String(format: "%d:%02d", seconds / 60, seconds % 60))
            parts.append(ByteCountFormatter.string(fromByteCount: take.info.totalBytes, countStyle: .file))
            if !take.saved { parts.append("arriving \(Int(take.progress * 100))%") }
        }
        parts.append(take.info.createdAt.formatted(date: .omitted, time: .shortened))
        return parts.joined(separator: " · ")
    }
}
#endif

#if os(macOS)
private struct FinalCutBox: View {
    @ObservedObject var model: ReceiverModel

    var body: some View {
        if model.fcpInstalled {
            VStack(alignment: .leading, spacing: 8) {
                // Needs her: stays out where she can see it, whatever is folded.
                if model.fcpLibrary == nil {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(model.fcpNeedsLibrary ? "Takes are waiting — choose the Final Cut library to import into."
                                                   : "Choose the Final Cut library to import into, so Final Cut never has to ask.")
                        Spacer()
                        Button("Choose Library…") { model.chooseFinalCutLibrary() }
                            .buttonStyle(.borderedProminent)
                    }
                }
                FoldingBox("Final Cut Pro", id: "finalcut", summary: librarySummary) {
                    Button(model.roughCutSending ? "Sending…" : model.roughCutWasSent() ? "Resend rough cut" : "Send rough cut now") { model.sendRoughCut() }
                        .disabled(model.roughCutSending)
                        .help("Puts every take and the timeline into Final Cut as one file, so it asks you once.")
                } content: {
                    HStack {
                        Image(systemName: "film")
                        Text(model.fcpLibrary.map { "Library: \($0.deletingPathExtension().lastPathComponent)" }
                             ?? "Library: not chosen")
                            .lineLimit(1)
                        Spacer()
                        Button("Choose…") { model.chooseFinalCutLibrary() }
                    }
                    Text("Send rough cut now puts every take and the timeline into Final Cut as one file, so it asks you once.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Toggle("Chapter markers in the rough cut (one at the start of each part)", isOn: $model.chapterMarkers)
                    Text("Off: no chapter markers on the timeline and no chapter list in \u{201C}Chapters and ad breaks.txt\u{201D}. On: each part starts with a chapter marker named from your notes, for YouTube chapters.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Toggle("Copy takes into the library (then AutoKam offers to delete its copy)", isOn: $model.fcpCopyMedia)
                    Toggle("Also import each take as it arrives (Final Cut asks every time)", isOn: $model.fcpImportTakes)
                    Toggle("Also rebuild the rough cut whenever a take is kept (Final Cut asks every time)", isOn: $model.fcpAutoTimeline)
                }
                if model.roughCutWasSent() {
                    AppendFromLastSend(model: model)
                }
                if let status = model.fcpStatus {
                    HStack {
                        Text(status).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        HelpLink(topic: "finalcut", title: "What next?")
                    }
                }
                FoldingBox("Captions", id: "captions", summary: captionSummary) {
                    HStack {
                        Toggle("Caption every take on this Mac", isOn: $model.captionTakes)
                        Spacer()
                        Picker("", selection: $model.captionEngine) {
                            ForEach(Transcriber.Engine.allCases) { Text($0.label).tag($0) }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 260)
                        .disabled(!model.captionTakes)
                    }
                    if let status = model.captionStatus {
                        Text(status).font(.caption).foregroundStyle(.secondary)
                    }
                    Toggle("Also save caption files (.srt) next to the videos", isOn: $model.writeCaptionFiles)
                        .disabled(!model.captionTakes)
                    Text("Off: the captions still help with search, splitting and chapters, but no .srt files are made. Turn it on to get one .srt per video for File \u{203A} Import \u{203A} Captions in Final Cut.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                FoldingBox("Repeated lines", id: "listening", summary: listeningSummary) {
                    Toggle("Point it out when a take has a line said twice after a pause", isOn: $model.noticeRepeats)
                    Text("Read from the take's own captions once its file arrives on this Mac. Nothing listens while you film, and the phone sends no separate sound.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .help("Each take is imported into an event named after the session (keyword per segment, kept takes marked Favorite). The rough cut has one clip per segment, in order, with no gaps. A segment with several takes is an audition: the kept (otherwise latest) take plays, the others wait inside it (select it and press Y to swap). Final Cut can't change an existing project from outside, so each rebuild is a new project version.")
        } else {
            GroupBox {
                Text("Install Final Cut Pro to have takes imported automatically.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Text("Final Cut Pro")
            }
        }
    }

    private var librarySummary: String {
        let library = model.fcpLibrary.map { $0.deletingPathExtension().lastPathComponent } ?? "no library"
        return model.chapterMarkers ? "\(library) · chapter markers on" : library
    }

    private var captionSummary: String {
        guard model.captionTakes else { return "Off" }
        return model.writeCaptionFiles ? "On · .srt files on" : "On"
    }

    private var listeningSummary: String {
        model.noticeRepeats ? "On" : "Off"
    }
}
#endif

#if os(macOS)
/// The shop sites searched for ingredients, and the automatic lookup switch.
private struct IngredientsBox: View {
    @ObservedObject var model: ReceiverModel
    @State private var newDomain = ""
    @State private var showKeys = false
    @State private var googleKey = Keychain.get("google") ?? ""
    @State private var googleCX = Keychain.get("googleCX") ?? ""
    @State private var braveKey = Keychain.get("brave") ?? ""

    var body: some View {
        FoldingBox("Ingredients", id: "ingredients", summary: model.lookUpProducts ? "On · \(model.shopDomains.count) sites" : "Off") {
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Spot the product in each take and look up its ingredients", isOn: $model.lookUpProducts)
                Text("Only when you present one (\u{201C}new product…\u{201D}, \u{201C}I\u{2019}ve got this…\u{201D}, or hold it up to the phone). It reads the barcode or the label and finds the product in INCIDecoder and Open Beauty Facts on its own \u{2014} no keys or accounts needed. Nothing is looked for while you film: once a take's file arrives, this Mac reads frames from it (where you held something up or named it), so the phone sends no pictures for this.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                DisclosureGroup(isExpanded: $showKeys) {
                    VStack(alignment: .leading, spacing: 6) {
                        SecureField("Google Cloud API key", text: $googleKey)
                        TextField("Google search engine ID (cx)", text: $googleCX)
                        SecureField("Brave Search API key (optional)", text: $braveKey)
                        Text("In Google Cloud Console enable \u{201C}Cloud Vision API\u{201D} (Google image search of the close-up) and \u{201C}Custom Search API\u{201D}, then make an API key. Create the engine ID at programmablesearchengine.google.com with \u{201C}Search the entire web\u{201D} on. Close-ups are sent to Google. Not needed: without keys it reads the label and searches the free product databases.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Save keys") {
                            Keychain.set(googleKey.trimmingCharacters(in: .whitespaces), for: "google")
                            Keychain.set(googleCX.trimmingCharacters(in: .whitespaces), for: "googleCX")
                            Keychain.set(braveKey.trimmingCharacters(in: .whitespaces), for: "brave")
                            showKeys = false
                        }
                    }
                    .textFieldStyle(.roundedBorder)
                } label: {
                    Label(googleKey.isEmpty ? "Optional: add Google image search" : "Google image search: on",
                          systemImage: googleKey.isEmpty ? "key" : "checkmark.seal")
                        .font(.caption)
                }
                Text("Searched in this order (then Open Beauty Facts):")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(model.shopDomains, id: \.self) { domain in
                    HStack {
                        Image(systemName: "globe")
                        Text(domain)
                        Spacer()
                        Button {
                            if let i = model.shopDomains.firstIndex(of: domain), i > 0 {
                                model.moveDomain(from: IndexSet(integer: i), to: i - 1)
                            }
                        } label: { Image(systemName: "arrow.up") }
                            .buttonStyle(.borderless)
                            .disabled(model.shopDomains.first == domain)
                        Button { model.removeDomain(domain) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                HStack {
                    TextField("Add a site, e.g. dermstore.com", text: $newDomain)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(add)
                    Button("Add", action: add).disabled(newDomain.isEmpty)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func add() {
        model.addDomain(newDomain)
        newDomain = ""
    }
}

/// Fix the product name or ingredients for a take, or search again.
private struct ProductEditor: View {
    @ObservedObject var model: ReceiverModel
    let take: ReceivedTake
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var ingredients = ""
    @State private var upc = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(take.info.displayName) — product").font(.headline)
            TextField("Brand and product name", text: $name)
                .textFieldStyle(.roundedBorder)
            HStack {
                TextField("UPC (the number under the barcode)", text: $upc)
                    .textFieldStyle(.roundedBorder)
                Button("Look up UPC") {
                    model.lookUpUPC(take, code: upc)
                    dismiss()
                }
                .disabled(upc.filter(\.isNumber).count < 8)
            }
            Text("Ingredients").font(.subheadline)
            TextEditor(text: $ingredients)
                .font(.body)
                .frame(minHeight: 160)
                .border(Color.secondary.opacity(0.3))
            if let source = take.product?.source, let url = URL(string: source) {
                Link("Found on \(url.host ?? source)", destination: url).font(.caption)
            }
            HStack {
                Button("Search again") {
                    model.lookUpAgain(take, name: name)
                    dismiss()
                }
                Button("Remove", role: .destructive) {
                    model.setProduct(take, name: "", ingredients: "")
                    dismiss()
                }
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    model.setProduct(take, name: name, ingredients: ingredients)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 520)
        .onAppear {
            name = take.product?.name ?? ""
            ingredients = take.product?.ingredients ?? ""
            upc = take.product?.upc ?? ""
        }
    }
}
#endif
