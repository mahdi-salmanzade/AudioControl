// Finding which app a sound belongs to. Derived from FineTune's AudioProcessMonitor
// (Copyright (C) 2026 Ronit Singh, GPL-3.0).
import AppKit
import AudioToolbox

struct AudioApp {
    let key: String
    let name: String
    let icon: NSImage
    let pid: pid_t
    var isSimulator = false
    var processes: [AudioObjectID] = []
    var isPlaying = false
}

enum Processes {
    static let deviceHubID = "com.apple.dt.Devices"

    /// Apps connected to Core Audio, playing or not, with helper processes (browser tabs etc.) merged into their app
    /// and everything running in a simulator merged into that device.
    static func apps(from objects: [AudioObjectID]) -> [AudioApp] {
        let running = Dictionary(NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) },
                                 uniquingKeysWith: { _, new in new })
        var apps: [String: AudioApp] = [:]
        for object in objects {
            guard let pid = object.read(kAudioProcessPropertyPID, pid_t(-1)), pid != getpid(),
                  // System daemons and alert sounds have no owning app; leave them alone.
                  let source = Simulator.device(of: pid) ?? app(of: pid, in: running) else { continue }
            var entry = apps[source.key] ?? source
            entry.processes.append(object)
            if object.read(kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1 { entry.isPlaying = true }
            apps[source.key] = entry
        }
        return apps.values.map { var app = $0; app.processes.sort(); return app }
    }

    private static func app(of pid: pid_t, in running: [pid_t: NSRunningApplication]) -> AudioApp? {
        guard let app = owner(of: pid, in: running), let name = app.localizedName else { return nil }
        // Anything Device Hub plays itself belongs with its devices.
        let isHub = app.bundleIdentifier == deviceHubID
        return AudioApp(key: app.bundleIdentifier ?? name, name: isHub ? String(localized: "Other Device Hub sound") : name,
                        icon: app.icon ?? NSImage(), pid: app.processIdentifier, isSimulator: isHub)
    }

    private static func owner(of pid: pid_t, in running: [pid_t: NSRunningApplication]) -> NSRunningApplication? {
        func realApp(_ pid: pid_t) -> NSRunningApplication? {
            running[pid].flatMap { $0.bundleURL?.pathExtension == "app" ? $0 : nil }
        }
        if let app = realApp(pid) { return app }
        // What Activity Monitor uses to attribute XPC services such as Safari's.
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -1), "responsibility_get_pid_responsible_for_pid"),
           let app = realApp(unsafeBitCast(symbol, to: (@convention(c) (pid_t) -> pid_t).self)(pid)) { return app }
        // Otherwise walk up the process tree.
        return ancestors(of: pid).lazy.compactMap(realApp).first
    }

    /// Parent, grandparent and so on, stopping before launchd.
    static func ancestors(of pid: pid_t) -> [pid_t] {
        var result: [pid_t] = []
        var current = pid
        while result.count < 32 {
            var info = kinfo_proc()
            var size = MemoryLayout<kinfo_proc>.size
            var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, current]
            guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_eproc.e_ppid > 1 else { break }
            current = info.kp_eproc.e_ppid
            result.append(current)
        }
        return result
    }
}
