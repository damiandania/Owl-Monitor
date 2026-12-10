import Foundation
import CoreAudio

/// One audio output device, as far as the volume control cares.
struct AudioOutputDevice: Equatable, Sendable {
    let id: AudioObjectID
    let uid: String
    let name: String
    /// Core Audio's transport type as a four-character code ("hdmi", "usb ", "bltn", "blue", …).
    let transport: String
    let channels: Int
    /// The device has a hardware volume the system can set (on its main element, or on every channel).
    let hasVolume: Bool
    /// The device has a hardware mute switch.
    let hasMute: Bool
}

/// Reading and driving the system's output devices — their hardware volume and mute — through Core
/// Audio. Everything here is non-blocking and safe to call from any thread.
enum AudioOutput {
    private static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    // MARK: Devices

    static func defaultOutputID() -> AudioObjectID? {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice)
        var id: AudioObjectID = 0
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &id) == noErr, id != kAudioObjectUnknown else { return nil }
        return id
    }

    static func defaultOutput() -> AudioOutputDevice? { defaultOutputID().flatMap(device) }

    /// Every device that can play audio.
    static func allOutputs() -> [AudioOutputDevice] {
        var a = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap(device)
    }

    /// The device with this id, if it has output channels.
    static func device(_ id: AudioObjectID) -> AudioOutputDevice? {
        let channels = outputChannelCount(id)
        guard channels > 0, let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
        return AudioOutputDevice(
            id: id, uid: uid, name: string(id, kAudioObjectPropertyName) ?? uid,
            transport: fourCC(uint32(id, kAudioDevicePropertyTransportType) ?? 0),
            channels: channels,
            hasVolume: !settableElements(id, kAudioDevicePropertyVolumeScalar).isEmpty,
            hasMute: !settableElements(id, kAudioDevicePropertyMute).isEmpty)
    }

    /// The device with this UID.
    static func device(uid: String) -> AudioOutputDevice? { allOutputs().first { $0.uid == uid } }

    // MARK: Hardware volume and mute

    /// The device's hardware volume, 0…1 — the same scale as the system's slider — or nil if it has none.
    static func volume(of d: AudioOutputDevice) -> Float? {
        let elements = settableElements(d.id, kAudioDevicePropertyVolumeScalar)
        let values = elements.compactMap { float(d.id, kAudioDevicePropertyVolumeScalar, $0) }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Float(values.count)
    }

    /// Set the hardware volume (0…1) on every element it has. False if the device has none or refused.
    @discardableResult
    static func setVolume(_ value: Float, of d: AudioOutputDevice) -> Bool {
        let elements = settableElements(d.id, kAudioDevicePropertyVolumeScalar)
        guard !elements.isEmpty else { return false }
        var ok = true
        for e in elements { ok = setFloat(d.id, kAudioDevicePropertyVolumeScalar, e, min(1, max(0, value))) && ok }
        return ok
    }

    static func isMuted(_ d: AudioOutputDevice) -> Bool? {
        let elements = settableElements(d.id, kAudioDevicePropertyMute)
        guard let e = elements.first else { return nil }
        var a = address(kAudioDevicePropertyMute, scope: kAudioObjectPropertyScopeOutput, element: e)
        var v: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(d.id, &a, 0, nil, &size, &v) == noErr ? v != 0 : nil
    }

    @discardableResult
    static func setMuted(_ muted: Bool, of d: AudioOutputDevice) -> Bool {
        let elements = settableElements(d.id, kAudioDevicePropertyMute)
        guard !elements.isEmpty else { return false }
        var ok = true
        for e in elements {
            var a = address(kAudioDevicePropertyMute, scope: kAudioObjectPropertyScopeOutput, element: e)
            var v: UInt32 = muted ? 1 : 0
            ok = AudioObjectSetPropertyData(d.id, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &v) == noErr && ok
        }
        return ok
    }

    // MARK: Property plumbing

    /// The elements of `selector` (output scope) that can be SET: the main element if it can, else every
    /// output channel if they all can. Empty means the device doesn't offer that control — an HDMI monitor
    /// typically offers neither, which is exactly when a software volume is needed.
    static func settableElements(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> [AudioObjectPropertyElement] {
        func settable(_ e: AudioObjectPropertyElement) -> Bool {
            var a = address(selector, scope: kAudioObjectPropertyScopeOutput, element: e)
            guard AudioObjectHasProperty(id, &a) else { return false }
            var w: DarwinBoolean = false
            return AudioObjectIsPropertySettable(id, &a, &w) == noErr && w.boolValue
        }
        if settable(kAudioObjectPropertyElementMain) { return [kAudioObjectPropertyElementMain] }
        let n = outputChannelCount(id)
        let channelElements = (1...max(1, n)).map { AudioObjectPropertyElement($0) }
        return n > 0 && channelElements.allSatisfy(settable) ? channelElements : []
    }

    /// Whether the device is actually consuming audio: opens an I/O callback on the REAL device (no tap, nothing
    /// muted — it just writes silence) and waits for it to be called. A sink that is wedged — an HDMI output
    /// after rapid switching, say — never calls back, and no software volume can work through it. Blocking: call
    /// it off the main thread; Core Audio itself can stall while the audio service is stuck, so the caller must
    /// bound its own wait.
    static func deviceIsPlaying(_ id: AudioObjectID, timeout: Double) -> Bool {
        let rate = max(nominalSampleRate(of: id), 44100)
        guard let counter = dm_vol_create(0, rate) else { return false }   // reused only for its render counter
        defer { dm_vol_destroy(counter) }
        nonisolated(unsafe) let renderer = counter
        var proc: AudioDeviceIOProcID?
        guard AudioDeviceCreateIOProcIDWithBlock(&proc, id, nil, { _, input, _, output, _ in
            dm_vol_render(renderer, input, output)
        }) == noErr, let proc else { return false }
        defer { AudioDeviceDestroyIOProcID(id, proc) }
        guard AudioDeviceStart(id, proc) == noErr else { return false }
        defer { AudioDeviceStop(id, proc) }
        let deadline = Date().addingTimeInterval(timeout)
        while dm_vol_callbacks(counter) == 0 {
            guard Date() < deadline else { return false }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return true
    }

    /// The device's current nominal sample rate, or 0.
    static func nominalSampleRate(of id: AudioObjectID) -> Double {
        var a = address(kAudioDevicePropertyNominalSampleRate)
        var v: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : 0
    }

    /// A fingerprint of the audio setup: every output's UID plus the default one. It changes only when a device
    /// appears or goes away, or the default moves — NOT when the audio server reshuffles its own object list
    /// (which creating our private aggregate device also does).
    static func outputsSignature() -> String {
        // Aggregate devices ('grup') are left out: the engine's own private aggregate is visible to this process,
        // so every start or teardown changed the signature, reset the retry back-off and retried 1 s later — a
        // failing start was retried every ~5 s for minutes (62 times in one night), muting and unmuting the output.
        let real = allOutputs().filter { $0.transport != "grup" }
        return (real.map(\.uid).sorted() + [defaultOutput()?.uid ?? "-"]).joined(separator: "|")
    }

    static func outputChannelCount(_ id: AudioObjectID) -> Int {
        var a = address(kAudioDevicePropertyStreamConfiguration, scope: kAudioObjectPropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var a = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr, let v = value else { return nil }
        return v.takeRetainedValue() as String
    }

    static func uint32(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var a = address(selector)
        var v: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    static func float(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                      _ element: AudioObjectPropertyElement) -> Float? {
        var a = address(selector, scope: kAudioObjectPropertyScopeOutput, element: element)
        var v: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    private static func setFloat(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                 _ element: AudioObjectPropertyElement, _ value: Float32) -> Bool {
        var a = address(selector, scope: kAudioObjectPropertyScopeOutput, element: element)
        var v = value
        return AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr
    }

    static func fourCC(_ v: UInt32) -> String {
        let bytes = [UInt8(v >> 24), UInt8((v >> 16) & 255), UInt8((v >> 8) & 255), UInt8(v & 255)]
        return String(bytes: bytes, encoding: .ascii) ?? "?"
    }
}
