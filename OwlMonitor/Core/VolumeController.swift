import Foundation
import Observation
import CoreAudio
import AppKit

/// The volume control behind `owl-monitor volume`; every change is shown with the system's own volume overlay.
///
/// It looks at the DEFAULT OUTPUT device and decides, every time that changes, who owns the volume:
/// - the device has a hardware volume → the commands drive the system's real volume (nothing is intercepted);
/// - it has none (an HDMI monitor) → the software volume, if the user has switched it on and macOS has
///   granted the System Audio Recording permission;
/// - otherwise it is inactive and says why.
///
/// It never touches the audio unless it is sure it can give it back: the engine starts only with the
/// permission granted, proves audio is flowing before it counts as running, and every failure tears it all
/// down. It follows the default output, the device list, the sample rate, sleep and wake.
@MainActor
@Observable
final class VolumeController {
    typealias Mode = VolumeSnapshot.Mode

    private(set) var mode: Mode = .off
    private(set) var reason: String? = "starting"
    private(set) var device: AudioOutputDevice?
    /// When the user last changed the volume or mute.
    private(set) var lastChangeAt: Date?
    /// Bumped whenever the level changes, so views that read the volume redraw.
    private(set) var revision = 0


    @ObservationIgnored private unowned let app: AppState
    @ObservationIgnored private let engine = SoftwareVolumeEngine()
    @ObservationIgnored private let engineQueue = DispatchQueue(label: "owlmonitor.volume.engine")
    @ObservationIgnored private var chain: Task<Void, Never>?
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var systemListeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    @ObservationIgnored private var rateListener: (AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)?
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    /// Hardware volume to restore on unmute, for a device with a volume but no mute switch (mute = volume 0).
    @ObservationIgnored private var volumeBeforeMute: [String: Float] = [:]
    /// The macOS permission prompt is on screen.
    @ObservationIgnored private var promptShowing = false
    @ObservationIgnored private var started = false

    init(app: AppState) { self.app = app }

    // MARK: - Lifecycle

