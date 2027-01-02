#if DEBUG
import AppKit

/// Opens the app with made-up apps and updates, to work on the design without touching anyone's sound:
///
///     swift run AudioControl --demo many,update,fails,light,dark,menu,mic
///
/// All of those are optional.
@MainActor
struct Demo {
    let mixer: Mixer
    let updater: Updater

    static let ifAsked: Demo? = {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--demo") else { return nil }
        // One argument, as AppKit would take a second one for a file to open.
        return Demo(Set(arguments.dropFirst(index + 1).first?.split(separator: ",").map(String.init) ?? []))
    }()

    private init(_ options: Set<String>) {
        mixer = DemoMixer(apps: options.contains("many") ? 12 : 4)
        var tries = 0
        let updater = Updater {
            Release(tagName: "v9.9", htmlUrl: Updater.downloadPage, assets: [])
        } replaceApp: { _, progress in
            tries += 1
            for step in 1...12 {
                try await Task.sleep(for: .milliseconds(120))
                if options.contains("fails"), tries == 1, step == 7 { throw UpdateError("The downloaded file is damaged.") }
                progress(Double(step) / 12)
            }
        } restart: {
            throw CancellationError()
        }
        self.updater = updater
        Task { [mixer] in
            if options.contains("light") { NSApp.appearance = NSAppearance(named: .aqua) }
            if options.contains("dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
            try? await Task.sleep(for: .seconds(1))
            if options.contains("menu") {
                let button = NSApp.windows.lazy.compactMap { $0.contentView?.firstButton }.first
                button?.performClick(nil)
            }
            if options.contains("mic") {
                let notice = MicNotice(mixer: mixer)
                mixer.toggleMicMute()
                notice.show()
                try? await Task.sleep(for: .seconds(3))
            }
        }
        guard options.contains("update") else { return }
        Task {
            try? await Task.sleep(for: .seconds(2))
            await updater.check()
            try? await Task.sleep(for: .seconds(1.2))
            guard case .available(let release) = updater.state else { return }
            await updater.install(release)
            if options.contains("fails") {
                try? await Task.sleep(for: .seconds(1.5))
                await updater.tryAgain()
            }
            updater.welcome()
        }
    }
}

private extension NSView {
    /// The one in the menu bar, if this is its window.
    var firstButton: NSStatusBarButton? { self as? NSStatusBarButton ?? subviews.lazy.compactMap(\.firstButton).first }
}
#endif
