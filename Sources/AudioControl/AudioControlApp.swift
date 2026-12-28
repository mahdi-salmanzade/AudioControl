import SwiftUI

@main
struct AudioControlApp: App {
    @State private var mixer = Mixer()
    @State private var updater = Updater()

    var body: some Scene {
        // A normal window and Dock icon, so the app is reachable even if the menu bar icon is hidden.
        Window("AudioControl", id: "main") {
            MixerView(mixer: mixer, updater: updater)
        }
        .commands {
            CommandGroup(after: .appInfo) { CheckForUpdatesItem(updater: updater) }
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)

        MenuBarExtra("AudioControl", systemImage: "slider.vertical.3") {
            MixerView(mixer: mixer, updater: updater)
        }
        .menuBarExtraStyle(.window)
    }
}

struct CheckForUpdatesItem: View {
    let updater: Updater
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Check for Updates…") {
            openWindow(id: "main")  // where the answer shows up
            Task { await updater.check() }
        }
    }
}

struct MixerView: View {
    let mixer: Mixer
    let updater: Updater

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            updateNotice
            if !mixer.hasPermission { permissionNotice }
            if mixer.fineTuneIsRunning {
                notice("FineTune is also running, so sound may be doubled.", button: "Quit FineTune", action: mixer.quitFineTune)
            }
            output
            Divider()
            appList
            Divider()
            if let name = mixer.micName { microphone(name) }
            footer
        }
        .padding(16)
        .frame(width: 360)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            mixer.refreshPermission()
        }
    }

    private var output: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Output", selection: Binding(get: { mixer.deviceID }, set: { mixer.select($0) })) {
                ForEach(mixer.devices) { Text($0.name).tag($0.id) }
            }
            VolumeSlider(name: "Main volume", volume: mixer.deviceVolume, muted: mixer.deviceMuted,
                         set: mixer.setDeviceVolume, toggleMute: mixer.toggleDeviceMute)
                .disabled(!mixer.deviceHasVolume)
        }
    }

    @ViewBuilder private var appList: some View {
        if mixer.apps.isEmpty && !mixer.showsHub {
            Text("Play something and it will show up here.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 60)
        } else {
            ForEach(mixer.apps) { row($0) }
            if mixer.showsHub {
                if !mixer.apps.isEmpty { Divider() }
                row(Mixer.hubID, name: Self.hubURL == nil ? "All simulators" : "Device Hub (all devices)",
                    icon: Self.hubIcon, level: mixer.hubLevel, isPlaying: mixer.simulators.contains(where: \.isPlaying))
                ForEach(mixer.simulators) { row($0, iconSize: 22).padding(.leading, 20) }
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
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(name).lineLimit(1)
                    if mixer.failed.contains(id) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                            .help("macOS wouldn't let AudioControl adjust this.")
                    }
                }
                VolumeSlider(name: name, volume: level.volume, muted: level.muted,
                             set: { mixer.setVolume($0, for: id) },
                             toggleMute: { mixer.toggleMute(id) },
                             dragging: { mixer.setDragging(id, $0) })
                    .disabled(!mixer.hasPermission)
            }
        }
        .opacity(isPlaying ? 1 : 0.5)
    }

    @ViewBuilder private var updateNotice: some View {
        switch updater.state {
        case .available(let release):
            notice("AudioControl \(release.version) is available. [What's new](\(release.htmlUrl.absoluteString))",
                   button: "Update and Restart", color: .blue) {
                Task { await updater.install(release) }
            }
        case .failed(let message):
            notice("\(message)", button: "Open Download Page") { NSWorkspace.shared.open(Updater.downloadPage) }
        case .idle, .checking, .upToDate, .installing:
            EmptyView()
        }
    }

    private func microphone(_ name: String) -> some View {
        HStack(spacing: 8) {
            Button(action: mixer.toggleMicMute) {
                Label {
                    Text(mixer.micMuted ? "Unmute Mic" : "Mute Mic")
                } icon: {
                    Image(systemName: mixer.micMuted ? "mic.slash.fill" : "mic.fill")
                        .foregroundStyle(mixer.micMuted ? .red : .secondary)
                        .frame(width: 20, height: 20)
                }
            }
            .fixedSize()
            .disabled(!mixer.micCanMute)
            Spacer()
            Text(name).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
        }
        .help(mixer.micCanMute ? "" : "\(name) can't be muted from macOS.")
    }

    private var footer: some View {
        HStack {
            Text("Version \(Updater.version)")
            Spacer()
            switch updater.state {
            case .checking: Text("Checking…")
            case .installing:
                ProgressView().controlSize(.mini)
                Text("Updating…")
            case .upToDate: Text("You're up to date")
            case .idle, .available, .failed:
                Button("Check for Updates") { Task { await updater.check() } }.buttonStyle(.link)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var permissionNotice: some View {
        notice("To change app volumes, allow AudioControl under System Audio Recording. Nothing is recorded.",
               button: "Open Settings") {
            mixer.requestPermission()
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
    }

    private func notice(_ text: LocalizedStringKey, button: String, color: Color = .yellow,
                        action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).fixedSize(horizontal: false, vertical: true)
            Button(button, action: action)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.15), in: .rect(cornerRadius: 10))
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
                .opacity(muted ? 0.5 : 1)
            Text("\(Int((volume * 100).rounded()))%")
                .monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 42, alignment: .trailing)
        }
    }
}
