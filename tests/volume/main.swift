import Foundation
import CoreAudio

// Tests the real-time volume processor (Sys/volume.c): gain, ramping, channel mapping and robustness —
// against hand-built AudioBufferLists, the same structures Core Audio hands an I/O callback.

var fail = 0
func chk(_ c: Bool, _ l: String, _ d: String = "") {
    print((c ? "PASS " : "FAIL ") + l + (d.isEmpty ? "" : " — " + d)); if !c { fail += 1 }
}

/// An AudioBufferList with one buffer per entry of `layout` (channels per buffer) and `frames` frames.
final class Buffers {
    let raw: UnsafeMutableRawPointer
    let list: UnsafeMutablePointer<AudioBufferList>
    var data: [UnsafeMutablePointer<Float>] = []
    let frames: Int
    init(layout: [Int], frames: Int) {
        self.frames = frames
        let size = MemoryLayout<AudioBufferList>.size + max(0, layout.count - 1) * MemoryLayout<AudioBuffer>.size
        raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        list = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
        list.pointee.mNumberBuffers = UInt32(layout.count)
        let bufs = UnsafeMutableAudioBufferListPointer(list)
        for (i, ch) in layout.enumerated() {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: frames * ch)
            p.initialize(repeating: 0, count: frames * ch)
            data.append(p)
            bufs[i] = AudioBuffer(mNumberChannels: UInt32(ch), mDataByteSize: UInt32(frames * ch * 4), mData: p)
        }
    }
    deinit { data.forEach { $0.deallocate() }; raw.deallocate() }
}

let rate = 48000.0
let slopeFrames = Int(0.020 * rate)   // full-scale change takes ~20 ms

// A constant 0.5 on both channels, interleaved stereo, 512 frames.
func stereoIn(_ value: Float = 0.5, frames: Int = 512) -> Buffers {
    let b = Buffers(layout: [2], frames: frames)
    for i in 0..<(frames * 2) { b.data[0][i] = value }
    return b
}
/// Render `cycles` consecutive I/O cycles and return every output sample of channel 0.
func run(_ v: OpaquePointer, cycles: Int, input: Buffers? = nil, layout: [Int] = [2], frames: Int = 512) -> [Float] {
    var all: [Float] = []
    for _ in 0..<cycles {
        let inp = input ?? stereoIn(frames: frames)
        let out = Buffers(layout: layout, frames: frames)
        dm_vol_render(v, inp.list, out.list)
        let ch = layout[0]
        for f in 0..<frames { all.append(out.data[0][f * ch]) }
    }
    return all
}

// 1) Settles on the requested gain.
let v1 = dm_vol_create(0.5, rate)!
let o1 = run(v1, cycles: 8)
chk(abs(o1.last! - 0.25) < 1e-6, "gain 0.5 on a 0.5 signal → 0.25", "\(o1.last!)")

// 2) STARTS from silence and fades up — an engine restart must never blast the output.
chk(o1.first! < 0.01, "starts at silence", "first=\(o1.first!)")
chk(zip(o1, o1.dropFirst()).allSatisfy { $1 >= $0 - 1e-7 }, "the fade-in is monotonic")
chk(o1.enumerated().first { $0.element > 0.2499 }?.offset ?? 99999 <= slopeFrames / 2 + 600, "…and takes about 20 ms × gain")

// 3) A gain change glides: no sample-to-sample jump bigger than the ramp slope × the signal (no clicks).
dm_vol_set_gain(v1, 1.0)
let o2 = run(v1, cycles: 8)
let maxStep = zip(o2, o2.dropFirst()).map { abs($1 - $0) }.max()!
chk(maxStep <= 0.5 / Float(slopeFrames) + 1e-6, "raising the gain never jumps (largest step \(maxStep))")
chk(abs(o2.last! - 0.5) < 1e-6, "…and ends at unity")
dm_vol_set_gain(v1, 0)
let o3 = run(v1, cycles: 8)
chk(abs(o3.last!) < 1e-9, "gain 0 → silence")
chk(zip(o3, o3.dropFirst()).map { abs($1 - $0) }.max()! <= 0.5 / Float(slopeFrames) + 1e-6, "muting glides too (no click)")
dm_vol_destroy(v1)

