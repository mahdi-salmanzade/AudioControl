import AppKit

/// Simulated devices shown in Xcode's Device Hub (or the older Simulator app). Their apps are ordinary Mac processes
/// that play straight to the Mac's output, each running under its device's own `launchd_sim`.
enum Simulator {
    static func device(of pid: pid_t) -> AudioApp? {
        for ancestor in Processes.ancestors(of: pid) {
            guard isLaunchd(ancestor), let folder = arguments(of: ancestor).lazy.compactMap(deviceFolder).first else { continue }
            let info = NSDictionary(contentsOf: folder.appending(path: "device.plist"))
            return AudioApp(key: "simulator.\(folder.lastPathComponent)",
                            name: info?["name"] as? String ?? "Simulator",
                            icon: icon(forType: info?["deviceType"] as? String ?? ""),
                            pid: ancestor, isSimulator: true)
        }
        return nil
    }

    /// `launchd_sim` is started with the path `<device folder>/data/var/run/launchd_bootstrap.plist`.
    static func deviceFolder(fromArgument argument: String) -> URL? {
        let suffix = "/data/var/run/launchd_bootstrap.plist"
        guard argument.hasPrefix("/"), argument.hasSuffix(suffix) else { return nil }
        return URL(filePath: String(argument.dropLast(suffix.count)))
    }

    /// `type` looks like "com.apple.CoreSimulator.SimDeviceType.iPad-Pro-11-inch-M5-12GB".
    static func symbol(forType type: String) -> String {
        let model = type.split(separator: ".").last ?? ""
        return symbols.first { model.hasPrefix($0.prefix) }?.symbol ?? "iphone"
    }

    private static let symbols: [(prefix: String, symbol: String)] = [
        ("iPhone", "iphone"), ("iPad", "ipad"), ("Apple-Watch", "applewatch"),
        ("Apple-TV", "appletv"), ("Apple-Vision", "vision.pro"),
    ]

    // Kept so that a device's icon is the same object on every refresh.
    private static let icons = Dictionary(uniqueKeysWithValues: symbols.map {
        ($0.symbol, NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) ?? NSImage())
    })

    private static func icon(forType type: String) -> NSImage { icons[symbol(forType: type)] ?? NSImage() }

    private static func isLaunchd(_ pid: pid_t) -> Bool {
        var name = [CChar](repeating: 0, count: 64)
        return proc_name(pid, &name, UInt32(name.count)) > 0 && String(cString: name) == "launchd_sim"
    }

    private static func arguments(of pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0 else { return [] }
        return bytes.prefix(size).split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
    }
}
