import SwiftUI

@main
struct AudioControlApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        // A normal window and Dock icon, so the app is reachable even if the menu bar icon is hidden.
        Window("AudioControl", id: AppDelegate.windowID) {
            MixerView(mixer: delegate.mixer, updater: delegate.updater, micShortcut: delegate.micShortcut)
        }
        .commands {
            CommandGroup(after: .appInfo) { CheckForUpdatesItem(updater: delegate.updater) }
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)

        MenuBarExtra("AudioControl", systemImage: "slider.vertical.3") {
            MixerView(mixer: delegate.mixer, updater: delegate.updater).environment(\.isOnGlass, true)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let windowID = "main"

    let mixer: Mixer
    let updater: Updater
    let micShortcut: MicShortcut
    private var window: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue == Self.windowID && $0.isVisible } }

    override init() {
        #if DEBUG
        let demo = Demo.ifAsked
        mixer = demo?.mixer ?? Mixer()
        updater = demo?.updater ?? Updater()
        #else
        mixer = Mixer()
        updater = Updater()
        #endif
        let notice = MicNotice(mixer: mixer)
        micShortcut = MicShortcut { [mixer] in
            mixer.toggleMicMute()
            notice.show()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        updater.willRestart = { [weak self] release in
            let frame = self?.window?.frame
            Handover(version: release.version, window: frame.map { CGPoint(x: $0.minX, y: $0.maxY) }).leave()
        }
        // It isn't on the screen yet, so it can still go unnoticed. At login, the menu bar icon is enough.
        if openedAtLogin { window?.close() }
        if let handover = Handover.take() {
            updater.welcome()
            if let place = handover.window {
                let isOnScreen = NSScreen.screens.contains { $0.frame.insetBy(dx: 0, dy: -1).contains(place) }
                if isOnScreen { window?.setFrameTopLeftPoint(place) }
            } else {
                window?.close()  // as it was before the update
            }
        }
        #if DEBUG
        if Demo.ifAsked != nil { return }
        #endif
        updater.start()
    }

    /// Whether macOS opened the app because the user logged in. It only says so while the app finishes launching.
    private var openedAtLogin: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}

struct CheckForUpdatesItem: View {
    let updater: Updater
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Check for Updates…") {
            openWindow(id: AppDelegate.windowID)  // where the answer shows up
            Task { await updater.check() }
        }
    }
}
