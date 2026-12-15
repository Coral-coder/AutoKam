#if os(macOS)
import SwiftUI
import AppKit
import Combine
import MediaPlayer

/// The filming buttons, one row, in the same order and with the same meaning as her Bluetooth
/// remote: Redo (Left Arrow), Record / Stop (Return), Next part (Right Arrow), and Keep. The
/// phone decides what each does from what it's doing right then (PhoneMediaControls.swift).
/// Command-T, Command-R, Command-G and Command-K, and the older Option-Command keys, still work.
struct FilmingControls: View {
    @ObservedObject var model: ReceiverModel

    var body: some View {
        let status = model.phoneStatus
        let recording = status?.recording ?? false
        let countingIn = status?.countdown != nil
        let busy = recording || countingIn
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                Button {
                    model.send(.back)
                } label: {
                    Label("Redo", systemImage: "arrow.counterclockwise")
                        .frame(maxWidth: .infinity)
                }
                .keyboardShortcut("t", modifiers: .command)
                .help("While filming: scrap this try and start the same part again. Not filming: start a take. Remote: Left Arrow (Command-T).")

                Button {
                    model.send(.playPause)
                } label: {
                    Label(busy ? "Stop" : "Record", systemImage: busy ? "stop.fill" : "record.circle")
                        .frame(maxWidth: .infinity)
                }
                .keyboardShortcut("r", modifiers: .command)
                .tint(.red)
                .help("Start filming, or stop (also cancels a count-in). Stopping here doesn't mark the take as a keeper. Remote: Return (Command-R).")

                Button {
                    model.send(.forward)
                } label: {
                    Label("Next part", systemImage: "forward.end.fill")
                        .frame(maxWidth: .infinity)
                }
                .keyboardShortcut("g", modifiers: .command)
                .help("While filming: keep this take and count in the next part. Not filming: move to the next part without filming. Remote: Right Arrow (Command-G).")

                Button {
                    model.send(.keep)
                } label: {
                    Label("Keep", systemImage: "hand.thumbsup.fill")
                        .frame(maxWidth: .infinity)
                }
                .keyboardShortcut("k", modifiers: .command)
                .tint(.green)
                .help("While filming: keep this take and stop. Not filming: mark the last take as a keeper (Command-K).")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            HStack(spacing: 10) {
                Text("\u{2190}").frame(maxWidth: .infinity)
                Text("Return").frame(maxWidth: .infinity)
                Text("\u{2192}").frame(maxWidth: .infinity)
                Text("").frame(maxWidth: .infinity)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
        .disabled(!model.hasPhone)
        .background {
            // The older Option-Command keys, kept so nothing she learned stops working.
            Group {
                Button("") { model.send(.back) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                Button("") { model.send(.playPause) }.keyboardShortcut("p", modifiers: [.command, .option])
                Button("") { model.send(.forward) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            }
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityHidden(true)
            .disabled(!model.hasPhone)
        }
        .onAppear { MediaKeys.shared.attach(model) }
    }
}

/// The Mac's media keys (F7, F8, F9 on Mac keyboards) and headphone or Bluetooth remotes
/// connected to the Mac, through MPRemoteCommandCenter. AutoKam reports itself as the Now
/// Playing app only while an iPhone is connected, so the keys go back to Music and the rest
/// when no phone is there.
final class MediaKeys {
    static let shared = MediaKeys()

    private weak var model: ReceiverModel?
    private var watching: AnyCancellable?
    private var commands: [MPRemoteCommand] = []
    private var shownInfo: String?
    private var claimed = false
    private var keyMonitor: Any?
    private var clickMonitor: Any?

    func attach(_ model: ReceiverModel) {
        watchKeys()
        guard self.model !== model else { return }
        self.model = model
        let center = MPRemoteCommandCenter.shared()
        for command in commands { command.removeTarget(nil) }
        commands = []
        handle(center.previousTrackCommand, as: .back)
        handle(center.nextTrackCommand, as: .forward)
        // One key, so every play, pause or toggle press flips between filming and not.
        handle(center.togglePlayPauseCommand, as: .playPause)
        handle(center.playCommand, as: .playPause)
        handle(center.pauseCommand, as: .playPause)
        handle(center.stopCommand, as: .stop)
        // Nothing to seek or skip within: turn those off so they don't show or fire.
        for command in [center.skipForwardCommand, center.skipBackwardCommand,
                        center.seekForwardCommand, center.seekBackwardCommand,
                        center.changePlaybackPositionCommand, center.changePlaybackRateCommand] as [MPRemoteCommand] {
            command.isEnabled = false
        }
        watching = model.$phoneStatus
            .combineLatest(model.$phoneName)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in self?.update() }
        update()
    }

    /// Her small Bluetooth remote types Left Arrow, Right Arrow and Return: back, forward and
    /// play/pause, with no modifier keys held. Installed once for the whole app. A local
    /// monitor only sees keys while AutoKam is the active app. The key is left alone (so it
    /// types or moves as usual) while she's typing in a text box, while a sheet or dialog is up,
    /// with any modifier key held, or with no iPhone connected. Otherwise one press sends one
    /// command, and holding the key down doesn't repeat it.
    ///
    /// Leaving a text box (the session name, search, the notes): a click anywhere that isn't a
    /// text box, Escape, or Return in a one-line box ends the typing, so the remote's keys work
    /// again straight away. Inside the box the arrows and Return type and move as usual.
    private func watchKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if Self.endTyping(for: event) { return nil }
            guard let self, let action = self.remoteAction(for: event) else { return event }
            if !event.isARepeat { self.model?.send(action) }
            return nil
        }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            Self.endTypingOnClick(event)
            return event
        }
    }

    /// The text she's typing in, in a main window (not a sheet or dialog, which keep their own
    /// Escape and Return): a one-line box's field editor or a text view like the notes.
    private static func typing(in window: NSWindow?) -> NSTextView? {
        guard let window, NSApp.modalWindow == nil, window.attachedSheet == nil, window.sheetParent == nil,
              let text = window.firstResponder as? NSTextView else { return nil }
        return text
    }

    /// Escape ends the typing (the key is used up). Return in a one-line box does what it always
    /// did (e.g. Rename) and then ends the typing; Return in the notes still makes a new line.
    /// Returns true if the key was used up here.
    private static func endTyping(for event: NSEvent) -> Bool {
        let held = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.function, .numericPad, .capsLock])
        guard held.isEmpty else { return false }
        let window = event.window ?? NSApp.keyWindow
        guard let window, let text = typing(in: window) else { return false }
        switch event.keyCode {
        case 53: // Escape
            window.makeFirstResponder(nil)
            return true
        case 36, 76: // Return, keypad Enter
            guard text.isFieldEditor else { return false }
            DispatchQueue.main.async {
                if window.firstResponder === text { window.makeFirstResponder(nil) }
            }
            return false
        default:
            return false
        }
    }

    /// A click on anything but a text box ends the typing. The click still does what it does
    /// (presses the button, picks the take, …).
    private static func endTypingOnClick(_ event: NSEvent) {
        guard let window = event.window, let text = typing(in: window), let content = window.contentView else { return }
        // hitTest takes a point in the superview's coordinates.
        let point = content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        guard let hit = content.hitTest(point) else { return } // title bar and the like
        var view: NSView? = hit
        while let v = view {
            // Still in a text box (this one or another): AppKit moves the typing itself.
            if v === text || v is NSText || v is NSTextField { return }
            if let scroll = v as? NSScrollView, scroll.documentView is NSTextView { return }
            view = v.superview
        }
        window.makeFirstResponder(nil)
    }

    /// What a key from the remote means here, or nil to pass it on untouched.
    private func remoteAction(for event: NSEvent) -> RemoteCommand? {
        let action: RemoteCommand
        switch event.keyCode {
        case 123: action = .back        // Left Arrow
        case 124: action = .forward     // Right Arrow
        case 126: action = .partUp      // Up Arrow: next part (only while stopped)
        case 125: action = .partDown    // Down Arrow: previous part (only while stopped)
        case 36, 76: action = .playPause // Return, keypad Enter
        default: return nil
        }
        // Arrow keys carry the function and keypad flags by themselves; caps lock isn't held.
        let held = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.function, .numericPad, .capsLock])
        guard held.isEmpty, let model, model.hasPhone else { return nil }
        guard NSApp.modalWindow == nil else { return nil }
        let window = event.window ?? NSApp.keyWindow
        if let window, window.attachedSheet != nil || window.sheetParent != nil { return nil }
        // Typing: a text field's field editor or a text view.
        if let responder = window?.firstResponder, responder is NSText || responder is NSTextField { return nil }
        return action
    }

    private func handle(_ command: MPRemoteCommand, as action: RemoteCommand) {
        command.isEnabled = false
        command.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.model?.send(action) }
            return .success
        }
        commands.append(command)
    }

    /// Keeps Now Playing in step with the phone. playbackState only applies on macOS and has to
    /// be set every time filming starts or stops, or the keys may not arrive.
    private func update() {
        guard let model else { return }
        let info = MPNowPlayingInfoCenter.default()
        let phone = model.hasPhone
        for command in commands where command.isEnabled != phone { command.isEnabled = phone }
        guard phone, let status = model.phoneStatus else {
            if claimed {
                info.nowPlayingInfo = nil
                info.playbackState = .stopped
                claimed = false
                shownInfo = nil
            }
            return
        }
        claimed = true
        let title: String
        if status.recording {
            title = "Filming"
        } else if status.countdown != nil {
            title = "Counting in"
        } else {
            title = "Ready to film"
        }
        let place: String
        if let segment = status.segment, let take = status.segmentTake {
            place = String(format: "Part %d, take %d", segment, take)
        } else {
            place = String(format: "Take %d", status.takeNumber)
        }
        let key = title + "|" + place
        if key != shownInfo {
            shownInfo = key
            info.nowPlayingInfo = [
                MPMediaItemPropertyTitle: title,
                MPMediaItemPropertyArtist: "AutoKam: " + place,
                MPNowPlayingInfoPropertyPlaybackRate: status.recording ? 1.0 : 0.0,
            ]
        }
        let state: MPNowPlayingPlaybackState = status.recording ? .playing : .paused
        if info.playbackState != state { info.playbackState = state }
    }
}
#endif
