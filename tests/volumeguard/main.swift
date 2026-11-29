import Foundation

// Tests the software volume's watchdog decisions (Core/VolumeEngineGuard.swift): when to pause, resume and
// rebuild the engine, and when the audio server's sleep assertion is the engine's fault.

var fail = 0
func chk(_ c: Bool, _ l: String, _ d: String = "") {
    print((c ? "PASS " : "FAIL ") + l + (d.isEmpty ? "" : " — " + d)); if !c { fail += 1 }
}

let t0 = Date(timeIntervalSince1970: 1_800_000_000)
typealias G = VolumeEngineGuard

/// A healthy, playing engine on device 84 with an app playing right now.
func tick(_ change: (inout G.Tick) -> Void = { _ in }) -> G.Tick {
    var t = G.Tick(now: t0, ioActive: true, othersPlaying: true, lastOthersPlaying: t0, stalledTicks: 0,
                   defaultOutputID: 84, builtOutputID: 84, outputRunning: true, screenLocked: false,
                   linkUnsettled: false, tapSilentSince: nil, silentTapRebuildDone: false)
    change(&t)
    return t
}
func isPause(_ a: G.Action) -> Bool { if case .pause = a { return true }; return false }
func isResume(_ a: G.Action) -> Bool { if case .resume = a { return true }; return false }
func isRebuild(_ a: G.Action) -> Bool { if case .rebuild = a { return true }; return false }

// 1) Playing and healthy → nothing to do.
chk(G.decide(tick()) == .none, "a healthy engine with an app playing is left alone")

// 2) Idle: pause only after the grace period — a pause between tracks must not toggle the engine.
chk(G.decide(tick { $0.othersPlaying = false; $0.now = t0.addingTimeInterval(10) }) == .none, "10 s of silence → still running")
chk(isPause(G.decide(tick { $0.othersPlaying = false; $0.now = t0.addingTimeInterval(G.idleGrace) })), "30 s with nothing playing → pause")
chk(isPause(G.decide(tick { $0.othersPlaying = false; $0.screenLocked = true; $0.now = t0.addingTimeInterval(1) })),
    "screen locked with nothing playing → pause at once, no grace")
chk(G.decide(tick { $0.screenLocked = true; $0.now = t0.addingTimeInterval(3600) }) == .none,
    "screen locked but music playing → keep running (stopping would blast it at full volume)")

// 3) Paused: the first sound resumes it; silence keeps it paused.
chk(isResume(G.decide(tick { $0.ioActive = false })), "paused + an app plays → resume")
chk(G.decide(tick { $0.ioActive = false; $0.othersPlaying = false; $0.now = t0.addingTimeInterval(9999) }) == .none,
    "paused + nothing plays → stay paused, however long")
chk(G.decide(tick { $0.ioActive = false; $0.stalledTicks = 9; $0.othersPlaying = false }) == .none,
    "a paused engine's still heartbeat is not a stall")

// 4) Self-repair.
chk(isRebuild(G.decide(tick { $0.defaultOutputID = 91 })), "the default output became another device → rebuild")
chk(isRebuild(G.decide(tick { $0.ioActive = false; $0.othersPlaying = false; $0.defaultOutputID = 91 })),
    "…even while paused (the tap would keep the new output muted)")
chk(G.decide(tick { $0.defaultOutputID = nil }) == .none, "no default output → leave it to the refresh")
chk(G.decide(tick { $0.stalledTicks = 1 }) == .none, "one still heartbeat → not yet")
chk(isRebuild(G.decide(tick { $0.stalledTicks = 2 })), "two still heartbeats while active → rebuild")
chk(isRebuild(G.decide(tick { $0.outputRunning = false })), "an app plays but the real device isn't running → rebuild")
chk(G.decide(tick { $0.outputRunning = false; $0.othersPlaying = false; $0.now = t0.addingTimeInterval(5) }) == .none,
    "device not running and nothing playing → nothing to repair")
chk(G.decide(tick { $0.tapSilentSince = t0; $0.now = t0.addingTimeInterval(10) }) == .none, "tap silent for 10 s → wait")
chk(isRebuild(G.decide(tick { $0.tapSilentSince = t0; $0.now = t0.addingTimeInterval(G.silentTapLimit) })),
    "apps play but the tap has delivered only silence for 20 s → rebuild")
chk(G.decide(tick { $0.tapSilentSince = t0; $0.silentTapRebuildDone = true; $0.now = t0.addingTimeInterval(600) }) == .none,
    "…but only once per stretch of playback (an app can genuinely play silence)")

