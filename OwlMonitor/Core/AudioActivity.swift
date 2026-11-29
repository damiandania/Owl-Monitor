import Foundation
import CoreAudio
import IOKit.pwr_mgt

/// Who is playing audio, as the audio server sees it (its process objects, macOS 14.2+), and which sleep
/// assertions it holds for whom. Reads are blocking calls into the audio server: call them off the main thread.
enum AudioActivity {
    private static let system = AudioObjectID(kAudioObjectSystemObject)

    static func processObjects() -> [AudioObjectID] {
        ids(system, kAudioHardwarePropertyProcessObjectList)
    }

    /// Another process (not this one) is running output on `deviceID` — or on an unknown device, when the
    /// audio server doesn't say which (counted, so the engine never pauses under someone who is playing).
    static func othersPlaying(on deviceID: AudioObjectID?) -> Bool {
        let me = getpid()
        for process in processObjects() {
            guard uint32(process, kAudioProcessPropertyIsRunningOutput) == 1 else { continue }
            guard let pid = uint32(process, kAudioProcessPropertyPID).map({ pid_t(bitPattern: $0) }), pid != me else { continue }
            let devices = ids(process, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput)
            if devices.isEmpty || deviceID == nil || devices.contains(deviceID!) { return true }
        }
        return false
    }

    /// The device is running I/O for at least one client.
    static func isRunningSomewhere(_ id: AudioObjectID) -> Bool {
        uint32(id, kAudioDevicePropertyDeviceIsRunningSomewhere) == 1
    }

    /// Every power assertion currently held, with the process each is held on behalf of.
    static func powerAssertions() -> [VolumeEngineGuard.Assertion] {
        var dict: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&dict) == kIOReturnSuccess,
              let byPID = dict?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        var out: [VolumeEngineGuard.Assertion] = []
        for (pid, list) in byPID {
            for a in list {
                let owner = a["Process Name"] as? String ?? ""
                let onBehalf = (a["AssertionOnBehalfOfPID"] as? NSNumber)?.int32Value ?? pid.int32Value
                let type = a["AssertType"] as? String ?? ""
                let since = a["AssertStartWhen"] as? Date ?? Date()
                out.append(.init(ownerName: owner, onBehalfOf: onBehalf, type: type, since: since))
            }
        }
        return out
    }

    // MARK: Plumbing

    static func ids(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var a = AudioOutput.address(selector, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var v = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &a, 0, nil, &size, &v) == noErr else { return [] }
        return v
    }

    static func uint32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        AudioOutput.uint32(object, selector)
    }
}

/// Tells its owner, on the main queue, whenever any process starts or stops output or moves device — so a
/// paused engine resumes the moment something plays, instead of on the next watchdog tick. It only signals;
/// the owner reads `AudioActivity` itself.
@MainActor
final class AudioActivityListener {
    private typealias Registration = (AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)
    private var listRegistration: Registration?
    private var processRegistrations: [AudioObjectID: [Registration]] = [:]
    private let onChange: () -> Void

    init(onChange: @escaping () -> Void) { self.onChange = onChange }

    func start() {
        guard listRegistration == nil else { return }
        var address = AudioOutput.address(kAudioHardwarePropertyProcessObjectList)
        let system = AudioObjectID(kAudioObjectSystemObject)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.processListChanged() }
        }
        if AudioObjectAddPropertyListenerBlock(system, &address, DispatchQueue.main, block) == noErr {
            listRegistration = (system, address, block)
        }
        processListChanged()
    }

    func stop() {
        if let (object, address, block) = listRegistration {
            var a = address
            AudioObjectRemovePropertyListenerBlock(object, &a, DispatchQueue.main, block)
        }
        listRegistration = nil
        for id in Array(processRegistrations.keys) { unwatch(id) }
    }

    private func processListChanged() {
        // The list is read off the main thread: the audio server can stall while devices change.
        Task { [weak self] in
            let current = Set(await Task.detached { AudioActivity.processObjects() }.value)
            guard let self, self.listRegistration != nil else { return }
            for id in self.processRegistrations.keys where !current.contains(id) { self.unwatch(id) }
            for id in current where self.processRegistrations[id] == nil { self.watch(id) }
            self.onChange()
        }
    }

    private func watch(_ process: AudioObjectID) {
        var registrations: [Registration] = []
        for (selector, scope) in [(kAudioProcessPropertyIsRunningOutput, kAudioObjectPropertyScopeGlobal),
                                  (kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput)] {
            var address = AudioOutput.address(selector, scope: scope)
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                MainActor.assumeIsolated { self?.onChange() }
            }
            if AudioObjectAddPropertyListenerBlock(process, &address, DispatchQueue.main, block) == noErr {
                registrations.append((process, address, block))
            }
        }
        processRegistrations[process] = registrations
    }

    private func unwatch(_ process: AudioObjectID) {
        for (object, address, block) in processRegistrations[process] ?? [] {
            var a = address
            AudioObjectRemovePropertyListenerBlock(object, &a, DispatchQueue.main, block)
        }
        processRegistrations[process] = nil
    }
}
