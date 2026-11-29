import Foundation

/// The decisions behind the software volume's watchdogs, pure so they are unit-tested without audio hardware.
///
/// Two problems they exist for, both seen on an HDMI monitor:
/// - **The Mac never slept.** A running engine is an I/O client of the output, so the audio server holds
///   `PreventUserIdleSystemSleep` (and, on an HDMI display, `PreventUserIdleDisplaySleep`) on its behalf for as
///   long as it runs — even in total silence. The engine must pause when nothing else is playing.
/// - **Nothing played after switching outputs.** The tap mutes the originals; an engine that is stuck, or still
///   wired to a device that was re-created, leaves the Mac silent. It must be rebuilt, or torn down.
/// - **The HDMI audio driver wedged until a reboot.** Audio I/O open on an HDMI / DisplayPort output while the
///   display link went down and came back (a wake from hibernation, a display wake, a replug) left the Mac's
///   display-audio driver (`DCPAVAudioDriver`) failing every start. No I/O may run on such an output while its
///   display is asleep or before its link has settled.
enum VolumeEngineGuard {
    /// Nothing else has played on the output for this long → pause the engine's I/O.
    static let idleGrace: TimeInterval = 30
    /// Apps run output but the tap has delivered pure digital silence for this long → rebuild once.
    static let silentTapLimit: TimeInterval = 20
    /// A sleep assertion the audio server holds for US, with nothing else playing, older than this → our fault.
    static let sleepBlameAfter: TimeInterval = 300
    /// Watchdog rebuilds allowed within `rebuildWindow` before the engine is stopped as unstable.
    static let maxRebuilds = 3
    static let rebuildWindow: TimeInterval = 300
    /// An HDMI / DisplayPort output is touched only once its display has been awake this long…
    static let displaySettle: TimeInterval = 6
    /// …and the device (its object id) has existed this long — a replug or a link retrain re-creates it.
    static let deviceSettle: TimeInterval = 5

    /// Core Audio transport types (four-character codes) whose audio travels over a display link.
    static let displayLinkTransports: Set<String> = ["hdmi", "dprt"]

    /// How long to wait before opening I/O on an output: 0 = now; nil = not until the display wakes.
    /// Outputs that aren't display links never wait.
    static func settleRemaining(transport: String, displayAsleep: Bool,
                                displayAwakeFor: TimeInterval, deviceSeenFor: TimeInterval) -> TimeInterval? {
        guard displayLinkTransports.contains(transport) else { return 0 }
        guard !displayAsleep else { return nil }
        return max(0, displaySettle - displayAwakeFor, deviceSettle - deviceSeenFor)
    }

    /// What one watchdog tick sees.
    struct Tick: Equatable {
        var now: Date
        /// The engine's I/O callback is running (not paused).
        var ioActive: Bool
        /// Another process is running output on the engine's device right now.
        var othersPlaying: Bool
        /// Last time another process was seen playing (or the engine started / resumed).
        var lastOthersPlaying: Date
        /// Consecutive ticks, while the I/O is active, in which the heartbeat did not move.
        var stalledTicks: Int
        /// The current default output's device id, nil if none.
        var defaultOutputID: UInt32?
        /// The device id the engine was built on.
        var builtOutputID: UInt32
        /// The real output device is running I/O for someone (our aggregate drives it while active).
        var outputRunning: Bool
        /// The screen is locked (the display may still be on, and music may be meant to keep playing).
        var screenLocked: Bool
        /// The output is a display link (HDMI / DisplayPort) whose display is asleep or hasn't settled
        /// since it woke, or whose device was just re-created: no I/O may run on it.
        var linkUnsettled: Bool
        /// Since when the tap has delivered only digital silence while others play; nil if it has had sound.
        var tapSilentSince: Date?
        /// The silent-tap rebuild already ran during this stretch of playback.
        var silentTapRebuildDone: Bool
    }

    enum Action: Equatable {
        case none
        case pause(String)
        case resume(String)
        case rebuild(String)
    }

    static func decide(_ t: Tick) -> Action {
        // Never hold I/O on a display link that is down or coming up — not even to repair or resume.
        if t.linkUnsettled {
            return t.ioActive ? .pause("the display is asleep or its link hasn't settled — no audio I/O on it") : .none
        }
        if let current = t.defaultOutputID, current != t.builtOutputID {
            return .rebuild("the default output is device \(current), the engine is still on \(t.builtOutputID)")
        }
        guard t.ioActive else {
            return t.othersPlaying ? .resume("an app started playing") : .none
        }
        if t.stalledTicks >= 2 { return .rebuild("the I/O callback stopped ticking") }
        if t.othersPlaying, !t.outputRunning { return .rebuild("the output device isn't running — our audio goes nowhere") }
        if t.othersPlaying, !t.silentTapRebuildDone, let since = t.tapSilentSince,
           t.now.timeIntervalSince(since) >= silentTapLimit {
            return .rebuild("apps are playing but the tap has delivered only silence for \(Int(t.now.timeIntervalSince(since))) s")
        }
        if !t.othersPlaying {
            if t.screenLocked { return .pause("the screen is locked and nothing is playing") }
            let idle = t.now.timeIntervalSince(t.lastOthersPlaying)
            if idle >= idleGrace { return .pause("nothing has played for \(Int(idle)) s") }
        }
        return .none
    }

    /// A power assertion as the system reports it (`IOPMCopyAssertionsByProcess`).
    struct Assertion: Equatable {
        var ownerName: String
        var onBehalfOf: Int32
        var type: String
        var since: Date
    }

    static let sleepAssertionTypes: Set<String> = ["PreventUserIdleSystemSleep", "PreventUserIdleDisplaySleep", "NoIdleSleepAssertion"]

    /// The audio server's oldest sleep assertion held on behalf of `myPID` for longer than `sleepBlameAfter`,
    /// when nothing else has played for at least that long — i.e. the engine alone is keeping the Mac awake.
    static func sleepBlame(_ assertions: [Assertion], myPID: Int32, now: Date, lastOthersPlaying: Date) -> Assertion? {
        guard now.timeIntervalSince(lastOthersPlaying) >= sleepBlameAfter else { return nil }
        return assertions
            .filter { $0.ownerName == "coreaudiod" && $0.onBehalfOf == myPID && sleepAssertionTypes.contains($0.type) }
            .filter { now.timeIntervalSince($0.since) >= sleepBlameAfter }
            .min { $0.since < $1.since }
    }

    /// Whether a watchdog rebuild is still allowed, given the times of the previous ones.
    static func mayRebuild(previous: [Date], now: Date) -> Bool {
        previous.filter { now.timeIntervalSince($0) < rebuildWindow }.count < maxRebuilds
    }
}
