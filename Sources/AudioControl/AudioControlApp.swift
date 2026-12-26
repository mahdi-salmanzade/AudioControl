import SwiftUI

@main
struct AudioControlApp: App {
    @State private var mixer = Mixer()

    var body: some Scene {
        // A normal window and Dock icon, so the app is reachable even if the menu bar icon is hidden.
        Window("AudioControl", id: "main") {
            MixerView(mixer: mixer)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)

        MenuBarExtra("AudioControl", systemImage: "slider.vertical.3") {
            MixerView(mixer: mixer)
        }
        .menuBarExtraStyle(.window)
    }
}

struct MixerView: View {
    let mixer: Mixer

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !mixer.hasPermission { permissionNotice }
            if mixer.fineTuneIsRunning {
                notice("FineTune is also running, so sound may be doubled.", button: "Quit FineTune", action: mixer.quitFineTune)
            }
            output
            Divider()
            appList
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
        if mixer.apps.isEmpty {
            Text("Play something and it will show up here.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 60)
        } else {
            ForEach(mixer.apps) { app in
                HStack(spacing: 10) {
                    Image(nsImage: app.icon).resizable().frame(width: 32, height: 32).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(app.name).lineLimit(1)
                            if mixer.failed.contains(app.id) {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                                    .help("macOS wouldn't let AudioControl adjust this app.")
                            }
                        }
                        VolumeSlider(name: app.name, volume: app.volume, muted: app.muted,
                                     set: { mixer.setVolume($0, for: app.id) },
                                     toggleMute: { mixer.toggleMute(app.id) },
                                     dragging: { mixer.setDragging(app.id, $0) })
                            .disabled(!mixer.hasPermission)
                    }
                }
                .opacity(app.isPlaying ? 1 : 0.5)
            }
        }
    }

    private var permissionNotice: some View {
        notice("To change app volumes, allow AudioControl under System Audio Recording. Nothing is recorded.",
               button: "Open Settings") {
            mixer.requestPermission()
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
    }

    private func notice(_ text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).fixedSize(horizontal: false, vertical: true)
            Button(button, action: action)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.yellow.opacity(0.15), in: .rect(cornerRadius: 10))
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
