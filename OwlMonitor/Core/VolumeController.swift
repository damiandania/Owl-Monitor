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
    /// Consecutive failed engine starts, and the pending retry. A failure retries after a growing delay
    /// (`VolumeMath.retryDelay`), a few times; then it waits for the audio setup to change or for a command (`volume on` / `restart`).
    /// Retrying at once, as the first version did, hammered the audio server — each attempt mutes and un-mutes
    /// the output — and the aggregate device it creates triggered the very refresh that retried.
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var lastSignature = ""
    /// An engine start is under way (it can take a few seconds).
    @ObservationIgnored private var isStarting = false
    /// The last start found the output not playing, so the one under way is a re-check: keep reporting that reason
    /// rather than "starting" (a check on a dead output blocks for ~10 s, which would hide it most of the time).
    private var isReChecking: Bool { reason == "deviceNotPlaying" || reason == "audioServiceUnresponsive" }
    /// A call into the audio server never returned: the engine queue is stuck behind it. While this is set no new
    /// engine work is queued (it would only pile up and then run in a burst when the server wakes).
    @ObservationIgnored private var audioServiceWedged = false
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
                Task { @MainActor in self?.audioSetupChanged() }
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
            Task { @MainActor in
                self?.failures = 0
                self?.scheduleRefresh(after: .seconds(2))
            }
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
        retryTask?.cancel()
        engine.stop()
    }

    // MARK: - Following the audio setup

    /// A device appeared or went away, or the default output moved. Acts only if the audio setup really changed
    /// (the audio server also announces its own bookkeeping, and creating our private aggregate device is one of
    /// those), waits for the device to settle — an HDMI sink needs a moment after it is selected — and gives a
    /// failed engine a fresh set of retries.
    private func audioSetupChanged() {
        Task { [weak self] in
            let signature = await Task.detached { AudioOutput.outputsSignature() }.value
            guard let self, signature != self.lastSignature else { return }
            self.lastSignature = signature
            self.failures = 0
            self.scheduleRefresh(after: .seconds(1))
        }
    }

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

    /// Wait for `operation` at most `seconds`: a volume command must answer promptly even when an engine start
    /// is in flight behind it (which can take seconds, or longer while the audio server is busy).
    private func bounded(_ seconds: Double, _ operation: @escaping @MainActor () async -> Void) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var resumed = false
            Task { await operation(); if !resumed { resumed = true; continuation.resume() } }
            Task { try? await Task.sleep(for: .seconds(seconds)); if !resumed { resumed = true; continuation.resume() } }
        }
    }

    private func performRefresh() async {
        // The audio server can block these queries while devices are changing: never on the main thread.
        let (output, signature) = await Task.detached { (AudioOutput.defaultOutput(), AudioOutput.outputsSignature()) }.value
        lastSignature = signature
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
        isStarting = true
        let failure = await startEngine(on: output)
        isStarting = false
        if let failure {
            // A start cancelled in the middle (sleep, turned off) is not a failure worth retrying.
            guard failure != .cancelled else { await finish(.off, reason: "starting"); return }
            failures += 1
            AppLog.shared.event("Volume: software volume could not start on \(output.name) (attempt \(failures)) — \(failure.text)")
            await finish(.off, reason: failure.reason)
            scheduleRetry(silent: failure.isSilentToProbe)
            return
        }
        failures = 0
        retryTask?.cancel()
        AppLog.shared.event("Volume: software volume on \(output.name)")
        await finish(.software, reason: nil)
    }

    /// Why a start failed, in the words clients see.
    private enum StartFailure: Equatable {
        case cancelled
        /// The device never called back — nothing was tapped or muted.
        case deviceNotPlaying
        /// A Core Audio call never returned.
        case audioServiceUnresponsive
        case other(String)

        var reason: String {
            switch self {
            case .cancelled: "starting"
            case .deviceNotPlaying: "deviceNotPlaying"
            case .audioServiceUnresponsive: "audioServiceUnresponsive"
            case .other(let s): "failed: \(s)"
            }
        }
        var text: String {
            switch self {
            case .cancelled: "cancelled"
            case .deviceNotPlaying: "the output isn't playing audio"
            case .audioServiceUnresponsive: "the audio service isn't responding"
            case .other(let s): s
            }
        }
        /// These leave nothing muted, so checking again is free and can go on until the device recovers.
        var isSilentToProbe: Bool { self == .deviceNotPlaying || self == .audioServiceUnresponsive }
    }

    /// After a failed start: try again later. A device that merely isn't playing is re-checked silently, forever
    /// (nothing is muted by the check); other failures retry a few times with a growing delay.
    private func scheduleRetry(silent: Bool = false) {
        retryTask?.cancel()
        guard app.settings.volumeEnabled else { return }
        let delay: Double
        if silent { delay = VolumeMath.probeDelay(afterChecks: failures) }
        else if let d = VolumeMath.retryDelay(afterFailures: failures) { delay = d }
        else { return }
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    /// Tear the engine down and start it again right now, whatever it was doing and however many times it has
    /// failed. What `volume restart` — and `volume on` — do.
    func forceRestart() async {
        failures = 0
        retryTask?.cancel()
        await stopEngine()
        await refresh()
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

    /// Resumes a continuation exactly once, from whichever thread gets there first.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var fired = false
        func run(_ body: () -> Void) { lock.lock(); let first = !fired; fired = true; lock.unlock(); if first { body() } }
    }

    /// Start the engine on its queue, but never wait for it forever: if a Core Audio call doesn't return within
    /// `startTimeout` the audio service is wedged — report that and queue nothing further behind it.
    private func startEngine(on output: AudioOutputDevice) async -> StartFailure? {
        guard !audioServiceWedged else { return .audioServiceUnresponsive }
        let engine = engine, gain = currentGain, once = Once()
        return await withCheckedContinuation { (continuation: CheckedContinuation<StartFailure?, Never>) in
            engineQueue.async { [weak self] in
                let result: StartFailure?
                do { try engine.start(outputUID: output.uid, outputID: output.id, gain: gain); result = nil }
                catch let e as SoftwareVolumeEngine.Failure {
                    switch e {
                    case .cancelled: result = .cancelled
                    case .deviceNotPlaying: result = .deviceNotPlaying
                    default: result = .other(e.description)
                    }
                } catch { result = .other(String(describing: error)) }
                once.run { continuation.resume(returning: result) }
                // If we got here late, the queue was stuck and is free again: let it work, and look again.
                Task { @MainActor in
                    guard let self, self.audioServiceWedged else { return }
                    self.audioServiceWedged = false
                    self.scheduleRefresh(after: .seconds(1))
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.startTimeout) { [weak self] in
                once.run {
                    MainActor.assumeIsolated { self?.audioServiceWedged = true }
                    continuation.resume(returning: .audioServiceUnresponsive)
                }
            }
        }
    }
    private static let startTimeout: Double = 12

    /// Stop the engine on its queue, bounded: behind a stuck start the stop would never run, and must not hang
    /// whoever asked.
    private func stopEngine() async {
        guard !audioServiceWedged else { return }
        let engine = engine, once = Once()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            engineQueue.async { engine.stop(); once.run { continuation.resume() } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { once.run { continuation.resume() } }
        }
    }

    private func suspendForSleep() {
        // Drop the tap before the Mac sleeps so nothing is left muted across the sleep. Through the engine's own
        // queue, so it can't tear down a start that is half done on another thread.
        retryTask?.cancel()
        debounce?.cancel()
        guard mode == .software || isStarting || engine.isRunning else { return }
        mode = .off
        reason = "sleeping"
        Task { await stopEngine() }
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
            Task { @MainActor in self?.sampleRateMaybeChanged() }
        }
        if AudioObjectAddPropertyListenerBlock(id, &address, DispatchQueue.main, block) == noErr {
            rateListener = (id, address, block)
        }
    }

    /// The audio server announces the rate property whenever it is touched — including when our own aggregate device
    /// starts — so restarting on every announcement made the engine restart itself forever. Rebuild only when the
    /// output's rate really differs from the one the engine was built at.
    private func sampleRateMaybeChanged() {
        guard mode == .software, let id = device?.id else { return }
        Task { [weak self] in
            let now = await Task.detached { AudioOutput.nominalSampleRate(of: id) }.value
            guard let self, self.mode == .software, now > 0, abs(now - self.engine.sampleRate) > 1 else { return }
            AppLog.shared.event("Volume: the output's sample rate changed to \(Int(now)) Hz — rebuilding")
            await self.forceRestart()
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
                    await self.forceRestart()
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
            reason: mode == .off ? (isStarting && !isReChecking ? "starting" : reason) : nil,
            permission: AudioCapture.status()?.rawValue)
    }

    // MARK: - Commands (each returns the state AFTER the action)

    /// Bring the state up to date for a command — unless an engine start is already under way, which can take
    /// seconds: the command then answers at once with `reason: "starting"`.
    private func refreshForCommand() async {
        guard !isStarting else { return }
        await bounded(3) { await self.refresh() }
    }

    func status() async -> VolumeSnapshot { await refreshForCommand(); return snapshot() }

    /// `volume restart`: rebuild the engine now, ignoring any back-off.
    func restart() async -> VolumeSnapshot { await bounded(12) { await self.forceRestart() }; return snapshot() }

    func set(percent: Int) async -> VolumeSnapshot {
        await refreshForCommand()
        await bounded(8) { await self.enableOnCommand() }
        write(percent: VolumeMath.clamp(percent), muted: percent > 0 ? false : nil)
        return snapshot()
    }

    /// One 1/16 step up or down. Up also unmutes (as the keyboard key does); down leaves mute alone.
    func step(up: Bool) async -> VolumeSnapshot {
        await refreshForCommand()
        await bounded(8) { await self.enableOnCommand() }
        let now = level().percent
        write(percent: up ? VolumeMath.up(now) : VolumeMath.down(now), muted: up ? false : nil)
        return snapshot()
    }

    func setMuted(_ muted: Bool) async -> VolumeSnapshot {
        await refreshForCommand()
        await bounded(8) { await self.enableOnCommand() }
        write(percent: nil, muted: muted)
        return snapshot()
    }

    /// Turn the software volume on or off. Turning it on may bring up macOS's permission prompt.
    func setEnabled(_ enabled: Bool) async -> VolumeSnapshot {
        app.settings.volumeEnabled = enabled
        app.persistSettings()
        if enabled, AudioCapture.status() == .undetermined { requestPermission() }
        // Turning it on is also the way to ask a failed engine to try again, now.
        await bounded(12) { enabled ? await self.forceRestart() : await self.refresh() }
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
