import ServiceManagement
import SwiftUI

struct MixerView: View {
    let mixer: Mixer
    let updater: Updater
    /// Only the window has the settings. What opens from the menu bar is for the volumes.
    var micShortcut: MicShortcut?

    var body: some View {
        UpTo(height: Self.room) {
            VStack(spacing: 12) {
                if !mixer.hasPermission { permissionNotice }
                if mixer.fineTuneIsRunning {
                    notice("FineTune is also running, so sound may be doubled.", button: "Quit FineTune", action: mixer.quitFineTune)
                }
                output.card()
                // It only scrolls if there are more apps than the screen has room for.
                ViewThatFits(in: .vertical) {
                    appList
                    ScrollView { appList }.scrollBounceBehavior(.basedOnSize)
                }
                .frame(minHeight: 60)
                .card()
                if let name = mixer.micName { microphone(name).card() }
                if micShortcut != nil { LoginToggle().card() }
                UpdateStatus(updater: updater)
            }
            .padding(16)
            .frame(width: 380)
        }
        .toggleStyle(.switch)
        .glassButtons()
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            mixer.refreshPermission()
        }
        .onDisappear { updater.forgetAnswer() }
    }

    /// Between the menu bar and the Dock on the smallest screen, less the title bar.
    private static var room: CGFloat { (NSScreen.screens.map(\.visibleFrame.height).min() ?? 800) - 32 }

    private var output: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Output", selection: Binding(get: { mixer.deviceID }, set: { mixer.select($0) })) {
                ForEach(mixer.devices) { Text($0.name).tag($0.id) }
            }
            VolumeSlider(name: String(localized: "Main volume"), volume: mixer.deviceVolume, muted: mixer.deviceMuted,
                         set: mixer.setDeviceVolume, toggleMute: mixer.toggleDeviceMute)
                .disabled(!mixer.deviceHasVolume)
        }
    }

    @ViewBuilder private var appList: some View {
        if mixer.apps.isEmpty && !mixer.showsHub {
            Text("Play something and it will show up here.")
                .foregroundStyle(.quiet)
                .frame(maxWidth: .infinity, minHeight: 60)
        } else {
            VStack(spacing: 12) {
                ForEach(mixer.apps) { row($0) }
                if mixer.showsHub {
                    if !mixer.apps.isEmpty { Divider() }
                    row(Mixer.hubID, name: Self.hubURL == nil ? String(localized: "All simulators") : String(localized: "Device Hub (all devices)"),
                        icon: Self.hubIcon, level: mixer.hubLevel, isPlaying: mixer.simulators.contains(where: \.isPlaying))
                    ForEach(mixer.simulators) { row($0, iconSize: 22).padding(.leading, 20) }
                }
            }
        }
    }

    private static let hubURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Processes.deviceHubID)
    private static let hubIcon = hubURL.map { NSWorkspace.shared.icon(forFile: $0.path) }
        ?? NSImage(systemSymbolName: "iphone", accessibilityDescription: nil) ?? NSImage()

    private func row(_ app: AppRow, iconSize: CGFloat = 32) -> some View {
        row(app.id, name: app.name, icon: app.icon, level: app.level, isPlaying: app.isPlaying, iconSize: iconSize)
    }

    private func row(_ id: String, name: String, icon: NSImage, level: Level, isPlaying: Bool,
                     iconSize: CGFloat = 32) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: icon).resizable().scaledToFit().frame(width: iconSize, height: iconSize)
                .opacity(isPlaying ? 1 : 0.5)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(name).lineLimit(1).opacity(isPlaying ? 1 : 0.7)
                    if mixer.failed.contains(id) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                            .help("macOS wouldn’t let AudioControl adjust this.")
                    }
                }
                VolumeSlider(name: name, volume: level.volume, muted: level.muted,
                             set: { mixer.setVolume($0, for: id) },
                             toggleMute: { mixer.toggleMute(id) },
                             dragging: { mixer.setDragging(id, $0) })
                    .disabled(!mixer.hasPermission)
            }
        }
    }

    private func microphone(_ name: String) -> some View {
        VStack(spacing: 10) {
            SettingRow("Microphone", detail: mixer.micCanMute ? "\(name)" : "\(name) can’t be muted from macOS.") {
                Button(action: mixer.toggleMicMute) {
                    Label {
                        Text(mixer.micMuted ? "Unmute" : "Mute")
                    } icon: {
                        if mixer.micMuted {
                            Image(systemName: "mic.slash.fill").foregroundStyle(.red)
                        } else {
                            Image(systemName: "mic.fill")
                        }
                    }
                    .frame(minWidth: 72)
                }
                .accessibilityLabel(mixer.micMuted ? "Unmute the microphone" : "Mute the microphone")
                .disabled(!mixer.micCanMute)
            }
            if let micShortcut {
                Divider()
                SettingRow("Keyboard shortcut", detail: "Mutes the microphone from any app.") {
                    ShortcutRecorder(shortcut: Bindable(micShortcut).keys)
                }
            }
        }
    }

    private var permissionNotice: some View {
        notice("To change app volumes, allow AudioControl under System Audio Recording. Nothing is recorded.",
               button: "Open System Settings…") {
            mixer.requestPermission()
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
    }

    private func notice(_ text: LocalizedStringKey, button: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).fixedSize(horizontal: false, vertical: true)
            Button(button, action: action)
        }
        .card(.yellow.opacity(0.15))
    }
}

