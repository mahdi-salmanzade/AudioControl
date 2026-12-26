// Per-app volume via Core Audio process taps. Derived from FineTune's ProcessTapController
// (Copyright (C) 2026 Ronit Singh, GPL-3.0), heavily simplified.
import AudioToolbox
import os

private let log = Logger(subsystem: "app.audiocontrol.AudioControl", category: "tap")

/// State shared with the real-time audio thread.
struct RenderState {
    var target: Float
    var current: Float
    var ramp: Float
}

/// Copies tapped audio to the output with a smoothed gain. Runs on the real-time thread:
/// no allocation, locks, logging or Objective-C.
func render(_ input: UnsafeMutableAudioBufferListPointer, _ output: UnsafeMutableAudioBufferListPointer,
            _ state: UnsafeMutablePointer<RenderState>) {
    for buffer in output {
        if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
    }
    // The tap is always the last input stream; earlier ones are the device's own microphones.
    guard input.count > 0, output.count > 0 else { return }
    let source = input[input.count - 1]
    guard let inData = source.mData?.assumingMemoryBound(to: Float.self) else { return }
    let inChannels = max(1, Int(source.mNumberChannels))
    let inFrames = Int(source.mDataByteSize) / 4 / inChannels
    let start = state.pointee.current
    let target = state.pointee.target
    let ramp = state.pointee.ramp
    var end = start

    for buffer in output {
        guard let outData = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
        let outChannels = max(1, Int(buffer.mNumberChannels))
        let frames = min(inFrames, Int(buffer.mDataByteSize) / 4 / outChannels)
        var gain = start
        for frame in 0..<frames {
            gain += (target - gain) * ramp
            let from = frame * inChannels, to = frame * outChannels
            if outChannels == 1 {
                var sum: Float = 0
                for channel in 0..<inChannels { sum += inData[from + channel] }
                outData[to] = sum / Float(inChannels) * gain
            } else if inChannels == 1 {
                outData[to] = inData[from] * gain
                outData[to + 1] = inData[from] * gain
            } else {
                for channel in 0..<min(inChannels, outChannels) {
                    outData[to + channel] = inData[from + channel] * gain
                }
            }
        }
        end = gain
    }
    state.pointee.current = end
}

/// What a tap is attached to. Any change means the tap must be rebuilt.
struct TapSource: Equatable {
    var processes: [AudioObjectID]
    var deviceUIDs: [String]
    var sampleRate: Double
}

struct TapError: Error, CustomStringConvertible {
    let step: String
    let status: OSStatus
    var description: String { "\(step) failed (\(status))" }
}

/// Mutes one app's direct output and replays it at a chosen gain.
/// Everything it creates is private to this process, so quitting (or crashing) restores normal audio.
final class AppTap {
    let source: TapSource
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let state: UnsafeMutablePointer<RenderState>

    static let uidPrefix = "AudioControl-"

    init(source: TapSource, gain: Float) throws {
        self.source = source
        let rate = source.sampleRate > 0 ? Float(source.sampleRate) : 48_000
        state = .allocate(capacity: 1)
        // Start at the target so there's no loud burst; ramp over ~30 ms so changes don't click.
        state.initialize(to: RenderState(target: gain, current: gain, ramp: 1 - exp(-1 / (rate * 0.03))))
        // If this throws, deinit still runs because every stored property is set.
        try start()
    }

    var gain: Float {
        get { state.pointee.target }
        set { state.pointee.target = newValue }
    }

    private func check(_ status: OSStatus, _ step: String) throws {
        if status != noErr { throw TapError(step: step, status: status) }
    }

