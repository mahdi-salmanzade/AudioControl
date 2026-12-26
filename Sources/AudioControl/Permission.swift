import Foundation

/// "System Audio Recording" permission. There is no public API to check it, and an unpermitted tap
/// would silence the app it's attached to, so (like FineTune) this asks the TCC framework directly.
enum Permission {
    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping (Bool) -> Void) -> Void

    private static let service = "kTCCServiceAudioCapture" as CFString
    private static let framework = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)

    static var isGranted: Bool {
        guard let symbol = dlsym(framework, "TCCAccessPreflight") else { return false }
        return unsafeBitCast(symbol, to: Preflight.self)(service, nil) == 0
    }

    static func request(_ completion: @escaping @MainActor () -> Void) {
        guard let symbol = dlsym(framework, "TCCAccessRequest") else { return }
        unsafeBitCast(symbol, to: Request.self)(service, nil) { _ in Task { @MainActor in completion() } }
    }
}
