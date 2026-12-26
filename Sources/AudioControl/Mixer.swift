import AppKit
import AudioToolbox
import Observation

struct AppRow: Identifiable, Equatable {
    let id: String
    let name: String
    let icon: NSImage
    let pid: pid_t
    var processes: [AudioObjectID]
    var isPlaying: Bool
    var volume: Float
    var muted: Bool
    var isAdjusted: Bool { muted || volume < 1 }
}

struct OutputDevice: Identifiable, Hashable {
    let id: AudioObjectID
    let name: String
}

@MainActor @Observable
final class Mixer {
    private(set) var apps: [AppRow] = []
    private(set) var devices: [OutputDevice] = []
    private(set) var deviceID = AudioObjectID(kAudioObjectUnknown)
    private(set) var deviceVolume: Float = 1
    private(set) var deviceMuted = false
    private(set) var deviceHasVolume = false
    private(set) var hasPermission = Permission.isGranted
    private(set) var failed: Set<String> = []
    private(set) var fineTuneIsRunning = false

    @ObservationIgnored private let engine = TapEngine()
    @ObservationIgnored private var systemListeners: [PropertyListener] = []
    @ObservationIgnored private var deviceListeners: [PropertyListener] = []
    @ObservationIgnored private var processListeners: [AudioObjectID: [PropertyListener]] = [:]
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var dragging: String?
    @ObservationIgnored private let defaults = UserDefaults.standard

