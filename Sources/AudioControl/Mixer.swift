import AppKit
import AudioToolbox
import Observation

struct AppRow: Identifiable, Equatable {
    let id: String
    let name: String
    let icon: NSImage
    let pid: pid_t
    let isSimulator: Bool
    var processes: [AudioObjectID]
    var isPlaying: Bool
    var hasPlayed: Bool
    var level: Level
}

struct Level: Equatable {
    var volume: Float = 1
    var muted = false
    var isAdjusted: Bool { muted || volume < 1 }
    /// Squared so the slider feels even to the ear.
    var gain: Float { muted ? 0 : volume * volume }
}

struct OutputDevice: Identifiable, Hashable {
    let id: AudioObjectID
    let name: String
}

@MainActor @Observable
class Mixer {
    fileprivate(set) var rows: [AppRow] = []
    /// Applies to every simulated device, on top of the device's own level.
    fileprivate(set) var hubLevel: Level
    fileprivate(set) var devices: [OutputDevice] = []
    fileprivate(set) var deviceID = AudioObjectID(kAudioObjectUnknown)
    fileprivate(set) var deviceVolume: Float = 1
    fileprivate(set) var deviceMuted = false
    fileprivate(set) var deviceHasVolume = false
    /// The default input device's name, or nil when there isn't one.
    fileprivate(set) var micName: String?
    fileprivate(set) var micMuted = false
    fileprivate(set) var micCanMute = false
    fileprivate(set) var hasPermission = Permission.isGranted
    fileprivate(set) var failed: Set<String> = []
    fileprivate(set) var fineTuneIsRunning = false

    @ObservationIgnored private let engine = TapEngine()
    @ObservationIgnored private var systemListeners: [PropertyListener] = []
    @ObservationIgnored private var deviceListeners: [PropertyListener] = []
    @ObservationIgnored private var micID = AudioObjectID(kAudioObjectUnknown)
    @ObservationIgnored private var micListener: PropertyListener?
    @ObservationIgnored private var processListeners: [AudioObjectID: [PropertyListener]] = [:]
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var dragging: String?

    /// Rows appear once they've played, or straight away if they have a saved volume.
    var apps: [AppRow] { rows.filter { !$0.isSimulator && $0.hasPlayed } }
    var simulators: [AppRow] { rows.filter { $0.isSimulator && $0.hasPlayed } }
    var showsHub: Bool { !simulators.isEmpty || (hubLevel.isAdjusted && rows.contains(where: \.isSimulator)) }

