import SwiftUI

@main
struct AutoKamApp: App {
    @Environment(\.scenePhase) private var scenePhase

    #if os(iOS)
    @UIApplicationDelegateAdaptor(OrientationLock.self) private var orientationLock
    @StateObject private var model = CameraAppModel()

    var body: some Scene {
        WindowGroup {
            CameraScreen(model: model, link: model.link, store: model.store)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { model.enteredBackground() }
                    // Keep the screen awake whenever AutoKam is in front.
                    UIApplication.shared.isIdleTimerDisabled = phase == .active
                }
        }
    }
    #else
    @StateObject private var model = ReceiverModel()
    @StateObject private var ideas = IdeasStore()

    var body: some Scene {
        WindowGroup("AutoKam") {
            ReceiverScreen(model: model)
                .frame(minWidth: 900, minHeight: 580)
                .toolbar { ToolbarItem { IdeasButton(store: ideas) } }
                .task { ideas.start(model: model) }
        }
        .defaultSize(width: 1180, height: 720)
        .commands {
            CommandGroup(replacing: .help) { HelpMenuItem() }
            CommandGroup(after: .windowList) { IdeasMenuItem() }
        }

        Window("Project Halcyon", id: "ideas") {
            IdeasView(store: ideas, model: model)
        }
        .defaultSize(width: 1240, height: 780)

        Window("Product Photos", id: "photos") {
            PhotoGridView(model: model)
        }
        .defaultSize(width: 900, height: 640)

        Window("Picture Library", id: "library") {
            LibraryView(model: model)
        }
        .defaultSize(width: 900, height: 640)

        Window("Preview", id: "preview") {
            TakePreviewView(model: model)
        }
        .defaultSize(width: 960, height: 600)

        Window("AutoKam Help", id: "help") {
            HelpView()
        }
        .defaultSize(width: 860, height: 620)

        Settings {
            MacSettingsView(model: model)
        }
    }
    #endif
}

#if os(iOS)
import UIKit

/// Lets the app lock the screen to portrait or landscape (or follow the phone).
final class OrientationLock: NSObject, UIApplicationDelegate {
    static var mask: UIInterfaceOrientationMask = .allButUpsideDown

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.mask
    }

    static func apply(_ mask: UIInterfaceOrientationMask) {
        self.mask = mask
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                // Every screen on show, including sheets such as Settings.
                var controller = window.rootViewController
                while let current = controller {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    controller = current.presentedViewController
                }
            }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
                DispatchQueue.main.async { lastError = error.localizedDescription }
            }
        }
    }

    /// Why iOS last refused to turn the screen, if it did.
    static var lastError: String?

    /// Whether the screen is currently turned a way the mask allows.
    static var screenMatches: Bool {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes
        where scene.activationState == .foregroundActive {
            let now: UIInterfaceOrientationMask
            switch scene.interfaceOrientation {
            case .portrait: now = .portrait
            case .landscapeLeft: now = .landscapeLeft
            case .landscapeRight: now = .landscapeRight
            case .portraitUpsideDown: now = .portraitUpsideDown
            default: return true
            }
            return mask.contains(now)
        }
        return true
    }
}
#endif