    init() {
        func listen(_ selector: AudioObjectPropertySelector, _ action: @escaping @MainActor (Mixer) -> Void) {
            systemListeners.append(PropertyListener(.system, selector) { [weak self] in
                MainActor.assumeIsolated { if let self { action(self) } }
            })
        }
        listen(kAudioHardwarePropertyProcessObjectList) { mixer in
            mixer.refreshApps()
            // A brand-new process can start playing before our listener on it takes effect, so look again.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak mixer] in mixer?.refreshApps() }
        }
        listen(kAudioHardwarePropertyDevices) { $0.refreshDevices() }
        listen(kAudioHardwarePropertyDefaultOutputDevice) { $0.refreshDevices() }
        // Safety net: Core Audio occasionally drops a notification.
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshApps() }
        }
        refreshDevices()
        refreshApps()
        if !hasPermission { requestPermission() }
    }

    // MARK: Actions

    func setVolume(_ volume: Float, for id: String) {
        update(id) { $0.volume = volume; $0.muted = false }
    }

    func toggleMute(_ id: String) {
        update(id) { $0.muted.toggle() }
    }

    /// While a slider is held, keep its tap alive even at 100% so dragging is seamless.
    func setDragging(_ id: String, _ active: Bool) {
        dragging = active ? id : nil
        applyTaps()
    }

    func select(_ device: AudioObjectID) {
        AudioObjectID.system.write(kAudioHardwarePropertyDefaultOutputDevice, device)
    }

    func setDeviceVolume(_ volume: Float) {
        deviceVolume = volume
        deviceID.write(Self.mainVolume, volume, scope: kAudioObjectPropertyScopeOutput)
        if deviceMuted { toggleDeviceMute() }
    }

    func toggleDeviceMute() {
        deviceID.write(kAudioDevicePropertyMute, UInt32(deviceMuted ? 0 : 1), scope: kAudioObjectPropertyScopeOutput)
        refreshDeviceVolume()
    }

    func requestPermission() {
        Permission.request { [weak self] in self?.refreshPermission() }
    }

    func refreshPermission() {
        hasPermission = Permission.isGranted
        applyTaps()
    }

    func quitFineTune() {
        Self.fineTune.forEach { $0.terminate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.refreshApps() }
    }

    // MARK: State

    private static let mainVolume = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
    private static let fineTuneID = "com.finetuneapp.FineTune"
    private static var fineTune: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: fineTuneID)
    }

    private func update(_ id: String, _ change: (inout AppRow) -> Void) {
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        change(&apps[index])
        defaults.set(apps[index].volume, forKey: "volume.\(id)")
        defaults.set(apps[index].muted, forKey: "muted.\(id)")
        applyTaps()
    }

    private func refreshApps() {
        let objects = AudioObjectID.system.readIDs(kAudioHardwarePropertyProcessObjectList)
        let current = Set(objects)
        processListeners = processListeners.filter { current.contains($0.key) }
        for object in objects where processListeners[object] == nil {
            // Core Audio doesn't reliably announce either one on its own.
            processListeners[object] = [kAudioProcessPropertyIsRunning, kAudioProcessPropertyIsRunningOutput].map {
                PropertyListener(object, $0) { [weak self] in MainActor.assumeIsolated { self?.refreshApps() } }
            }
        }

        let known = Set(apps.map(\.id))
        var rows = Processes.apps(from: objects).filter { $0.key != Self.fineTuneID }.map { app in
            AppRow(id: app.key, name: app.name, icon: app.icon, pid: app.pid, processes: app.processes,
                   isPlaying: app.isPlaying,
                   volume: defaults.object(forKey: "volume.\(app.key)") as? Float ?? 1,
                   muted: defaults.bool(forKey: "muted.\(app.key)"))
        }
        // Show apps once they've played, or straight away if they have a saved volume to get ready for.
        .filter { $0.isPlaying || $0.isAdjusted || known.contains($0.id) }
        // Keep them in the list until they quit, so rows don't jump around.
        for var row in apps where !rows.contains(where: { $0.id == row.id })
            && NSRunningApplication(processIdentifier: row.pid) != nil {
            row.processes = []
            row.isPlaying = false
            rows.append(row)
        }
        rows.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if rows != apps { apps = rows }
        fineTuneIsRunning = !Self.fineTune.isEmpty
        applyTaps()
    }

    private func refreshDevices() {
        devices = AudioObjectID.system.readIDs(kAudioHardwarePropertyDevices).compactMap { id in
            guard !id.readIDs(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput).isEmpty,
                  id.read(kAudioDevicePropertyIsHidden, UInt32(0)) != 1,
                  id.readString(kAudioDevicePropertyDeviceUID)?.hasPrefix(AppTap.uidPrefix) == false,
                  let name = id.readString(kAudioObjectPropertyName) else { return nil }
            return OutputDevice(id: id, name: name)
        }
        let current = AudioObjectID.system.read(kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)) ?? 0
        if current != deviceID {
            deviceID = current
            let output = kAudioObjectPropertyScopeOutput
            deviceListeners = [(Self.mainVolume, output), (kAudioDevicePropertyMute, output)].map { selector, scope in
                PropertyListener(current, selector, scope: scope) { [weak self] in
                    MainActor.assumeIsolated { self?.refreshDeviceVolume() }
                }
            }
            // Bluetooth headsets change rate when a call starts.
            deviceListeners.append(PropertyListener(current, kAudioDevicePropertyNominalSampleRate) { [weak self] in
                MainActor.assumeIsolated { self?.applyTaps() }
            })
        }
        refreshDeviceVolume()
        applyTaps()
    }

    private func refreshDeviceVolume() {
        let scope = kAudioObjectPropertyScopeOutput
        deviceHasVolume = deviceID.canWrite(Self.mainVolume, scope: scope)
        deviceVolume = deviceID.read(Self.mainVolume, Float(1), scope: scope) ?? 1
        deviceMuted = deviceID.read(kAudioDevicePropertyMute, UInt32(0), scope: scope) == 1
    }

    private func applyTaps() {
        var requests: [String: TapEngine.Request] = [:]
        if hasPermission {
            let uids = deviceID.hardwareUIDs()
            let rate = deviceID.read(kAudioDevicePropertyNominalSampleRate, Double(0)) ?? 0
            // Apps at 100% are never touched: no CPU cost and no change to their audio.
            for app in apps where !app.processes.isEmpty && (app.isAdjusted || app.id == dragging) {
                requests[app.id] = .init(processes: app.processes,
                                         output: .init(deviceUIDs: uids, sampleRate: rate),
                                         gain: Self.gain(volume: app.volume, muted: app.muted),
                                         isPlaying: app.isPlaying)
            }
        }
        engine.apply(requests) { [weak self] failed in
            if self?.failed != failed { self?.failed = failed }
        }
    }

    /// Squared so the slider feels even to the ear.
    nonisolated static func gain(volume: Float, muted: Bool) -> Float {
        muted ? 0 : volume * volume
    }
}
