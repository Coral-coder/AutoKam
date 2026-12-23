#if os(macOS)
import SwiftUI
import AppKit
import ImageIO

/// The session's product photos in a grid: what each one was identified as (or that it
/// wasn't), where its ingredients came from, and which take it's on. Names can be changed.
struct PhotoGridView: View {
    @ObservedObject var model: ReceiverModel
    @AppStorage("photoGridSize") private var size = 200.0
    @State private var targeted = false
    @State private var pinchFrom: Double?

    var body: some View {
        let photos = model.sessionHeldPhotos
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("Photos for \(model.sessionName)").font(.headline)
                Text("\(photos.count)").foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "photo").imageScale(.small)
                Slider(value: $size, in: 110...480).frame(width: 180)
                Image(systemName: "photo").imageScale(.large)
            }
            .padding(12)
            Divider()
            if photos.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "photo.on.rectangle.angled").font(.system(size: 40))
                    Text("Drop your product photos here").font(.headline)
                    Text("Before or after filming. Each one is identified now and goes on its take once that's on this Mac.")
                        .multilineTextAlignment(.center)
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding()
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: size), spacing: 14, alignment: .top)], spacing: 14) {
                        ForEach(photos) { photo in
                            PhotoCell(model: model, photo: photo, size: size)
                        }
                    }
                    .padding(14)
                }
                // Pinch to make the pictures bigger or smaller.
                .simultaneousGesture(MagnifyGesture()
                    .onChanged { value in
                        let from = pinchFrom ?? size
                        pinchFrom = from
                        size = min(480, max(110, from * value.magnification))
                    }
                    .onEnded { _ in pinchFrom = nil })
            }
        }
        .frame(minWidth: 420, minHeight: 320)
        .dropDestination(for: URL.self) { urls, _ in
            model.addPhotos(urls)
            return true
        } isTargeted: { targeted = $0 }
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
    }
}

