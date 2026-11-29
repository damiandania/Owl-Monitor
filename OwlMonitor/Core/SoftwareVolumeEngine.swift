import Foundation
import CoreAudio
import AudioToolbox
import os

/// The software volume's own log, readable with
/// `/usr/bin/log show --predicate 'subsystem == "app.owlmonitor.volume"' --info --last 1h` (the full path: in zsh, `log` is a shell builtin).
enum VolumeLog {
    static let engine = Logger(subsystem: "app.owlmonitor.volume", category: "engine")
    static let watchdog = Logger(subsystem: "app.owlmonitor.volume", category: "watchdog")
}

/// A software volume for an output that has none: it reads ALL the system's audio through a Core Audio
/// process tap (the originals are muted while it does), multiplies it by a gain, and plays the result on the
/// real device through a private aggregate device — so the apps keep playing to the monitor as usual and the
/// level they come out at is ours.
///
/// Nothing system-wide is installed: no driver, no admin password. If this process dies for any reason,
/// macOS destroys the tap and the audio returns to the output by itself.
///
/// While nothing is playing the engine is PAUSED (`pause`): its I/O stops, so the audio server stops holding
/// the Mac and the HDMI display awake on its behalf, but the tap stays — muting — so the next sound can't
/// come out at full volume before `resume` (milliseconds) puts the gain back in the path.
///
/// `start` and `stop` block for a moment (they talk to the audio server) — call them off the main thread, and
/// never concurrently with each other. `setGain` is wait-free and can be called from anywhere.
final class SoftwareVolumeEngine: @unchecked Sendable {
    enum Failure: Error, CustomStringConvertible {
        case tap(OSStatus), aggregate(OSStatus), ioProc(OSStatus), start(OSStatus), noHeartbeat, deviceNotPlaying, allocation, cancelled

        var description: String {
            switch self {
            case .tap(let s): "couldn't create the audio tap (\(AudioOutput.fourCC(UInt32(bitPattern: s))) \(s))"
            case .aggregate(let s): "couldn't create the aggregate device (\(s))"
            case .ioProc(let s): "couldn't create the I/O callback (\(s))"
            case .start(let s): "couldn't start the device (\(s))"
            case .noHeartbeat: "the device started but never delivered audio"
            case .deviceNotPlaying: "the output isn't playing audio — unplug and replug it (HDMI), or restart the audio service"
            case .allocation: "out of memory"
            case .cancelled: "cancelled"
            }
        }
    }

    private let lock = NSLock()
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var vol: OpaquePointer?   // dm_vol *
    private(set) var outputUID: String?
    /// The output device's object id when the engine was built. HDMI devices are re-created (same UID, new id)
    /// when the monitor re-syncs; an engine still pointing at the old one plays into nothing.
    private(set) var outputID = AudioObjectID(kAudioObjectUnknown)
    /// The I/O callback is running (false while paused or stopped).
    private var ioRunning = false
    /// The sample rate the running engine was built at (0 when stopped).
    private(set) var sampleRate: Double = 0
    /// Bumped by every `stop()`. A `start` that finds it changed when it finishes was cancelled in the middle
    /// (the Mac going to sleep, the user turning it off): it tears itself down instead of leaving a tap alive.
    private var generation = 0

    /// Built and holding the tap (playing or paused).
    var isRunning: Bool { lock.withLock { vol != nil && procID != nil && outputUID != nil } }

    /// Built and its I/O is running — what makes the audio server keep the Mac awake.
    var isIOActive: Bool { lock.withLock { vol != nil && procID != nil && outputUID != nil && ioRunning } }

    /// Render calls so far — proves the I/O callback is alive.
    var heartbeat: UInt32 { lock.withLock { vol.map { dm_vol_callbacks($0) } ?? 0 } }

    /// Output peak since the last call (diagnostics).
    func takePeak() -> Float { lock.withLock { vol.map { dm_vol_take_peak($0) } ?? 0 } }

    /// Peak of what the tap delivered since the last call, before the gain.
    func takeInputPeak() -> Float { lock.withLock { vol.map { dm_vol_take_input_peak($0) } ?? 0 } }

    /// Move to a linear gain (0…1). Glides over ~20 ms.
    func setGain(_ gain: Float) { lock.withLock { if let vol { dm_vol_set_gain(vol, gain) } } }

