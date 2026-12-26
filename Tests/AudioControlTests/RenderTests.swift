import AudioToolbox
import Testing
@testable import AudioControl

/// Runs `render` once; each buffer is (channels, samples).
private func run(_ inputs: [(Int, [Float])], out: (channels: Int, frames: Int), state: RenderState) -> ([Float], RenderState) {
    let input = AudioBufferList.allocate(maximumBuffers: inputs.count)
    let output = AudioBufferList.allocate(maximumBuffers: 1)
    for (index, item) in inputs.enumerated() {
        let data = UnsafeMutablePointer<Float>.allocate(capacity: item.1.count)
        data.initialize(from: item.1, count: item.1.count)
        input[index] = AudioBuffer(mNumberChannels: UInt32(item.0), mDataByteSize: UInt32(item.1.count * 4), mData: data)
    }
    let count = out.channels * out.frames
    let result = UnsafeMutablePointer<Float>.allocate(capacity: count)
    result.initialize(repeating: 9, count: count)
    output[0] = AudioBuffer(mNumberChannels: UInt32(out.channels), mDataByteSize: UInt32(count * 4), mData: result)
    var state = state
    render(input, output, &state)
    defer {
        input.forEach { $0.mData?.deallocate() }
        result.deallocate(); free(input.unsafeMutablePointer); free(output.unsafeMutablePointer)
    }
    return (Array(UnsafeBufferPointer(start: result, count: count)), state)
}

private let half = RenderState(target: 0.5, current: 0.5, ramp: 0.1)

@Test func scalesStereo() {
    #expect(run([(2, [1, -1, 0.5, 0])], out: (2, 2), state: half).0 == [0.5, -0.5, 0.25, 0])
}

@Test func usesTapNotMicrophone() {
    #expect(run([(1, [1, 1]), (2, [0.2, 0.4, 0, 0])], out: (2, 2), state: half).0 == [0.1, 0.2, 0, 0])
}

@Test func silencesExtraChannelsAndMissingFrames() {
    #expect(run([(2, [1, 1])], out: (4, 2), state: half).0 == [0.5, 0.5, 0, 0, 0, 0, 0, 0])
}

@Test func mixesDownToMono() {
    #expect(run([(2, [1, 0])], out: (1, 1), state: half).0 == [0.25])
}

@Test func rampsInsteadOfJumping() {
    let (samples, state) = run([(1, [Float](repeating: 1, count: 100))], out: (1, 100),
                               state: RenderState(target: 0, current: 1, ramp: 0.1))
    #expect(samples[0] == 0.9)
    #expect(zip(samples, samples.dropFirst()).allSatisfy { $0 > $1 })
    #expect(state.current < 0.001)
}

@Test func gainCurve() {
    #expect(Mixer.gain(volume: 1, muted: false) == 1)
    #expect(Mixer.gain(volume: 0.5, muted: false) == 0.25)
    #expect(Mixer.gain(volume: 1, muted: true) == 0)
}

@Test func countsSilenceUntilSound() {
    let quiet = run([(2, [0, 0, 0, 0])], out: (2, 2), state: half).1
    #expect(quiet.quietFrames == half.quietFrames + 2)
    #expect(run([(2, [0, 0, 0, 0.1])], out: (2, 2), state: quiet).1.quietFrames == 0)
}