    /// Begin following the audio setup. Idempotent.
    func start() {
        guard !started else { return }
        started = true
        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices] {
            var address = AudioOutput.address(selector)
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor in self?.scheduleRefresh() }
            }
            let object = AudioObjectID(kAudioObjectSystemObject)
            if AudioObjectAddPropertyListenerBlock(object, &address, DispatchQueue.main, block) == noErr {
                systemListeners.append((object, address, block))
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append((workspace, workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.suspendForSleep() }
        }))
        observers.append((workspace, workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            // Give the audio hardware a moment to come back before rebuilding the tap.
            Task { @MainActor in self?.scheduleRefresh(after: .seconds(1.5)) }
        }))
        // The permission can be flipped in System Settings; pick it up when the user comes back.
        let center = NotificationCenter.default
        observers.append((center, center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.scheduleRefresh() }
        }))
        startWatchdog()
        Task { await refresh() }
    }

    /// Release everything (quit): destroying the tap hands the audio straight back to the output.
    func shutdown() {
        watchdog?.cancel()
        engine.stop()
    }

    // MARK: - Following the audio setup

    private func scheduleRefresh(after delay: Duration = .milliseconds(300)) {
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    /// Re-evaluate which output is the default and who owns its volume. Serialized: concurrent callers queue
    /// behind each other instead of racing the audio engine.
    func refresh() async {
        let previous = chain
        let work = Task { [weak self] in
            await previous?.value
            await self?.performRefresh()
        }
        chain = work
        await work.value
    }

    private func performRefresh() async {
        let output = AudioOutput.defaultOutput()
        device = output
        retargetRateListener(to: output?.id)

        guard let output else { await finish(.off, reason: "noOutput"); return }
        if output.hasVolume { await finish(.hardware, reason: nil); return }

        // No hardware volume: this is the case for the software volume.
        guard app.settings.volumeEnabled else { await finish(.off, reason: "disabled"); return }
        switch AudioCapture.status() {
        case nil: await finish(.off, reason: "permissionUnknown"); return
        case .denied?: await finish(.off, reason: "permissionDenied"); return
        case .undetermined?: await finish(.off, reason: promptShowing ? "permissionPrompt" : "permissionNeeded"); return
        case .granted?: break
        }

        if engine.isRunning, engine.outputUID == output.uid {
            engine.setGain(currentGain)
            await finish(.software, reason: nil)
            return
        }
        if let failure = await startEngine(on: output) {
            AppLog.shared.event("Volume: software volume could not start on \(output.name) — \(failure)")
            await finish(.off, reason: "failed: \(failure)")
            return
        }
        AppLog.shared.event("Volume: software volume on \(output.name)")
        await finish(.software, reason: nil)
    }

    /// Settle on `mode`, stopping the engine unless the mode is software.
    private func finish(_ newMode: Mode, reason newReason: String?) async {
        if newMode != .software, engine.isRunning { await stopEngine() }
        mode = newMode
        reason = newReason
        revision += 1
    }

    /// A volume COMMAND is consent to the software volume: on an output with no volume of its own, the first
    /// `up` / `down` / `set` / `mute` switches it on (and brings up macOS's permission prompt if it was never
    /// asked) instead of answering "disabled" and leaving the user wondering why nothing happened.
    private func enableOnCommand() async {
        guard mode == .off, reason == "disabled" else { return }
        app.settings.volumeEnabled = true
        app.persistSettings()
        if AudioCapture.status() == .undetermined { requestPermission() }
        await refresh()
    }

    private func startEngine(on output: AudioOutputDevice) async -> String? {
        let engine = engine, gain = currentGain
        return await withCheckedContinuation { continuation in
            engineQueue.async {
                do { try engine.start(outputUID: output.uid, gain: gain); continuation.resume(returning: nil) }
                catch { continuation.resume(returning: String(describing: error)) }
            }
        }
    }

    private func stopEngine() async {
        let engine = engine
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            engineQueue.async { engine.stop(); continuation.resume() }
        }
    }

    private func suspendForSleep() {
        // Drop the tap before the Mac sleeps so nothing is left muted across the sleep.
        guard engine.isRunning else { return }
        engine.stop()
        mode = .off
        reason = "sleeping"
    }

    /// A sample-rate change on the output invalidates the tap's format: rebuild. Follows the default device.
    private func retargetRateListener(to id: AudioObjectID?) {
        if let (object, address, block) = rateListener {
            var a = address
            AudioObjectRemovePropertyListenerBlock(object, &a, DispatchQueue.main, block)
            rateListener = nil
        }
        guard let id else { return }
        var address = AudioOutput.address(kAudioDevicePropertyNominalSampleRate)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in self?.restartEngineForFormatChange() }
        }
        if AudioObjectAddPropertyListenerBlock(id, &address, DispatchQueue.main, block) == noErr {
            rateListener = (id, address, block)
        }
    }

    private func restartEngineForFormatChange() {
        guard mode == .software else { return }
        Task {
            await stopEngine()
            scheduleRefresh(after: .milliseconds(200))
        }
    }

    /// If the engine is supposed to be running but its I/O callback stopped ticking (a device that went away
    /// without telling us), rebuild it — never leave the output muted with nothing playing.
    private func startWatchdog() {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            var last: UInt32 = 0
            var stalls = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard let self else { return }
                guard self.mode == .software else { stalls = 0; continue }
                let beat = self.engine.heartbeat
                stalls = (beat == last) ? stalls + 1 : 0
                last = beat
                if stalls >= 2 || !self.engine.isRunning {
                    stalls = 0
                    AppLog.shared.event("Volume: the audio engine stalled — restarting it")
                    await self.stopEngine()
                    await self.refresh()
                }
            }
        }
    }

    // MARK: - State

    private var currentGain: Float {
        app.settings.volumeMuted ? 0 : VolumeMath.gain(forPercent: app.settings.volumePercent)
    }

    /// The volume as it is right now: the device's real volume in hardware mode, the stored one otherwise.
    private func level() -> (percent: Int, muted: Bool) {
        if mode == .hardware, let d = device {
            let percent = AudioOutput.volume(of: d).map { Int(($0 * 100).rounded()) } ?? 0
            let muted = AudioOutput.isMuted(d) ?? (volumeBeforeMute[d.uid] != nil)
            return (percent, muted)
        }
        return (app.settings.volumePercent, app.settings.volumeMuted)
    }

    func snapshot() -> VolumeSnapshot {
        let l = level()
        return VolumeSnapshot(
            active: mode != .off, mode: mode, enabled: app.settings.volumeEnabled,
            percent: l.percent, muted: l.muted, device: device?.name,
            reason: mode == .off ? reason : nil,
            permission: AudioCapture.status()?.rawValue)
    }

    // MARK: - Commands (each returns the state AFTER the action)

    func status() async -> VolumeSnapshot { await refresh(); return snapshot() }

    func set(percent: Int) async -> VolumeSnapshot {
        await refresh()
        await enableOnCommand()
        write(percent: VolumeMath.clamp(percent), muted: percent > 0 ? false : nil)
        return snapshot()
    }

    /// One 1/16 step up or down. Up also unmutes (as the keyboard key does); down leaves mute alone.
    func step(up: Bool) async -> VolumeSnapshot {
        await refresh()
        await enableOnCommand()
        let now = level().percent
        write(percent: up ? VolumeMath.up(now) : VolumeMath.down(now), muted: up ? false : nil)
        return snapshot()
    }

    func setMuted(_ muted: Bool) async -> VolumeSnapshot {
        await refresh()
        await enableOnCommand()
        write(percent: nil, muted: muted)
        return snapshot()
    }

    /// Turn the software volume on or off. Turning it on may bring up macOS's permission prompt.
    func setEnabled(_ enabled: Bool) async -> VolumeSnapshot {
        app.settings.volumeEnabled = enabled
        app.persistSettings()
        if enabled, AudioCapture.status() == .undetermined { requestPermission() }
        await refresh()
        return snapshot()
    }

    /// Show macOS's prompt for System Audio Recording (only the first time; afterwards it just reports).
    func requestPermission() {
        guard !promptShowing else { return }
        promptShowing = true
        let asked = AudioCapture.request { [weak self] granted in
            Task { @MainActor in
                guard let self else { return }
                self.promptShowing = false
                AppLog.shared.event("Volume: System Audio Recording permission \(granted ? "granted" : "denied")")
                await self.refresh()
            }
        }
        if !asked { promptShowing = false }
    }

    /// Apply a new level and/or mute state to whichever control owns the volume right now. Does nothing when
    /// the control is inactive — a command never changes what you hear unless it can say what it changed.
    private func write(percent: Int?, muted: Bool?) {
        switch mode {
        case .off:
            // Waiting on the permission (or a failed start): keep the level the user asked for, so the engine
            // starts at it once it can. With the software volume off, a command changes nothing.
            guard app.settings.volumeEnabled, let r = reason, r.hasPrefix("permission") || r.hasPrefix("failed") else { return }
            if let percent { app.settings.volumePercent = percent }
            if let muted { app.settings.volumeMuted = muted }
            app.persistSettings()
            return
        case .hardware:
            guard let d = device else { return }
            if let percent {
                AudioOutput.setVolume(Float(percent) / 100, of: d)
                volumeBeforeMute[d.uid] = nil
            }
            if let muted {
                if d.hasMute {
                    AudioOutput.setMuted(muted, of: d)
                } else if muted, volumeBeforeMute[d.uid] == nil {
                    // No mute switch: mute is volume 0, remembered so unmute can bring it back.
                    volumeBeforeMute[d.uid] = AudioOutput.volume(of: d) ?? 0
                    AudioOutput.setVolume(0, of: d)
                } else if !muted, let before = volumeBeforeMute.removeValue(forKey: d.uid) {
                    AudioOutput.setVolume(before, of: d)
                }
            }
        case .software:
            if let percent { app.settings.volumePercent = percent }
            if let muted { app.settings.volumeMuted = muted }
            app.persistSettings()
            engine.setGain(currentGain)
        }
        lastChangeAt = Date()
        revision += 1
        let shown = level()
        NativeVolumeHUD.show(percent: shown.percent, muted: shown.muted)
    }
}