// 4) Channel mapping.
let v2 = dm_vol_create(1.0, rate)!
_ = run(v2, cycles: 4)   // finish the fade-in
let left = Buffers(layout: [2], frames: 256), outL = Buffers(layout: [2], frames: 256)
for f in 0..<256 { left.data[0][f * 2] = 0.8; left.data[0][f * 2 + 1] = -0.4 }
dm_vol_render(v2, left.list, outL.list)
chk(abs(outL.data[0][2 * 255] - 0.8) < 1e-6 && abs(outL.data[0][2 * 255 + 1] + 0.4) < 1e-6, "stereo → stereo keeps each channel")
let planarIn = Buffers(layout: [1, 1], frames: 256), outPlanar = Buffers(layout: [1, 1], frames: 256)
for f in 0..<256 { planarIn.data[0][f] = 0.3; planarIn.data[1][f] = -0.6 }
dm_vol_render(v2, planarIn.list, outPlanar.list)
chk(abs(outPlanar.data[0][255] - 0.3) < 1e-6 && abs(outPlanar.data[1][255] + 0.6) < 1e-6, "planar buffers map by channel")
let quadOut = Buffers(layout: [4], frames: 256)
dm_vol_render(v2, left.list, quadOut.list)
chk(abs(quadOut.data[0][4 * 255] - 0.8) < 1e-6 && quadOut.data[0][4 * 255 + 2] == 0 && quadOut.data[0][4 * 255 + 3] == 0,
    "a stereo input on a 4-channel output silences the extra channels")
let monoIn = Buffers(layout: [1], frames: 256), stereoOut = Buffers(layout: [2], frames: 256)
for f in 0..<256 { monoIn.data[0][f] = 0.5 }
dm_vol_render(v2, monoIn.list, stereoOut.list)
chk(abs(stereoOut.data[0][2 * 255] - 0.5) < 1e-6 && abs(stereoOut.data[0][2 * 255 + 1] - 0.5) < 1e-6, "a mono input feeds every output channel")

// 5) Robustness: no input, mismatched sizes, hostile gains.
let loud = Buffers(layout: [2], frames: 128)
for i in 0..<256 { loud.data[0][i] = 0.9 }
dm_vol_render(v2, nil, loud.list)
chk((0..<256).allSatisfy { loud.data[0][$0] == 0 }, "no input → the output is written as silence")
let shortIn = stereoIn(0.5, frames: 64), longOut = Buffers(layout: [2], frames: 256)
for i in 0..<512 { longOut.data[0][i] = 7 }
dm_vol_render(v2, shortIn.list, longOut.list)
chk(longOut.data[0][2 * 63] != 7 && longOut.data[0][2 * 200] == 0, "a short input never reads past its end; the rest is silent")
dm_vol_set_gain(v2, .nan); _ = run(v2, cycles: 4)
chk(run(v2, cycles: 1).allSatisfy { $0 == 0 }, "a NaN gain is treated as silence, never passed through")
dm_vol_set_gain(v2, 1e9); _ = run(v2, cycles: 8)
chk(abs(run(v2, cycles: 1).last! - 2.0) < 1e-5, "an absurd gain is clamped (4×)")
chk(dm_vol_callbacks(v2) > 10, "the heartbeat counts render calls", "\(dm_vol_callbacks(v2))")
chk(dm_vol_take_peak(v2) > 1.0 && dm_vol_take_peak(v2) == 0, "peak is reported then reset")
// The input peak is what the tap delivered, before the gain: it tells "the tap hears nothing" from "volume 0".
dm_vol_set_gain(v2, 0); _ = run(v2, cycles: 8); _ = dm_vol_take_input_peak(v2)
_ = run(v2, cycles: 1, input: stereoIn(0.7))
chk(abs(dm_vol_take_input_peak(v2) - 0.7) < 1e-6, "input peak ignores the gain (0.7 heard at volume 0)")
chk(dm_vol_take_input_peak(v2) == 0, "…and resets after reading")
_ = run(v2, cycles: 1, input: stereoIn(0))
chk(dm_vol_take_input_peak(v2) == 0, "digital silence in → input peak 0")
dm_vol_render(nil, nil, nil); dm_vol_set_gain(nil, 1); dm_vol_destroy(nil)
chk(true, "NULL arguments are ignored")
dm_vol_destroy(v2)

// 6) A device at 44.1 kHz ramps over the same ~20 ms.
let v3 = dm_vol_create(1.0, 44100)!
let o6 = run(v3, cycles: 8)
chk(abs(o6.last! - 0.5) < 1e-6 && (o6.firstIndex { $0 > 0.4999 } ?? 99999) <= Int(0.020 * 44100) + 4, "the ramp follows the sample rate")
dm_vol_destroy(v3)

print(fail == 0 ? "ALL VOLUME TESTS PASSED" : "\(fail) VOLUME TEST(S) FAILED")
exit(Int32(fail))