private struct PhotoCell: View {
    @ObservedObject var model: ReceiverModel
    let photo: HeldPhoto
    let size: Double
    @State private var draft = ""
    @State private var showIngredients = false
    @State private var ingredientsDraft = ""
    @State private var showClips = false
    @FocusState private var naming: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Thumbnail(path: photo.path, size: size)
                    .frame(width: size, height: size)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .onTapGesture(count: 2) { NSWorkspace.shared.open(URL(fileURLWithPath: photo.path)) }
                    .draggable(URL(fileURLWithPath: photo.path))
                    .help("Double-click to open it. Drag it onto a take to put it there.")
                Button {
                    model.removeHeld(photo.id)
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.title3).symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.55))
                }
                .buttonStyle(.plain)
                .padding(6)
                .help("Take this photo out (its copy stays in the session's Product Photos folder)")
            }
            TextField("Product name", text: $draft)
                .textFieldStyle(.roundedBorder)
                .focused($naming)
                .onSubmit { model.renameHeld(photo.id, to: draft) }
                .onChange(of: naming) { _, focused in if !focused { model.renameHeld(photo.id, to: draft, confirm: false) } }
            identity
            ingredients
            clipChecks
        }
        .frame(width: size, alignment: .leading)
        .onAppear { draft = photo.name }
        .onChange(of: photo.name) { _, name in if !naming { draft = name } }
    }

    @ViewBuilder private var identity: some View {
        switch photo.found {
        case .looking:
            Label("Reading the photo…", systemImage: "hourglass").font(.caption).foregroundStyle(.secondary)
        case .barcode:
            Label("Identified from its barcode", systemImage: "barcode").font(.caption).foregroundStyle(.secondary)
        case .database:
            Label("Identified from the label", systemImage: "checkmark.seal").font(.caption).foregroundStyle(.secondary)
        case .typed:
            Label("Named by you", systemImage: "pencil").font(.caption).foregroundStyle(.secondary)
        case .notFound:
            VStack(alignment: .leading, spacing: 2) {
                Label("Not identified: this is the file name", systemImage: "questionmark.circle")
                    .font(.caption).foregroundStyle(.orange)
                if let maybe = photo.maybe {
                    Button("Could be \(maybe). Use this name") { model.renameHeld(photo.id, to: maybe) }
                        .buttonStyle(.link).font(.caption)
                        .help("The label only partly matches this product, so check it before you use it.")
                }
            }
        }
    }

    @ViewBuilder private var ingredients: some View {
        HStack(spacing: 4) {
            if photo.ingredientsLooking {
                Label("Looking up ingredients…", systemImage: "magnifyingglass").foregroundStyle(.secondary)
            } else if photo.ingredients != nil {
                Label(photo.ingredientsSource == "typed" ? "Ingredients typed by you" : "Ingredients from \(photo.sourceLabel ?? "the web")",
                      systemImage: "list.bullet").foregroundStyle(.secondary)
            } else if photo.nameIsProduct {
                Label("No ingredients found", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else {
                Label("Name it to look up its ingredients", systemImage: "list.bullet").foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button(photo.ingredients == nil ? "Add…" : "Show…") {
                ingredientsDraft = photo.ingredients ?? ""
                showIngredients = true
            }
            .buttonStyle(.link)
            .popover(isPresented: $showIngredients) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(photo.name).font(.headline)
                    if let source = photo.ingredientsSource, source != "typed" {
                        Text("From \(source)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    TextEditor(text: $ingredientsDraft)
                        .font(.body)
                        .frame(width: 380, height: 220)
                    HStack {
                        Spacer()
                        Button("Cancel") { showIngredients = false }
                        Button("Save") {
                            model.setHeldIngredients(photo.id, to: ingredientsDraft)
                            showIngredients = false
                        }
                        .keyboardShortcut(.defaultAction)
                    }
                }
                .padding()
            }
        }
        .font(.caption)
    }

    private var onTake: String {
        let names = photo.takes.compactMap { id in model.takes.first { $0.id == id }?.info.displayName }
        return names.isEmpty ? "Waiting for its take" : "On " + names.joined(separator: ", ")
    }

    /// Her ask (Dec 23): which clips this picture goes on, by checkbox. What's checked is what's
    /// used, whatever is said on camera.
    @ViewBuilder private var clipChecks: some View {
        HStack(spacing: 4) {
            Text(onTake).font(.caption).foregroundStyle(photo.takes.isEmpty ? .secondary : .primary)
                .lineLimit(3)
            Spacer(minLength: 0)
            Button("Clips…") { showClips = true }
                .buttonStyle(.link).font(.caption)
                .disabled(model.clips(for: photo).isEmpty)
                .help("Check the clips this picture goes on")
                .popover(isPresented: $showClips) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(photo.name) goes on").font(.headline)
                        Text("It shows where \"\(photo.name)\" is said in the clip.").font(.caption).foregroundStyle(.secondary)
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(model.clips(for: photo)) { take in
                                    HStack(spacing: 6) {
                                        Toggle(take.info.displayName, isOn: Binding(
                                            get: { model.heldPhotos.first { $0.id == photo.id }?.takes.contains(take.id) == true },
                                            set: { model.setPhoto(photo.id, on: take.id, $0) }))
                                        .toggleStyle(.checkbox)
                                        // The name is the trigger: where it's said is where it shows.
                                        if photo.takes.contains(take.id), take.captions != nil,
                                           ReceiverModel.nameSaid(photo.name, in: take) == nil {
                                            Text("\"\(photo.name)\" isn't said here").font(.caption).foregroundStyle(.orange)
                                        }
                                    }
                                }
                            }
                        }
                        .frame(minWidth: 240, maxHeight: 360)
                    }
                    .padding()
                }
        }
    }
}

/// A photo, read at about the size it's shown (not the whole file every time).
private struct Thumbnail: View {
    let path: String
    let size: Double
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                ProgressView().controlSize(.small)
            }
        }
        // Read again only when the picture gets much bigger than what was read.
        .task(id: "\(path)|\(Int(size / 160))") {
            let pixels = Int(size * 2)
            let cg = await Task.detached(priority: .userInitiated) { Self.load(path, pixels: pixels) }.value
            image = cg.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        }
    }

    private static func load(_ path: String, pixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: pixels]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
#endif
