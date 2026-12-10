#if os(iOS)
import SwiftUI
import UIKit
import AVKit

/// Media controls: back redoes the take, play/pause starts and stops, forward goes to the next
/// part. They come from the Mac (its ⏮ ⏯ ⏭ buttons and media keys), from a Bluetooth remote
/// or keyboard paired with the iPhone (see KeyRemote), or, for play/pause, from the iPhone's own
/// buttons (see CaptureButtons). None of them trim the take: only a hand sign or a voice
/// command does that.
extension CameraAppModel {
    func mediaControl(_ command: RemoteCommand) {
        switch command {
        case .back:
            // Same as the Mac's Retake: scrap this try and start the part again, or start a take.
            switch phase {
            case .recording: retake()
            case .idle: startTake()
            case .countdown: break
            }
        case .forward:
            switch phase {
            case .recording:
                // Stop here with no trim, keep this take, move to the next part and count it
                // in straight away (whatever "Peace sign waits" says: she pressed forward).
                stopTake(good: true, quiet: true)
                setSegment(segment + 1)
                showToast("Kept. Part \(segment) next", color: .green)
                startTake(minimumCountIn: settings.minCountIn)
            case .idle:
                // Move to the next part without filming. The play button starts it.
                changeSegment(by: 1)
                showToast("Part \(segment) is next. Press play when you're ready", color: .green)
            case .countdown:
                break
            }
        case .partUp:
            // Parts only change while stopped.
            guard phase == .idle else { break }
            changeSegment(by: 1)
            showToast("Part \(segment)", color: .green)
        case .partDown:
            guard phase == .idle else { break }
            changeSegment(by: -1)
            showToast("Part \(segment)", color: .green)
        case .playPause:
            switch phase {
            case .idle: startTake()
            case .countdown: cancelCountdown()
            case .recording: stopTake(good: false)
            }
        default:
            break
        }
    }
}

/// The iPhone's own capture buttons (volume buttons, and the Camera Control or Action button on
/// phones that have them; AirPods stem clicks on iOS 26 where Apple offers it) start and stop
/// filming, like play/pause. Uses AVCaptureEventInteraction (iOS 17.2 and later), which only
/// reaches an app that is in front and using the camera. While it's on, those buttons don't
/// change the volume. On iOS 17.0 and 17.1 it does nothing.
struct CaptureButtons: UIViewRepresentable {
    var enabled: Bool
    var press: () -> Void

    final class Coordinator {
        var press: () -> Void = {}
        /// The AVCaptureEventInteraction (kept as AnyObject so iOS 17.0 can hold it).
        var interaction: AnyObject?
    }

    /// Lets every touch through to what's underneath.
    final class PassThroughView: UIView {
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PassThroughView {
        let view = PassThroughView()
        view.backgroundColor = .clear
        let coordinator = context.coordinator
        coordinator.press = press
        if #available(iOS 17.2, *) {
            let interaction = AVCaptureEventInteraction { event in
                // Act once per press, when the button comes back up.
                if event.phase == .ended { coordinator.press() }
            }
            interaction.isEnabled = enabled
            view.addInteraction(interaction)
            coordinator.interaction = interaction
        }
        return view
    }

    func updateUIView(_ view: PassThroughView, context: Context) {
        context.coordinator.press = press
        if #available(iOS 17.2, *), let interaction = context.coordinator.interaction as? AVCaptureEventInteraction {
            // Off while the camera isn't running, so the buttons go back to changing the volume.
            if interaction.isEnabled != enabled { interaction.isEnabled = enabled }
        }
    }
}

/// A Bluetooth remote or keyboard paired with the iPhone: Left Arrow is back (redo the take),
/// Right Arrow is forward (next part), Return or Enter is play/pause (start and stop).
///
/// Read with pressesBegan(_:with:) on a view that holds first responder while nothing else
/// does. Apple: UIKit calls it when a physical button is pressed, and the default forwards up
/// the responder chain, so keys this doesn't use are passed on with super. A held key gives one
/// pressesBegan (no repeats), and a key already down is ignored until it comes up. When she
/// taps a text field, the field becomes first responder and gets every key; this view only takes
/// first responder back when the first responder isn't something she types into.
struct KeyRemote: UIViewRepresentable {
    var press: (RemoteCommand) -> Void

