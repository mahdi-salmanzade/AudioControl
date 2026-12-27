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
    /// Frames of silence since the last sound; above zero means nothing is audible right now.
    var quietFrames = 1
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
    var isSilent = true
    for sample in 0..<(inFrames * inChannels) where inData[sample] != 0 {
        isSilent = false
        break
    }
    state.pointee.quietFrames = isSilent ? state.pointee.quietFrames + inFrames : 0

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

/// Where a tap plays. Any change means the tap must be rebuilt.
struct TapOutput: Equatable {
    var deviceUIDs: [String]
    var sampleRate: Double
}

struct TapError: Error, CustomStringConvertible {
    let step: String
    let status: OSStatus
    var description: String { "\(step) failed (\(status))" }
}

/// Mutes one app's direct output and replays it at a chosen gain.
/// It stays attached while the app is paused; otherwise the app would be heard at full volume
/// for a moment on every resume, until a new tap was ready.
/// Everything it creates is private to this process, so quitting (or crashing) restores normal audio.
final class AppTap {
    let output: TapOutput
    private let tap: CATapDescription
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let state: UnsafeMutablePointer<RenderState>

    static let uidPrefix = "AudioControl-"

    /// How long to keep audio running after the last sound, so a quick resume is instant.
    static let idleSeconds = 30.0

    init(processes: [AudioObjectID], output: TapOutput, gain: Float, isPlaying: Bool) throws {
        self.output = output
        tap = CATapDescription(stereoMixdownOfProcesses: processes)
        let rate = output.sampleRate > 0 ? Float(output.sampleRate) : 48_000
        state = .allocate(capacity: 1)
        // Start at the target so there's no loud burst; ramp over ~30 ms so changes don't click.
        state.initialize(to: RenderState(target: gain, current: gain, ramp: 1 - exp(-1 / (rate * 0.03))))
        // If this throws, deinit still runs because every stored property is set.
        try setUp(isPlaying: isPlaying)
        // With TapAutoStart, Core Audio waits and starts the replay itself as soon as the app makes a sound.
        try check(AudioDeviceStart(deviceID, procID), "Starting audio")
        // Mid-playback, the app stays audible until our replay has started. From then on it's always muted.
        if tap.muteBehavior != .muted {
            tap.muteBehavior = .muted
            try updateTap()
        }
    }

    var gain: Float {
        get { state.pointee.target }
        set {
            state.pointee.target = newValue
            if state.pointee.quietFrames > 0 { state.pointee.current = newValue }  // nothing to smooth
        }
    }

    private func check(_ status: OSStatus, _ step: String) throws {
        if status != noErr { throw TapError(step: step, status: status) }
    }

    /// Follows the app's helper processes as they come and go, without interrupting the sound.
    func setProcesses(_ processes: [AudioObjectID]) throws {
        guard tap.processes != processes else { return }
        tap.processes = processes
        try updateTap()
    }

    private func updateTap() throws {
        try check(tapID.write(kAudioTapPropertyDescription, tap) ? noErr : -1, "Updating tap")
    }

    /// Once the app has been quiet for a while, goes back to waiting for sound so the Mac can sleep.
    func rearmIfIdle() throws {
        guard Double(state.pointee.quietFrames) > Self.idleSeconds * max(output.sampleRate, 8_000) else { return }
        AudioDeviceStop(deviceID, procID)
        state.pointee.quietFrames = 1
        try check(AudioDeviceStart(deviceID, procID), "Restarting audio")
        log.info("Tap waiting for sound")
    }

    private func setUp(isPlaying: Bool) throws {
        guard let mainUID = output.deviceUIDs.first else { throw TapError(step: "Finding output device", status: -1) }

        tap.uuid = UUID()
        tap.muteBehavior = isPlaying ? .mutedWhenTapped : .muted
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
            kAudioAggregateDeviceSubDeviceListKey: output.deviceUIDs.enumerated().map { index, uid in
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
        log.info("Tap created for \(self.tap.processes, privacy: .public) on \(mainUID, privacy: .public)")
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
        var processes: [AudioObjectID]
        var output: TapOutput
        var gain: Float
        var isPlaying: Bool
    }

    private let queue = DispatchQueue(label: "app.audiocontrol.taps", qos: .userInitiated)
    private var taps: [String: AppTap] = [:]
    private var idleTimer: DispatchSourceTimer?

    init() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 10, repeating: 10, leeway: .seconds(2))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            for (key, tap) in taps {
                do { try tap.rearmIfIdle() } catch { taps[key] = nil }
            }
        }
        timer.resume()
        idleTimer = timer
    }

    func apply(_ requests: [String: Request], completion: @escaping @MainActor (_ failed: Set<String>) -> Void) {
        queue.async { [self] in
            var failed: Set<String> = []
            for (key, tap) in taps where requests[key]?.output != tap.output { taps[key] = nil }
            // Setting up a tap takes a moment, so whatever is audible goes first.
            for (key, request) in requests.sorted(by: { $0.value.isPlaying && !$1.value.isPlaying }) {
                do {
                    if let tap = taps[key] {
                        tap.gain = request.gain
                        try tap.setProcesses(request.processes)
                    } else {
                        taps[key] = try AppTap(processes: request.processes, output: request.output,
                                               gain: request.gain, isPlaying: request.isPlaying)
                    }
                } catch {
                    // Drop the tap so the app is heard normally rather than left muted.
                    log.error("\(key, privacy: .public): \(String(describing: error), privacy: .public)")
                    taps[key] = nil
                    failed.insert(key)
                }
            }
            Task { @MainActor [failed] in completion(failed) }
        }
    }
}