// 4b) A display link that is down or coming up is never touched — the HDMI driver wedged when it was.
chk(isPause(G.decide(tick { $0.linkUnsettled = true })), "display asleep / link unsettled + music → pause the I/O anyway")
chk(G.decide(tick { $0.linkUnsettled = true; $0.ioActive = false }) == .none, "…and don't resume until it settles")
chk(G.decide(tick { $0.linkUnsettled = true; $0.ioActive = false; $0.defaultOutputID = 91 }) == .none,
    "…nor rebuild onto a device that just appeared")
chk(isPause(G.decide(tick { $0.linkUnsettled = true; $0.stalledTicks = 5 })), "a stall during link-down is a pause, not a rebuild")
chk(G.settleRemaining(transport: "bltn", displayAsleep: true, displayAwakeFor: 0, deviceSeenFor: 0) == 0,
    "built-in speakers never wait for the display")
chk(G.settleRemaining(transport: "hdmi", displayAsleep: true, displayAwakeFor: 999, deviceSeenFor: 999) == nil,
    "HDMI with the display asleep → wait for it to wake")
chk(G.settleRemaining(transport: "hdmi", displayAsleep: false, displayAwakeFor: 2, deviceSeenFor: 999) == 4,
    "HDMI 2 s after the display woke → 4 s more")
chk(G.settleRemaining(transport: "dprt", displayAsleep: false, displayAwakeFor: 999, deviceSeenFor: 1) == 4,
    "DisplayPort device re-created 1 s ago → 4 s more")
chk(G.settleRemaining(transport: "hdmi", displayAsleep: false, displayAwakeFor: 30, deviceSeenFor: 30) == 0,
    "HDMI settled → go")

// 5) Rebuild limit.
chk(G.mayRebuild(previous: [], now: t0), "first rebuild allowed")
chk(!G.mayRebuild(previous: [t0, t0.addingTimeInterval(10), t0.addingTimeInterval(20)], now: t0.addingTimeInterval(30)),
    "three rebuilds within 5 min → stop instead")
chk(G.mayRebuild(previous: [t0, t0.addingTimeInterval(10), t0.addingTimeInterval(20)], now: t0.addingTimeInterval(G.rebuildWindow + 30)),
    "old rebuilds age out of the window")

// 6) Sleep blame: only the audio server's assertion held for US, old, with nothing else playing.
let me: Int32 = 4242
func assertion(_ owner: String = "coreaudiod", for pid: Int32 = me, _ type: String = "PreventUserIdleSystemSleep", age: TimeInterval) -> G.Assertion {
    .init(ownerName: owner, onBehalfOf: pid, type: type, since: t0.addingTimeInterval(-age))
}
let quietFor = t0.addingTimeInterval(-G.sleepBlameAfter - 1)
chk(G.sleepBlame([assertion(age: 600)], myPID: me, now: t0, lastOthersPlaying: quietFor) != nil,
    "coreaudiod holds idle-sleep for us 10 min, nothing playing → blame the engine")
chk(G.sleepBlame([assertion("coreaudiod", for: me, "PreventUserIdleDisplaySleep", age: 600)], myPID: me, now: t0, lastOthersPlaying: quietFor) != nil,
    "…display-sleep too (an HDMI output)")
chk(G.sleepBlame([assertion(age: 600)], myPID: me, now: t0, lastOthersPlaying: t0.addingTimeInterval(-60)) == nil,
    "music played a minute ago → not our fault")
chk(G.sleepBlame([assertion(for: 771, age: 6000)], myPID: me, now: t0, lastOthersPlaying: quietFor) == nil,
    "held for another app (Safari's WebKit) → not ours")
chk(G.sleepBlame([assertion("powerd", age: 6000)], myPID: me, now: t0, lastOthersPlaying: quietFor) == nil,
    "not the audio server's → ignored")
chk(G.sleepBlame([assertion(age: 60)], myPID: me, now: t0, lastOthersPlaying: quietFor) == nil, "held only 1 min → too soon")
chk(G.sleepBlame([assertion("coreaudiod", for: me, "PreventSystemSleep", age: 6000)], myPID: me, now: t0, lastOthersPlaying: quietFor) == nil,
    "other assertion types are not idle-sleep blockers")
let older = assertion(age: 5000), newer = assertion(age: 900)
chk(G.sleepBlame([newer, older], myPID: me, now: t0, lastOthersPlaying: quietFor) == older, "reports the oldest one")

print(fail == 0 ? "ALL VOLUME GUARD TESTS PASSED" : "\(fail) VOLUME GUARD TEST(S) FAILED")
exit(Int32(fail))
