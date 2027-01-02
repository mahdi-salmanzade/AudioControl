import AppKit
import Observation
import SwiftUI

/// Keys that mute the microphone in any app, and turn it back on.
@MainActor @Observable
final class MicShortcut {
    var keys: Shortcut? {
        didSet {
            defaults.set(keys.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.key)
            listen()
        }
    }

    private static let key = "micShortcut"
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let pressed: () -> Void
    @ObservationIgnored private var hotKey: HotKey?

    init(defaults: UserDefaults = .standard, pressed: @escaping () -> Void) {
        self.defaults = defaults
        self.pressed = pressed
        keys = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) }
        listen()
    }

    private func listen() {
        hotKey = nil  // or macOS would say the keys are taken
        hotKey = keys.flatMap { HotKey($0, action: pressed) }
    }
}

/// Says for a moment whether the microphone is on, since the app in front may not show it.
@MainActor
final class MicNotice {
    private let mixer: Mixer
    private lazy var panel = Panel(MicNoticeView(mixer: mixer))
    private var hiding: Task<Void, Never>?

    init(mixer: Mixer) { self.mixer = mixer }

    func show() {
        guard let screen = NSScreen.main else { return }
        let size = CGSize(width: 640, height: 100)  // room for a long name
        panel.setFrame(CGRect(x: screen.frame.midX - size.width / 2, y: screen.visibleFrame.minY + 40, width: size.width, height: size.height),
                       display: true)
        panel.orderFrontRegardless()
        fade(to: 1, seconds: 0.12)
        AccessibilityNotification.Announcement(MicNoticeView.text(mixer)).post()
        hiding?.cancel()
        hiding = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled, let self else { return }
            fade(to: 0, seconds: 0.25)
            try? await Task.sleep(for: .seconds(0.3))
            if !Task.isCancelled { panel.orderOut(nil) }
        }
    }

    private func fade(to alpha: CGFloat, seconds: TimeInterval) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = seconds
            panel.animator().alphaValue = alpha
        }
    }

    private final class Panel: NSPanel {
        init(_ view: some View) {
            super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            isOpaque = false
            backgroundColor = .clear
            hasShadow = false
            ignoresMouseEvents = true
            hidesOnDeactivate = false
            level = .statusBar
            collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            alphaValue = 0
            contentView = NSHostingView(rootView: view)
        }

        /// AppKit draws Liquid Glass flat and gray in windows that aren't active, and this one never is. There's no public way to
        /// ask for the lively version, so this answers the private question AppKit asks itself. If a future macOS stops asking,
        /// the glass just looks flat.
        @objc(_hasActiveAppearance) private func hasActiveAppearance() -> Bool { true }
    }
}

/// It follows the microphone itself, so it never says "muted" when that didn't work.
private struct MicNoticeView: View {
    let mixer: Mixer

    static func text(_ mixer: Mixer) -> String {
        guard let name = mixer.micName else { return String(localized: "No microphone") }
        guard mixer.micCanMute else { return String(localized: "\(name) can’t be muted from macOS.") }
        return mixer.micMuted ? String(localized: "Microphone muted") : String(localized: "Microphone on")
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: mixer.micMuted ? "mic.slash.fill" : "mic.fill")
                .foregroundStyle(mixer.micMuted ? .red : .primary)
                .frame(width: 24)
            Text(Self.text(mixer)).lineLimit(1).truncationMode(.middle)
        }
        .font(.title3.weight(.medium))
        .padding(.horizontal, 20)
        .frame(height: 48)
        .glass(in: .capsule)
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Click it, then press the keys. Esc leaves things as they were.
struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut?
    @State private var previous: Shortcut?
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 4) {
            Button(monitor != nil ? String(localized: "Press the keys…") : shortcut?.label ?? String(localized: "Record…")) { monitor == nil ? start() : finish(with: previous) }
                .accessibilityLabel(shortcut.map { String(localized: "Shortcut: \($0.label)") } ?? String(localized: "Record a shortcut"))
            if shortcut != nil {
                Button("Remove the shortcut", systemImage: "xmark.circle.fill") { shortcut = nil }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            if monitor != nil { finish(with: previous) }  // the window was closed, or the user went elsewhere
        }
    }

    private func start() {
        // Let go of the current shortcut, or pressing it would mute the microphone.
        previous = shortcut
        shortcut = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == Shortcut.escape.keyCode {
                finish(with: previous)
            } else if let new = Shortcut(event), HotKey(new, action: {}) != nil {
                finish(with: new)
            } else {
                NSSound.beep()  // it needs ⌃, ⌥ or ⌘, and macOS has to accept it
            }
            return nil
        }
    }

    private func finish(with new: Shortcut?) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        shortcut = new
    }
}