    /// Start processing the system audio onto the output device `outputUID`, fading up to `gain`.
    /// Throws, leaving nothing behind, if any step fails or no audio ever arrives.
    func start(outputUID: String, outputID: AudioObjectID, gain: Float) throws {
        stop()
        let mine = lock.withLock { generation }
        // First, before any tap exists (a tap mutes the original output): is the device even consuming audio?
        // A wedged sink would leave the Mac silent with nothing playing; this way nothing is touched.
        guard AudioOutput.deviceIsPlaying(outputID, timeout: 2.5) else { throw Failure.deviceNotPlaying }
        guard lock.withLock({ generation }) == mine else { throw Failure.cancelled }
        do {
            try build(outputUID: outputUID, gain: gain, generation: mine)
            guard lock.withLock({ generation }) == mine else { throw Failure.cancelled }
        } catch {
            VolumeLog.engine.error("start on \(outputUID, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            stop()
            throw error
        }
        lock.withLock { self.outputUID = outputUID; self.outputID = outputID }
        VolumeLog.engine.notice("started on \(outputUID, privacy: .public) (device \(outputID)) at \(self.sampleRate, privacy: .public) Hz")
    }

    /// Stop the I/O but keep the tap and the aggregate: the audio server no longer counts us as playing (so it
    /// stops preventing sleep), and the originals stay muted so nothing can blast out before `resume`.
    /// No-op unless running. Blocking for a moment; on the engine's queue.
    func pause() {
        let (agg, proc) = lock.withLock { (aggregateID, procID) }
        guard let proc, agg != kAudioObjectUnknown, lock.withLock({ ioRunning }) else { return }
        let status = AudioDeviceStop(agg, proc)
        lock.withLock { ioRunning = false }
        VolumeLog.engine.notice("paused (nothing playing) — status \(status)")
    }

    /// Restart the I/O of a paused engine and prove it ticks. Throws `.noHeartbeat` if it doesn't within
    /// `timeout`: the caller must then rebuild or stop, never leave the tap muting with nothing playing.
    func resume(timeout: Double = 1.5) throws {
        let (agg, proc) = lock.withLock { (aggregateID, procID) }
        guard let proc, agg != kAudioObjectUnknown else { throw Failure.cancelled }
        if lock.withLock({ ioRunning }) { return }
        let before = heartbeat
        let status = AudioDeviceStart(agg, proc)
        guard status == noErr else {
            VolumeLog.engine.error("resume failed to start the device: \(status)")
            throw Failure.start(status)
        }
        lock.withLock { ioRunning = true }
        let deadline = Date().addingTimeInterval(timeout)
        while heartbeat == before {
            guard Date() < deadline else {
                VolumeLog.engine.error("resumed but the I/O callback never ran")
                throw Failure.noHeartbeat
            }
            Thread.sleep(forTimeInterval: 0.005)
        }
        VolumeLog.engine.notice("resumed (an app is playing)")
    }

    private func build(outputUID: String, gain: Float, generation mine: Int) throws {
        // The tap hears every process except this one: our own output to the device must not be captured
        // again, or it would loop.
        var excluded: [AudioObjectID] = []
        if let me = Self.ownProcessObject() { excluded.append(me) }
        let tapDescription = CATapDescription(stereoGlobalTapButExcludeProcesses: excluded)
        tapDescription.name = "Owl Monitor volume"
        tapDescription.isPrivate = true
        // Muted, not mutedWhenTapped: while the engine is paused nobody reads the tap, and mutedWhenTapped
        // would let a new sound through at full volume until the I/O is back. Paused means nothing plays.
        tapDescription.muteBehavior = .muted

        var tap = AudioObjectID(kAudioObjectUnknown)
        var status = AudioHardwareCreateProcessTap(tapDescription, &tap)
        guard status == noErr else { throw Failure.tap(status) }
        lock.withLock { tapID = tap }

        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Owl Monitor volume",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                               kAudioSubTapUIDKey: tapDescription.uuid.uuidString]],
        ]
        var aggregate = AudioObjectID(kAudioObjectUnknown)
        status = AudioHardwareCreateAggregateDevice(description as CFDictionary, &aggregate)
        guard status == noErr else { throw Failure.aggregate(status) }
        lock.withLock { aggregateID = aggregate }

        var rateAddress = AudioOutput.address(kAudioDevicePropertyNominalSampleRate)
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        _ = AudioObjectGetPropertyData(aggregate, &rateAddress, 0, nil, &size, &rate)

        guard let processor = dm_vol_create(gain, rate) else { throw Failure.allocation }
        lock.withLock { vol = processor; sampleRate = rate }

        // The I/O callback does nothing but hand the buffers to the C processor — nothing allocated, no locks —
        // so it can run where Core Audio wants it: on its real-time I/O thread (no dispatch queue). A normal
        // queue, as the first spike used, can be starved by a busy machine and the audio drops out.
        nonisolated(unsafe) let renderer = processor
        var proc: AudioDeviceIOProcID?
        status = AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate, nil) { _, input, _, output, _ in
            dm_vol_render(renderer, input, output)
        }
        guard status == noErr, let proc else { throw Failure.ioProc(status) }
        lock.withLock { procID = proc }

        status = AudioDeviceStart(aggregate, proc)
        guard status == noErr else { throw Failure.start(status) }
        lock.withLock { ioRunning = true }

        // Don't call it running until audio actually flows: a device that starts but never calls back would
        // leave the original output muted and nothing playing. An HDMI sink that has just been selected, on a
        // busy Mac, can take a few seconds to wake, so the wait is generous — but it ends the moment a callback
        // arrives, and gives up if the start was cancelled meanwhile.
        let deadline = Date().addingTimeInterval(5)
        while heartbeat == 0 {
            guard lock.withLock({ generation }) == mine else { throw Failure.cancelled }
            guard Date() < deadline else { throw Failure.noHeartbeat }
            Thread.sleep(forTimeInterval: 0.02)
        }
    }

    /// Tear everything down, in the order that guarantees the audio comes back: stop the device, drop the
    /// callback, destroy the aggregate, destroy the tap (which un-mutes the original output), free the processor.
    func stop() {
        lock.lock()
        generation += 1
        let (agg, tap, proc, processor) = (aggregateID, tapID, procID, vol)
        procID = nil; aggregateID = AudioObjectID(kAudioObjectUnknown); tapID = AudioObjectID(kAudioObjectUnknown); vol = nil
        outputUID = nil
        outputID = AudioObjectID(kAudioObjectUnknown)
        ioRunning = false
        sampleRate = 0
        lock.unlock()
        if tap != kAudioObjectUnknown { VolumeLog.engine.notice("stopped — tap destroyed, original audio unmuted") }

        if let proc, agg != kAudioObjectUnknown {
            AudioDeviceStop(agg, proc)
            AudioDeviceDestroyIOProcID(agg, proc)
        }
        if agg != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(agg) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        if let processor { dm_vol_destroy(processor) }
    }

    /// This process as a Core Audio object, or nil if the audio server doesn't know it yet.
    private static func ownProcessObject() -> AudioObjectID? {
        var address = AudioOutput.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = getpid()
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                                UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }
}
