import Carbon.HIToolbox
import Foundation
import AppKit
import Testing
@testable import AudioControl

extension UserDefaults {
    /// Settings of its own for a test, in the temporary folder rather than in ~/Library/Preferences.
    static func temporary() -> UserDefaults {
        UserDefaults(suiteName: FileManager.default.temporaryDirectory.appending(path: "AudioControlTests-\(UUID().uuidString)").path)!
    }
}

private func press(_ key: Int, _ characters: String, _ modifiers: NSEvent.ModifierFlags) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                     characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(key))!
}

/// Keys nobody uses, since macOS only gives each of them out once.
private func keys(_ key: Int, _ name: String) -> Shortcut {
    Shortcut(keyCode: UInt32(key), modifiers: UInt32(controlKey | optionKey | cmdKey | shiftKey), key: name)
}

@MainActor @Test func shortcutsAreNamedLikeInMenus() {
    #expect(Shortcut(press(kVK_Space, " ", .option))?.label == "⌥Space")
    #expect(Shortcut(press(kVK_F5, "", []))?.label == "F5")
    #expect(Shortcut(press(kVK_LeftArrow, "", [.control, .command]))?.label == "⌃⌘←")
}

@MainActor @Test func plainKeysAreNotShortcuts() {
    #expect(Shortcut(press(kVK_Space, " ", [])) == nil)
    #expect(Shortcut(press(kVK_ANSI_A, "A", .shift)) == nil)
}

@MainActor @Test func aShortcutIsFreeAgainOnceItsLetGo() {
    let keys = keys(kVK_F18, "F18")
    var hotKey = HotKey(keys) {}
    #expect(hotKey != nil)
    #expect(HotKey(keys) {} == nil, "macOS only gives it out once")
    hotKey = nil
    hotKey = HotKey(keys) {}
    #expect(hotKey != nil)
}

@MainActor @Test func theMicrophoneShortcutIsRememberedUntilItsRemoved() {
    let defaults = UserDefaults.temporary(), keys = keys(kVK_F17, "F17")
    let first = MicShortcut(defaults: defaults) {}
    #expect(first.keys == nil, "nothing is taken from other apps until the user asks")
    first.keys = keys
    #expect(HotKey(keys) {} == nil, "it listens right away")
    #expect(MicShortcut(defaults: defaults) {}.keys == keys)

    first.keys = nil
    #expect(HotKey(keys) {} != nil, "and lets go right away")
    #expect(MicShortcut(defaults: defaults) {}.keys == nil)
}