    func makeUIView(context: Context) -> KeyRemoteView {
        let view = KeyRemoteView()
        view.backgroundColor = .clear
        view.onKey = press
        return view
    }

    func updateUIView(_ view: KeyRemoteView, context: Context) {
        view.onKey = press
    }
}

final class KeyRemoteView: UIView {
    var onKey: ((RemoteCommand) -> Void)?
    /// Keys this view took on the way down; their up and cancel are kept from UIKit too.
    private var down = Set<UIKeyboardHIDUsage>()
    private var lastFired: CFTimeInterval = 0
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    /// Set by autokamReportFirstResponder, to see who has first responder now.
    fileprivate static weak var foundResponder: UIResponder?

    override var canBecomeFirstResponder: Bool { true }

    /// A key that went down while something else had first responder comes up somewhere else.
    override func becomeFirstResponder() -> Bool {
        down.removeAll()
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        down.removeAll()
        return super.resignFirstResponder()
    }

    /// Touches go through to whatever is underneath.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        timer?.invalidate()
        timer = nil
        guard window != nil else { return }
        let center = NotificationCenter.default
        let names: [Notification.Name] = [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification,
                                          UIApplication.didBecomeActiveNotification, UIWindow.didBecomeKeyNotification]
        for name in names {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self?.claim() }
            })
        }
        // Sheets closing and the like don't say so; look now and then (cheap: nothing to do
        // while this view already has it).
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.claim() }
        DispatchQueue.main.async { [weak self] in self?.claim() }
    }

    /// Takes first responder unless she's typing in something.
    private func claim() {
        guard let window, window.isKeyWindow, !isFirstResponder else { return }
        Self.foundResponder = nil
        UIApplication.shared.sendAction(#selector(UIResponder.autokamReportFirstResponder(_:)), to: nil, from: nil, for: nil)
        if let current = Self.foundResponder, current !== self, current is UITextInput { return }
        _ = becomeFirstResponder()
    }

    private func command(for press: UIPress) -> RemoteCommand? {
        guard let key = press.key, key.modifierFlags.intersection([.command, .control, .alternate]).isEmpty else { return nil }
        switch key.keyCode {
        case .keyboardLeftArrow: return .back
        case .keyboardRightArrow: return .forward
        case .keyboardUpArrow: return .partUp
        case .keyboardDownArrow: return .partDown
        case .keyboardReturnOrEnter, .keypadEnter: return .playPause
        default: return nil
        }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var others = Set<UIPress>()
        for press in presses {
            guard let command = command(for: press), let code = press.key?.keyCode else {
                others.insert(press)
                continue
            }
            // Already down: a repeat, not a new press.
            guard down.insert(code).inserted else { continue }
            fire(command)
        }
        if !others.isEmpty { super.pressesBegan(others, with: event) }
    }

    override func pressesChanged(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let others = presses.filter { !isMine($0, release: false) }
        if !others.isEmpty { super.pressesChanged(others, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let others = presses.filter { !isMine($0, release: true) }
        if !others.isEmpty { super.pressesEnded(others, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let others = presses.filter { !isMine($0, release: true) }
        if !others.isEmpty { super.pressesCancelled(others, with: event) }
    }

    private func isMine(_ press: UIPress, release: Bool) -> Bool {
        guard let code = press.key?.keyCode, down.contains(code) else { return false }
        if release { down.remove(code) }
        return true
    }

    /// One action per press, and none within 0.4 s of the last (a remote that sends a key
    /// twice), or while a sheet (settings, takes, a take playing) is over the camera.
    private func fire(_ command: RemoteCommand) {
        let now = CACurrentMediaTime()
        guard now - lastFired > 0.4 else { return }
        lastFired = now
        guard window?.rootViewController?.presentedViewController == nil else { return }
        onKey?(command)
    }
}

extension UIResponder {
    /// Sent to the first responder (see KeyRemoteView.claim).
    @objc fileprivate func autokamReportFirstResponder(_ sender: Any?) {
        KeyRemoteView.foundResponder = self
    }
}
#endif
