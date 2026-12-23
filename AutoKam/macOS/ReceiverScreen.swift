#if os(macOS)
import SwiftUI
import AppKit

struct ReceiverScreen: View {
    @ObservedObject var model: ReceiverModel
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var tour = LayoutTour.shared
    @AppStorage("walkthroughSeen") private var walkthroughSeen = false
    @State private var showWalkthrough = false
    @State private var showProjects = false
    @State private var deleteError: String?

    var body: some View {
        HSplitView {
            PhonePane(model: model)
                .frame(minWidth: 380, idealWidth: 460, maxWidth: 640)
                .layoutTourPane(.phone)
            TakesPane(model: model)
                .frame(minWidth: 460)
                .layoutTourPane(.takes)
        }
        // Steps that point at the toolbar or the menu bar have nothing in the panes to show,
        // so their card sits over the whole window.
        .overlay { LayoutTourFloatingCard() }
        // Photos dropped in: the photo window comes up to show them.
        .onChange(of: model.photoWindowRequest) { _, _ in openWindow(id: "photos") }
        .toolbar {
            ToolbarItem {
                Button { showProjects = true } label: {
                    Label("Projects", systemImage: "externaldrive")
                }
                .help("See how much space each project uses, and delete projects")
            }
            ToolbarItem {
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                }
                .help("Final Cut, captions, repeated lines, ingredients and where takes are saved (Command-comma)")
            }
            ToolbarItem {
                Menu {
                    HelpLink(topic: nil, title: "AutoKam Help", icon: "book")
                    Button { showWalkthrough = true } label: {
                        Label("Walkthrough", systemImage: "play.rectangle")
                    }
                    Button { tour.start() } label: {
                        Label("Tour of the Main Screen", systemImage: "hand.point.up.left")
                    }
                } label: {
                    Label("Help", systemImage: "questionmark.circle")
                }
                .help("Help, the walkthrough, and the tour of this screen")
            }
        }
        .sheet(isPresented: $showWalkthrough) {
            WalkthroughView {
                walkthroughSeen = true
                showWalkthrough = false
                // A first open: the tour of the layout follows the walkthrough.
                tour.startIfNew()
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
            if !walkthroughSeen {
                showWalkthrough = true
            } else {
                tour.startIfNew()
            }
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


private struct PhonePane: View {
    @ObservedObject var model: ReceiverModel
    @AppStorage("showPhoneDetails") private var showDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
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

            header
                .layoutTourTarget("phone")

            if let frames = model.phoneStatus?.framesDropped {
                HStack {
                    Label("The last take lost \(frames) frame\(frames == 1 ? "" : "s"). It was filmed to the end and saved.",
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
                            repeatBadge(note)
                                .padding(.top, 12)
                            Spacer()
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            } else {
                // Mac View off: no empty space where the picture was; the notes below take it.
                if let note = model.repeatNote { repeatBadge(note) }
            }

            FilmingControls(model: model)
                .layoutTourTarget("controls")

            gestureLine
                .layoutTourTarget("gestures")

            GroupBox {
                VStack(alignment: .leading, spacing: 6) {
                    TextEditor(text: $model.notes)
                        .font(.body)
                        .frame(minHeight: 80, maxHeight: model.macView ? 160 : .infinity)
                    let parts = FilmingNotes.parts(model.notes).count
                    Text(parts == 0
                         ? "One paragraph per part, with a blank line between parts. The phone shows the part you're on."
                         : "\(parts) part\(parts == 1 ? "" : "s"). The phone shows the part you're on.\(model.hasPhone ? "" : " They go to the phone when it connects.")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Text("Notes to read while filming").font(.headline)
            }
            .frame(maxHeight: model.macView ? nil : .infinity, alignment: .top)
            .layoutTourTarget("notes")
        }
        .padding()
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "iphone")
                .font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.phoneName ?? "Waiting for your iPhone…")
                    .font(.headline)
                Text(shortStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(fullStatus)
                if showDetails {
                    Text(fullStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            Button {
                showDetails.toggle()
            } label: {
                Image(systemName: showDetails ? "info.circle.fill" : "info.circle")
            }
            .buttonStyle(.borderless)
            .help(showDetails ? "Hide the phone details" : "Show every phone detail: CPU, heat, hand checks, live view, storage")
            Spacer()
            Toggle("Mac View", isOn: $model.macView)
                .toggleStyle(.switch)
                .controlSize(.small)
                .help("Off: the iPhone sends this Mac no pictures at all, and no live picture shows here.")
            Circle()
                .fill(model.hasPhone ? Color.green : (model.listening ? Color.orange : Color.red))
                .frame(width: 10, height: 10)
                .padding(.top, 4)
        }
    }

    private func repeatBadge(_ note: String) -> some View {
        Label(note, systemImage: "arrow.uturn.backward.circle.fill")
            .font(.callout.weight(.semibold))
            .lineLimit(2)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Color.orange.opacity(0.9), in: Capsule())
            .foregroundStyle(.black)
    }

    /// What each hand sign does right now, as the phone reports it, on one line.
    private var gestureLine: some View {
        HStack(spacing: 12) {
            ForEach(HandGesture.allCases, id: \.self) { gesture in
                let said = model.phoneStatus?.gestureMeanings?[gesture.rawValue] ?? gesture.meaning
                let action = GestureAction.allCases.first { $0.meaning == said }
                    ?? GestureAction.allCases.first { $0.standardGesture == gesture } ?? .start
                let meaning = action == .cut && model.phoneStatus?.peaceWaits == true
                    ? said + ", then wait for \(GestureAction.start.standardGesture.emoji)" : said
                HStack(spacing: 4) {
                    Text(gesture.emoji)
                    Text(meaning)
                        .foregroundStyle(action.tint)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .help("One hand inside the corner box on the phone screen, held for a moment. To stop without keeping, use Record / Stop here or the record button on the phone. Every take lands in All Takes; kept takes are also copied to Good Takes with the hand sign trimmed off.")
    }

    /// The few things worth seeing at a glance. Everything else is under the info button.
    private var shortStatus: String {
        if let error = model.listenerError { return "Network problem: \(error)" }
        guard let status = model.phoneStatus else {
            return model.listening ? "AutoKam is ready on this Mac" : "Starting…"
        }
        var parts = ["\(status.camera) camera", status.resolution]
        if let battery = status.battery { parts.append("Battery \(Int(battery * 100))%") }
        if let load = status.load, load.heat > 0 {
            parts.append("Heat " + ["normal", "warm", "hot", "too hot"][min(max(load.heat, 0), 3)])
        }
        if status.pendingUploads > 0 { parts.append("\(status.pendingUploads) waiting to send") }
        if let free = status.freeBytes, let rate = status.bytesPerSecond, rate > 0 {
            parts.append("\(StorageText.time(StorageText.secondsLeft(free: free, bytesPerSecond: rate))) of filming left")
        }
        return parts.joined(separator: " · ")
    }

    private var fullStatus: String {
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
                if let countdown = status.countdown, countdown > 0 {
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

}

private struct TakesPane: View {
    @ObservedObject var model: ReceiverModel
    @State private var search = ""
    @State private var dropTargeted = false
    @State private var draftSession = ""
    @State private var showAll = false
    @State private var renameProblem: String?
    @FocusState private var nameFocused: Bool
    @Environment(\.openWindow) private var openWindow

    private func rename() {
        guard draftSession != model.sessionName else { return }
        renameProblem = model.renameSession(to: draftSession)
        if renameProblem != nil { draftSession = model.sessionName }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    TextField("Session name", text: $draftSession)
                        .textFieldStyle(.roundedBorder)
                        .font(.title3)
                        .focused($nameFocused)
                        .onSubmit { rename() }
                        .help("Type a new name and press Return to rename this session and its folder. Every take stays with it.")
                    if draftSession != model.sessionName {
                        Button("Rename") { rename() }
                    }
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
                    Button {
                        model.newSession()
                    } label: {
                        Label("New Session", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .help("Start a fresh folder (and a fresh event in Final Cut) for a new video")
                }
                if let renameProblem {
                    Text(renameProblem)
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            }
            .layoutTourTarget("session")

            FinalCutCard(model: model)
                .layoutTourTarget("finalcut")

            HStack(spacing: 8) {
                TextField("Search takes: words you said, product, take name", text: $search)
                    .textFieldStyle(.roundedBorder)
                Picker("", selection: $showAll) {
                    Text("This session").tag(false)
                    Text("Everything").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Button {
                    openWindow(id: "photos")
                } label: {
                    let count = model.sessionHeldPhotos.count
                    Label(count == 0 ? "Photos" : "Photos (\(count))", systemImage: "photo.on.rectangle")
                }
                .fixedSize()
                .help("Your product photos for this session: what each one is, its ingredients and its take")
                Menu {
                    Button("Open All Takes") { model.openSessionFolder() }
                    Button("Open Good Takes") { model.openGoodFolder() }
                    Divider()
                    Button("Show the AutoKam Folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.rootURL])
                    }
                    Button("Change Where Takes Are Saved…") { model.chooseFolder() }
                } label: {
                    Label("Folders", systemImage: "folder")
                }
                .fixedSize()
                .help("Open All Takes or Good Takes in Finder. Takes are saved in \(model.rootURL.path)")
            }
            .layoutTourTarget("search")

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
                    Text("Drop your product photos here any time, before filming too, and old videos to use as takes.")
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .dropDestination(for: URL.self) { urls, _ in
                    model.addPhotos(urls)
                    return true
                } isTargeted: { dropTargeted = $0 }
                .overlay {
                    if dropTargeted {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
                            .overlay(Text("Drop product photos or videos: each photo waits for its take, each video becomes a take")
                                .font(.headline).padding(8)
                                .background(.regularMaterial, in: Capsule()))
                            .allowsHitTesting(false)
                    }
                }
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
                            .overlay(Text("Drop product photos or videos: photos go on their takes, videos become takes")
                                .font(.headline).padding(8)
                                .background(.regularMaterial, in: Capsule()))
                            .allowsHitTesting(false)
                    }
                }
            }

            HStack(spacing: 6) {
                let good = model.sessionTakes.filter { $0.info.good }.count
                Text("\(model.sessionTakes.count) takes in this session · \(good) kept")
                Spacer()
                Image(systemName: "photo.on.rectangle")
                Text(model.photoNote ?? "Drag product photos onto a take to put them in the edit.")
                    .lineLimit(1)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding()
        .onAppear { draftSession = model.sessionName }
        .onChange(of: model.sessionName) { _, name in draftSession = name; renameProblem = nil }
        // Leaving the name box renames, so nothing typed there is lost.
        .onChange(of: nameFocused) { _, focused in if !focused { rename() } }
    }
}

/// The one Final Cut action she uses all the time (send), plus what needs her (the library)
/// and the drag tile after a send. Everything else about Final Cut is in Settings.
private struct FinalCutCard: View {
    @ObservedObject var model: ReceiverModel
    /// The pop-up before the rough cut goes.
    @State private var check: ReceiverModel.SendCheck?

    var body: some View {
        GroupBox {
            if model.fcpInstalled {
                VStack(alignment: .leading, spacing: 8) {
                    if model.fcpLibrary == nil {
                        HStack {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text(model.fcpNeedsLibrary ? "Takes are waiting. Choose the Final Cut library to import into."
                                                       : "Choose the Final Cut library to import into, so Final Cut never has to ask.")
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button("Choose Library…") { model.chooseFinalCutLibrary() }
                        }
                    }
                    HStack(spacing: 10) {
                        Button {
                            check = model.sendCheck()
                        } label: {
                            Label(model.roughCutSending ? "Sending…" : model.roughCutWasSent() ? "Resend rough cut" : "Send rough cut to Final Cut",
                                  systemImage: "film")
                                .frame(minWidth: 200)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(model.roughCutSending)
                        .help("Puts every take and the timeline into Final Cut as one file, so it asks you once.")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.fcpLibrary.map { "Library: \($0.deletingPathExtension().lastPathComponent)" } ?? "Library: not chosen")
                                .font(.caption)
                                .lineLimit(1)
                            if let status = model.fcpStatus {
                                Text(status)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        Spacer(minLength: 0)
                        HelpLink(topic: "finalcut", title: "What next?")
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                    if model.roughCutWasSent() {
                        AppendFromLastSend(model: model)
                        let photos = model.photosSinceRoughCut().count
                        if photos > 0 {
                            HStack(spacing: 10) {
                                Button {
                                    model.importPhotos()
                                } label: {
                                    Label(model.photosImporting ? "Importing…" : "Import \(photos) photo\(photos == 1 ? "" : "s")",
                                          systemImage: "photo.on.rectangle")
                                }
                                .disabled(model.photosImporting)
                                .help("Puts only the photos you added since the rough cut into this session's event in Final Cut, with the same HDR setting as the rough cut. Nothing else changes.")
                                Text("Added since the rough cut went")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help("Each take is imported into an event named after the session (keyword per segment, kept takes marked Favorite). The rough cut has one clip per segment, in order, with no gaps. A segment with several takes is an audition: the kept (otherwise latest) take plays, the others wait inside it (select it and press Y to swap). Final Cut can't change an existing project from outside, so each rebuild is a new project version.")
            } else {
                Text("Install Final Cut Pro to have takes imported automatically.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } label: {
            Text("Final Cut Pro").font(.headline)
        }
        .sheet(isPresented: Binding(get: { check != nil }, set: { if !$0 { check = nil } })) {
            if let check {
                SendCheckSheet(check: check, resend: model.roughCutWasSent()) {
                    self.check = nil
                    model.sendRoughCut()
                } cancel: {
                    self.check = nil
                }
            }
        }
    }
}

/// Before the rough cut goes: which photos are on which takes, which takes have none, the
/// photos still waiting for a take, and anything to fix first.
private struct SendCheckSheet: View {
    let check: ReceiverModel.SendCheck
    let resend: Bool
    let send: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(resend ? "Send the rough cut again?" : "Send the rough cut to Final Cut?").font(.title3.bold())
            Text("\(check.takes) take\(check.takes == 1 ? "" : "s") from this session.").foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if check.photos.isEmpty {
                        Label("No photos are on any take.", systemImage: "photo").foregroundStyle(.orange)
                    } else {
                        section("Photos on takes", systemImage: "photo",
                                lines: check.photos.map { "\($0.take): \($0.photo)" })
                    }
                    if !check.noPhoto.isEmpty, !check.photos.isEmpty {
                        section("Takes with no photo", systemImage: "photo.badge.exclamationmark", lines: check.noPhoto)
                    }
                    if !check.waiting.isEmpty {
                        section("Photos not on a take yet", systemImage: "hourglass", lines: check.waiting, tint: .orange)
                    }
                    if check.issues.isEmpty {
                        Label("Nothing to fix.", systemImage: "checkmark.circle").foregroundStyle(.green)
                    } else {
                        section("To fix first", systemImage: "exclamationmark.triangle", lines: check.issues, tint: .orange)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 360)
            HStack {
                Spacer()
                Button("Not Yet", action: cancel).keyboardShortcut(.cancelAction)
                Button(resend ? "Send Again" : "Send to Final Cut", action: send).keyboardShortcut(.defaultAction)
                    .disabled(check.takes == 0)
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    private func section(_ title: String, systemImage: String, lines: [String], tint: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: systemImage).font(.headline).foregroundStyle(tint)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text("• " + line).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct TakeRow: View {
    @ObservedObject var model: ReceiverModel
    @Environment(\.openWindow) private var openWindow
    let take: ReceivedTake
    let showSession: Bool
    @State private var editingProduct = false

    var body: some View {
        HStack(spacing: 12) {
            statusIcon
                .frame(width: 22)
            // Every picture tagged to this clip.
            ForEach(model.photoPaths(on: take), id: \.self) { photo in
                if let image = NSImage(contentsOfFile: photo) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .help("\(model.heldPhotos.first { $0.path == photo }?.name ?? "Product photo"): shown in the edit on this clip")
                }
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
            Button("Preview") {
                model.previewTake = take.id
                openWindow(id: "preview")
            }
            .disabled(take.finalPath == nil)
            Button("Open") { model.open(take) }.disabled(take.finalPath == nil)
            Button("Show in Finder") { model.reveal(take) }
            Button("Product & Ingredients…") { editingProduct = true }
            ForEach(model.photoPaths(on: take), id: \.self) { photo in
                Button("Remove \(model.heldPhotos.first { $0.path == photo }?.name ?? "Product Photo")") {
                    model.removePhoto(photo, from: take)
                }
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
/// AutoKam › Settings (Command-comma, or the gear in the toolbar). The things set once and
/// left alone, moved off the main screen so the main screen keeps only what she does while
/// filming and sending.
struct MacSettingsView: View {
    @ObservedObject var model: ReceiverModel

    var body: some View {
        TabView {
            FinalCutSettings(model: model)
                .tabItem { Label("Final Cut", systemImage: "film") }
            CaptionSettings(model: model)
                .tabItem { Label("Captions", systemImage: "captions.bubble") }
            IngredientsSettings(model: model)
                .tabItem { Label("Ingredients", systemImage: "drop.fill") }
            StorageSettings(model: model)
                .tabItem { Label("Takes Folder", systemImage: "folder") }
        }
        .frame(width: 600, height: 480)
    }
}

private struct FinalCutSettings: View {
    @ObservedObject var model: ReceiverModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if model.fcpInstalled {
                    HStack {
                        Image(systemName: "film")
                        Text(model.fcpLibrary.map { "Library: \($0.deletingPathExtension().lastPathComponent)" }
                             ?? "Library: not chosen")
                            .lineLimit(1)
                        Spacer()
                        Button("Choose Library…") { model.chooseFinalCutLibrary() }
                    }
                    Divider()
                    Toggle("Chapter markers in the rough cut (one at the start of each part)", isOn: $model.chapterMarkers)
                    Text("Off: no chapter markers on the timeline and no chapter list in \u{201C}Chapters and ad breaks.txt\u{201D}. On: each part starts with a chapter marker named from your notes, for YouTube chapters.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Text("Product photos in an HDR rough cut")
                        Spacer()
                        Picker("", selection: $model.photoHDR) {
                            ForEach(FinalCut.PhotoHDR.allCases) { Text($0.label).tag($0) }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 280)
                        .disabled(!model.fcpConvertsPhotos)
                    }
                    Text(model.fcpConvertsPhotos
                         ? "Your photos are standard (SDR) pictures. When your takes are HDR, AutoKam sets Final Cut's Color Conform on each photo (Manual, SDR to 75% or 100% HDR (HLG)), so you don't have to convert them by hand. You can still change it on any photo in Final Cut's Video inspector. It applies from the next send."
                         : "Final Cut Pro on this Mac is older than 10.7, which can't take the conversion from AutoKam, so your photos go in as they are.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Divider()
                    OverlayPlacement(model: model)
                    Divider()
                    Toggle("Copy takes into the library (then AutoKam offers to delete its copy)", isOn: $model.fcpCopyMedia)
                    Toggle("Also import each take as it arrives (Final Cut asks every time)", isOn: $model.fcpImportTakes)
                    Toggle("Also rebuild the rough cut whenever a take is kept (Final Cut asks every time)", isOn: $model.fcpAutoTimeline)
                } else {
                    Text("Install Final Cut Pro to have takes imported automatically.")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
    }
}

private struct CaptionSettings: View {
    @ObservedObject var model: ReceiverModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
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
                Divider()
                Text("Repeated lines").font(.headline)
                Toggle("Point it out when a take has a line said twice after a pause", isOn: $model.noticeRepeats)
                Text("Read from the take's own captions once its file arrives on this Mac. Nothing listens while you film, and the phone sends no separate sound.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
    }
}

private struct StorageSettings: View {
    @ObservedObject var model: ReceiverModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Takes are saved in").font(.headline)
            HStack(spacing: 8) {
                Image(systemName: "folder")
                Text(model.rootURL.path)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Spacer()
                Button("Change…") { model.chooseFolder() }
                Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([model.rootURL]) }
            }
            Text("Each session gets its own folder in here, with All Takes and Good Takes inside. Projects in the toolbar shows how much space each one uses.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }
}

/// The shop sites searched for ingredients, and the automatic lookup switch.
private struct IngredientsSettings: View {
    @ObservedObject var model: ReceiverModel
    @State private var newDomain = ""
    @State private var showKeys = false
    @State private var googleKey = Keychain.get("google") ?? ""
    @State private var googleCX = Keychain.get("googleCX") ?? ""
    @State private var braveKey = Keychain.get("brave") ?? ""

    var body: some View {
        ScrollView {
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
            .padding()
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
