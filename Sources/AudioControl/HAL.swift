import AudioToolbox

/// Small typed wrappers over the Core Audio property API.
extension AudioObjectID {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    func read<T>(_ selector: AudioObjectPropertySelector, _ initial: T,
                 scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T? {
        var address = Self.address(selector, scope)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(self, &address, 0, nil, &size, $0)
        }
        return status == noErr ? value : nil
    }

    func readString(_ selector: AudioObjectPropertySelector) -> String? {
        var address = Self.address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(self, &address, 0, nil, &size, $0)
        }
        guard status == noErr, let string = value?.takeRetainedValue() as String?, !string.isEmpty else { return nil }
        return string
    }

    func readIDs(_ selector: AudioObjectPropertySelector,
                 scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var address = Self.address(selector, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(self, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    @discardableResult
    func write<T>(_ selector: AudioObjectPropertySelector, _ value: T,
                  scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> Bool {
        var address = Self.address(selector, scope)
        var value = value
        return withUnsafePointer(to: &value) {
            AudioObjectSetPropertyData(self, &address, 0, nil, UInt32(MemoryLayout<T>.size), $0)
        } == noErr
    }

    func canWrite(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope) -> Bool {
        var address = Self.address(selector, scope)
        var settable: DarwinBoolean = false
        return AudioObjectHasProperty(self, &address)
            && AudioObjectIsPropertySettable(self, &address, &settable) == noErr && settable.boolValue
    }

    /// The hardware behind an aggregate / Multi-Output device (aggregates can't be nested), or the device itself.
    func hardwareUIDs() -> [String] {
        var address = Self.address(kAudioAggregateDevicePropertyFullSubDeviceList)
        if AudioObjectHasProperty(self, &address) {
            var value: Unmanaged<CFArray>?
            var size = UInt32(MemoryLayout<Unmanaged<CFArray>?>.size)
            let status = withUnsafeMutablePointer(to: &value) {
                AudioObjectGetPropertyData(self, &address, 0, nil, &size, $0)
            }
            if status == noErr, let uids = value?.takeRetainedValue() as? [String], !uids.isEmpty { return uids }
        }
        return readString(kAudioDevicePropertyDeviceUID).map { [$0] } ?? []
    }
}

/// Calls `handler` on the main queue whenever a property changes, until released.
final class PropertyListener {
    private let object: AudioObjectID
    private var address: AudioObjectPropertyAddress
    private let block: AudioObjectPropertyListenerBlock

    init(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
         scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, handler: @escaping () -> Void) {
        self.object = object
        address = AudioObjectID.address(selector, scope)
        block = { _, _ in handler() }
        AudioObjectAddPropertyListenerBlock(object, &address, .main, block)
    }

    deinit { AudioObjectRemovePropertyListenerBlock(object, &address, .main, block) }
}