    private func start() throws {
        guard let mainUID = source.deviceUIDs.first else { throw TapError(step: "Finding output device", status: -1) }

        let tap = CATapDescription(stereoMixdownOfProcesses: source.processes)
        tap.uuid = UUID()
        tap.muteBehavior = .mutedWhenTapped
        tap.isPrivate = true
        try check(AudioHardwareCreateProcessTap(tap, &tapID), "Creating tap")

        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "AudioControl",
            kAudioAggregateDeviceUIDKey: Self.uidPrefix + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: mainUID,
            kAudioAggregateDeviceClockDeviceKey: mainUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: source.deviceUIDs.enumerated().map { index, uid in
                [kAudioSubDeviceUIDKey: uid, kAudioSubDeviceDriftCompensationKey: index > 0] as [String: Any]
            },
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: tap.uuid.uuidString, kAudioSubTapDriftCompensationKey: false] as [String: Any]
            ],
        ]
        try check(AudioHardwareCreateAggregateDevice(description as CFDictionary, &deviceID), "Creating device")

        // The aggregate's streams appear shortly after creation.
        for _ in 0..<100 where !isReady { usleep(20_000) }
        guard isReady else { throw TapError(step: "Waiting for device", status: -1) }

        try check(AudioDeviceCreateIOProcID(deviceID, { _, _, input, _, output, _, context in
            render(UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)),
                   UnsafeMutableAudioBufferListPointer(output),
                   context!.assumingMemoryBound(to: RenderState.self))
            return noErr
        }, state, &procID), "Creating audio callback")
        ignoreMicrophones()
        try check(AudioDeviceStart(deviceID, procID), "Starting audio")
        log.info("Tap started for \(self.source.processes, privacy: .public) on \(mainUID, privacy: .public)")
    }

    private var isReady: Bool {
        !deviceID.readIDs(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput).isEmpty
            && !deviceID.readIDs(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput).isEmpty
    }

    /// Marks the output device's own inputs as unused so a headset or USB interface doesn't turn its mic on.
    private func ignoreMicrophones() {
        guard let procID else { return }
        let count = deviceID.readIDs(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput).count
        guard count > 1 else { return }
        // AudioHardwareIOProcStreamUsage: { void *proc; UInt32 count; UInt32 isOn[count]; }
        let header = MemoryLayout<UnsafeRawPointer>.size + 4
        let size = header + count * 4
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { raw.deallocate() }
        raw.storeBytes(of: unsafeBitCast(procID, to: UnsafeRawPointer.self), as: UnsafeRawPointer.self)
        raw.storeBytes(of: UInt32(count), toByteOffset: header - 4, as: UInt32.self)
        for index in 0..<count {
            raw.storeBytes(of: index == count - 1 ? 1 : 0, toByteOffset: header + index * 4, as: UInt32.self)
        }
        var address = AudioObjectID.address(kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput)
        AudioObjectSetPropertyData(deviceID, &address, 0, nil, UInt32(size), raw)
    }

    deinit {
        // Order matters: stop, destroy callback (waits for it to finish), device, tap.
        if let procID {
            AudioDeviceStop(deviceID, procID)
            AudioDeviceDestroyIOProcID(deviceID, procID)
        }
        if deviceID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(deviceID) }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        state.deallocate()
    }
}

/// Keeps the running taps matching what's wanted. Core Audio setup blocks, so it all happens on one queue.
final class TapEngine: @unchecked Sendable {
    struct Request {
        var source: TapSource
        var gain: Float
    }

    private let queue = DispatchQueue(label: "app.audiocontrol.taps", qos: .userInitiated)
    private var taps: [String: AppTap] = [:]

    func apply(_ requests: [String: Request], completion: @escaping @MainActor (_ failed: Set<String>) -> Void) {
        queue.async { [self] in
            var failed: Set<String> = []
            for (key, tap) in taps where requests[key]?.source != tap.source { taps[key] = nil }
            for (key, request) in requests {
                if let tap = taps[key] {
                    tap.gain = request.gain
                } else {
                    do {
                        taps[key] = try AppTap(source: request.source, gain: request.gain)
                    } catch {
                        log.error("\(key, privacy: .public): \(String(describing: error), privacy: .public)")
                        failed.insert(key)
                    }
                }
            }
            Task { @MainActor [failed] in completion(failed) }
        }
    }
}