struct VolumeSlider: View {
    let name: String
    let volume: Float
    let muted: Bool
    let set: (Float) -> Void
    let toggleMute: () -> Void
    var dragging: (Bool) -> Void = { _ in }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: toggleMute) {
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .foregroundStyle(muted ? .red : .secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(muted ? "Unmute \(name)" : "Mute \(name)")
            Slider(value: Binding(get: { volume }, set: { if $0 != volume { set($0) } }), in: 0...1,
                   onEditingChanged: dragging)
                .accessibilityLabel(name)
                .tint(muted ? .gray : nil)
            Text(volume, format: .percent.precision(.fractionLength(0)))
                .monospacedDigit().foregroundStyle(.quiet)
                .frame(width: 42, alignment: .trailing)
        }
    }
}

/// What it is and what it does, with its control at the end.
private struct SettingRow<Control: View>: View {
    private let title: LocalizedStringKey, detail: LocalizedStringKey, control: Control

    init(_ title: LocalizedStringKey, detail: LocalizedStringKey, @ViewBuilder control: () -> Control) {
        (self.title, self.detail, self.control) = (title, detail, control())
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.subheadline).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control.labelsHidden().fixedSize()  // the text beside it can wrap, a button would be cut off
        }
    }
}

private struct LoginToggle: View {
    @State private var isOn = SMAppService.mainApp.status == .enabled
    @State private var problem: String?

    var body: some View {
        SettingRow("Open at login", detail: problem.map { "\($0)" } ?? "App volumes only apply while AudioControl is open.") {
            Toggle("Open at login", isOn: Binding(get: { isOn }, set: set))
        }
        // The user may be coming back from System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            isOn = SMAppService.mainApp.status == .enabled
            if isOn { problem = nil }
        }
    }

    private func set(_ new: Bool) {
        problem = nil
        do {
            if new { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            problem = String(localized: "macOS couldn’t change this setting. \(error.localizedDescription)")
        }
        isOn = SMAppService.mainApp.status == .enabled
        if new, SMAppService.mainApp.status == .requiresApproval {
            problem = String(localized: "Allow AudioControl under Login Items in System Settings.")
            SMAppService.openSystemSettingsLoginItems()
        }
    }
}

/// As tall as what's in it, but no taller than `height`. A frame with a maximum would take all the room there is, so the window
/// wouldn't shrink along with its contents.
private struct UpTo: Layout {
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        return CGSize(width: size.width, height: min(size.height, height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