    /// The pretend one for the demo leaves the Mac's audio alone.
    init(isLive: Bool = true) {
        hubLevel = Self.savedLevel(Self.hubID)
        guard isLive else { return }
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
        listen(kAudioHardwarePropertyDefaultInputDevice) { $0.refreshMic() }
        // Safety net: Core Audio occasionally drops a notification.
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshApps() }
        }
        refreshDevices()
        refreshMic()
        refreshApps()
        if !hasPermission { requestPermission() }
    }

    // MARK: Actions

    func setVolume(_ volume: Float, for id: String) {
        update(id) { $0 = Level(volume: volume) }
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

    /// Mutes the microphone itself, so it goes silent for every app and stays that way after AudioControl quits.
    func toggleMicMute() {
        micID.write(kAudioDevicePropertyMute, UInt32(micMuted ? 0 : 1), scope: kAudioObjectPropertyScopeInput)
        refreshMic()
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

    static let hubID = "deviceHub"
    private static let mainVolume = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
    private static let fineTuneID = "com.finetuneapp.FineTune"
    private static var fineTune: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: fineTuneID)
    }

    private static func savedLevel(_ id: String) -> Level {
        Level(volume: UserDefaults.standard.object(forKey: "volume.\(id)") as? Float ?? 1,
              muted: UserDefaults.standard.bool(forKey: "muted.\(id)"))
    }

    private func update(_ id: String, _ change: (inout Level) -> Void) {
        let level: Level
        if id == Self.hubID {
            change(&hubLevel)
            level = hubLevel
        } else {
            guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
            change(&rows[index].level)
            level = rows[index].level
        }
        UserDefaults.standard.set(level.volume, forKey: "volume.\(id)")
        UserDefaults.standard.set(level.muted, forKey: "muted.\(id)")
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

        let played = Set(rows.filter(\.hasPlayed).map(\.id))
        var new = Processes.apps(from: objects).filter { $0.key != Self.fineTuneID }.map { app in
            let level = Self.savedLevel(app.key)
            return AppRow(id: app.key, name: app.name, icon: app.icon, pid: app.pid, isSimulator: app.isSimulator,
                          processes: app.processes, isPlaying: app.isPlaying,
                          hasPlayed: app.isPlaying || level.isAdjusted || played.contains(app.key), level: level)
        }
        // Keep them in the list until they quit, so rows don't jump around.
        for var row in rows where !new.contains(where: { $0.id == row.id }) && kill(row.pid, 0) == 0 {
            row.processes = []
            row.isPlaying = false
            new.append(row)
        }
        new.sort {
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        if new != rows { rows = new }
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

    private func refreshMic() {
        let scope = kAudioObjectPropertyScopeInput
        let current = AudioObjectID.system.read(kAudioHardwarePropertyDefaultInputDevice, AudioObjectID(0)) ?? 0
        if current != micID {
            micID = current
            micListener = PropertyListener(current, kAudioDevicePropertyMute, scope: scope) { [weak self] in
                MainActor.assumeIsolated { self?.refreshMic() }
            }
        }
        micName = micID.readString(kAudioObjectPropertyName)
        micCanMute = micID.canWrite(kAudioDevicePropertyMute, scope: scope)
        micMuted = micID.read(kAudioDevicePropertyMute, UInt32(0), scope: scope) == 1
    }

    private func applyTaps() {
        var requests: [String: TapEngine.Request] = [:]
        if hasPermission {
            let uids = deviceID.hardwareUIDs()
            let rate = deviceID.read(kAudioDevicePropertyNominalSampleRate, Double(0)) ?? 0
            // Apps at 100% are never touched: no CPU cost and no change to their audio.
            for row in rows where !row.processes.isEmpty {
                let hub = row.isSimulator ? hubLevel : Level()
                guard row.level.isAdjusted || hub.isAdjusted || dragging == row.id
                        || (row.isSimulator && dragging == Self.hubID) else { continue }
                requests[row.id] = .init(processes: row.processes,
                                         output: .init(deviceUIDs: uids, sampleRate: rate),
                                         gain: row.level.gain * hub.gain,
                                         isPlaying: row.isPlaying)
            }
        }
        engine.apply(requests) { [weak self] failed in
            if self?.failed != failed { self?.failed = failed }
        }
    }
}

#if DEBUG
/// Made-up apps, for working on the design: `swift run AudioControl --demo`. It doesn't touch the sound and asks for nothing.
final class DemoMixer: Mixer {
    init(apps count: Int = 4) {
        super.init(isLive: false)
        let apps: [(name: String, volume: Float, muted: Bool, isPlaying: Bool)] = [
            ("Music", 0.6, false, true), ("Safari", 1, false, true), ("FaceTime", 0.85, false, true), ("Podcasts", 0.35, true, false),
            ("TV", 1, false, false), ("News", 0.5, false, false), ("Photos", 1, false, false), ("Messages", 0.2, false, false),
            ("Chess", 1, true, false), ("Books", 0.7, false, false), ("Home", 1, false, false), ("Maps", 0.9, false, false),
        ]
        rows = apps.prefix(count).sorted { $0.name < $1.name }.map { app in
            let paths = ["/System/Applications", "/System/Cryptexes/App/System/Applications"].map { "\($0)/\(app.name).app" }
            let icon = NSWorkspace.shared.icon(forFile: paths.first(where: FileManager.default.fileExists) ?? paths[0])
            return AppRow(id: app.name, name: app.name, icon: icon, pid: 0, isSimulator: false, processes: [], isPlaying: app.isPlaying,
                          hasPlayed: true, level: Level(volume: app.volume, muted: app.muted))
        }
        hubLevel = Level()
        devices = [OutputDevice(id: 1, name: "MacBook Pro Speakers"), OutputDevice(id: 2, name: "AirPods Pro")]
        (deviceID, deviceVolume, deviceHasVolume) = (1, 0.7, true)
        (micName, micCanMute) = ("MacBook Pro Microphone", true)
        hasPermission = true
    }

    override func select(_ device: AudioObjectID) { deviceID = device }
    override func setDeviceVolume(_ volume: Float) { (deviceVolume, deviceMuted) = (volume, false) }
    override func toggleDeviceMute() { deviceMuted.toggle() }
    override func toggleMicMute() { micMuted.toggle() }
    override func requestPermission() {}
    override func refreshPermission() {}
    override func quitFineTune() {}
}
#endif
