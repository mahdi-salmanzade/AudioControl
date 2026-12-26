// Finding which app a sound belongs to. Derived from FineTune's AudioProcessMonitor
// (Copyright (C) 2026 Ronit Singh, GPL-3.0).
import AppKit
import AudioToolbox

struct PlayingApp {
    let key: String
    let name: String
    let icon: NSImage
    let pid: pid_t
    var processes: [AudioObjectID]
}

enum Processes {
    /// Apps currently producing sound, with helper processes (browser tabs etc.) merged into their app.
    static func playing(from objects: [AudioObjectID]) -> [PlayingApp] {
        let running = Dictionary(NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) },
                                 uniquingKeysWith: { _, new in new })
        var apps: [String: PlayingApp] = [:]
        for object in objects {
            guard object.read(kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1,
                  let pid = object.read(kAudioProcessPropertyPID, pid_t(-1)), pid != getpid(),
                  // System daemons and alert sounds have no owning app; leave them alone.
                  let app = owner(of: pid, in: running), let name = app.localizedName else { continue }
            let key = app.bundleIdentifier ?? name
            apps[key, default: PlayingApp(key: key, name: name, icon: app.icon ?? NSImage(),
                                          pid: app.processIdentifier, processes: [])].processes.append(object)
        }
        return apps.values.map { var app = $0; app.processes.sort(); return app }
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
        var current = pid
        for _ in 0..<32 where current > 1 {
            var info = kinfo_proc()
            var size = MemoryLayout<kinfo_proc>.size
            var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, current]
            guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
            current = info.kp_eproc.e_ppid
            if let app = realApp(current) { return app }
        }
        return nil
    }
}
