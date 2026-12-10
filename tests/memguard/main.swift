import Foundation

// Tests the pure memory-headroom logic: MemoryGuard.launchWarning + swapCrossing. Headless.

var fail = 0
func chk(_ c: Bool, _ l: String, _ d: String = "") {
    print((c ? "PASS " : "FAIL ") + l + (d.isEmpty ? "" : " — " + d)); if !c { fail += 1 }
}

let GB = 1_073_741_824.0

// --- launchWarning ---
// Plenty of free RAM, low swap → no warning.
chk(MemoryGuard.launchWarning(heapGB: 4, memUsed: 2 * GB, memTotal: 16 * GB, swapUsed: 0, swapTotal: 4 * GB) == nil,
    "launchWarning: ample headroom → nil")

// Heap bigger than free RAM → warns about the heap.
let tight = MemoryGuard.launchWarning(heapGB: 4, memUsed: 6 * GB, memTotal: 8 * GB, swapUsed: 0, swapTotal: 4 * GB)
chk(tight != nil && tight!.contains("heap"), "launchWarning: heap > free RAM warns", tight ?? "nil")

// High swap alone (heap fits) → warns about swap.
let swampy = MemoryGuard.launchWarning(heapGB: 1, memUsed: 2 * GB, memTotal: 8 * GB, swapUsed: 3.5 * GB, swapTotal: 4 * GB)
chk(swampy != nil && swampy!.contains("swap"), "launchWarning: high swap warns", swampy ?? "nil")

// Both problems → mentions both.
let both = MemoryGuard.launchWarning(heapGB: 8, memUsed: 6 * GB, memTotal: 8 * GB, swapUsed: 3 * GB, swapTotal: 4 * GB)
chk(both != nil && both!.contains("heap") && both!.contains("swap"), "launchWarning: both reasons listed", both ?? "nil")

// No swap device (swapTotal 0) must not divide-by-zero; heap fits → nil.
chk(MemoryGuard.launchWarning(heapGB: 2, memUsed: 2 * GB, memTotal: 8 * GB, swapUsed: 0, swapTotal: 0) == nil,
    "launchWarning: swapTotal=0 guarded")

// --- swapCrossing (edge trigger + hysteresis) ---
var r = MemoryGuard.swapCrossing(swapPercent: 40, wasWarned: false)
chk(r == (false, false), "swap: below threshold, not warned → stays quiet", "\(r)")
r = MemoryGuard.swapCrossing(swapPercent: 65, wasWarned: false)
chk(r == (true, true), "swap: crossing above threshold → warn once", "\(r)")
r = MemoryGuard.swapCrossing(swapPercent: 70, wasWarned: true)
chk(r == (false, true), "swap: still high, already warned → no repeat", "\(r)")
r = MemoryGuard.swapCrossing(swapPercent: 55, wasWarned: true)
chk(r == (false, true), "swap: dipped but within hysteresis → stay armed", "\(r)")
r = MemoryGuard.swapCrossing(swapPercent: 45, wasWarned: true)
chk(r == (false, false), "swap: dropped below threshold-hysteresis → re-arm", "\(r)")

// --- heap budget (shared RAM between servers) ---
chk(MemoryGuard.reservedGB(systemGB: 8) == 3 && MemoryGuard.reservedGB(systemGB: 16) == 4
    && MemoryGuard.reservedGB(systemGB: 64) == 16, "budget: macOS reserve 3 GB on 8 GB, a quarter above")
func budget(_ learned: Int, floor: Int = 2, ram: Int = 8, others: Int) -> Int {
    MemoryGuard.budgetedHeapGB(learnedGB: learned, floorGB: floor, systemGB: ram, otherServers: others)
}
chk(budget(4, others: 0) == 4, "budget: alone on 8 GB keeps the learned 4 GB", "\(budget(4, others: 0))")
chk(budget(4, others: 1) == 3, "budget: 2 servers on 8 GB → 3 GB each", "\(budget(4, others: 1))")
chk(budget(4, others: 2) == 2, "budget: 3 servers on 8 GB → 2 GB each", "\(budget(4, others: 2))")
chk(budget(4, others: 6) == 2, "budget: never below the floor", "\(budget(4, others: 6))")
chk(budget(4, floor: 4, others: 2) == 4, "budget: a proven floor (past OOM) is respected", "\(budget(4, floor: 4, others: 2))")
chk(budget(6, floor: 6, others: 1) == 6, "budget: an escalated project keeps its level", "\(budget(6, floor: 6, others: 1))")
chk(budget(2, others: 0) == 2, "budget: never RAISES a small learned heap", "\(budget(2, others: 0))")
chk(budget(8, ram: 32, others: 1) == 8, "budget: roomy Mac — 32 GB, 2 servers keep 8 GB", "\(budget(8, ram: 32, others: 1))")
chk(budget(8, ram: 16, others: 2) == 4, "budget: 16 GB, 3 servers → 4 GB each", "\(budget(8, ram: 16, others: 2))")
chk(budget(4, others: -3) == 4, "budget: a bogus negative count is treated as none")

// --- idle ---
let t0 = Date(timeIntervalSince1970: 1_000_000)
chk(!MemoryGuard.isIdle(lastActivity: t0, now: t0.addingTimeInterval(29 * 60), minutes: 30), "idle: 29 of 30 min → not yet")
chk(MemoryGuard.isIdle(lastActivity: t0, now: t0.addingTimeInterval(30 * 60), minutes: 30), "idle: 30 of 30 min → idle")
chk(!MemoryGuard.isIdle(lastActivity: t0, now: t0.addingTimeInterval(999_999), minutes: 0), "idle: 0 minutes = never")

// --- the server's echo of our own health probe is not activity ---
let rootProbe = MemoryGuard.probeEchoPattern(path: "/")
for line in ["15:29:34 [vite] 13:29:34 [200] / 14ms", "[304] /", "GET / 200 in 25ms", "HEAD / 200 - - 3 ms",
             "GET / 404 12.345 ms - 9"] {
    chk(MemoryGuard.isProbeEcho(line, pattern: rootProbe), "probe echo: \(line)")
}
for line in ["[200] /about 5ms", "GET /api/users 200 in 9ms", "✔ Vite server hmr 4 files in 0.9ms",
             "Local: http://localhost:3000/", "POST / 200 in 3ms", ""] {
    chk(!MemoryGuard.isProbeEcho(line, pattern: rootProbe), "not a probe echo: \(line.debugDescription)")
}
let apiProbe = MemoryGuard.probeEchoPattern(path: "/api/health")
chk(MemoryGuard.isProbeEcho("GET /api/health 200 in 2ms", pattern: apiProbe)
    && !MemoryGuard.isProbeEcho("GET /api/healthcheck 200 in 2ms", pattern: apiProbe)
    && !MemoryGuard.isProbeEcho("[200] / 3ms", pattern: apiProbe), "probe echo: custom health path, exact")
chk(!MemoryGuard.isProbeEcho("[200] / 3ms", pattern: nil), "probe echo: no pattern → never")


// --- volume math (software volume / `owl-monitor volume`) ---
chk(VolumeMath.grid == [0, 6, 13, 19, 25, 31, 38, 44, 50, 56, 63, 69, 75, 81, 88, 94, 100], "volume: the 1/16 grid", "\(VolumeMath.grid)")
chk(VolumeMath.up(50) == 56 && VolumeMath.down(50) == 44, "volume: one step either side of 50")
chk(VolumeMath.up(56) == 63 && VolumeMath.up(63) == 69, "volume: repeated up walks the grid, never stalls on a rounded value")
chk(VolumeMath.up(53) == 56 && VolumeMath.down(53) == 50, "volume: from between two steps, the next grid value in that direction")
chk(VolumeMath.up(100) == 100 && VolumeMath.down(0) == 0, "volume: stops at the ends")
chk(VolumeMath.up(-20) == 6 && VolumeMath.down(500) == 94, "volume: out-of-range input is clamped first")
var walk = 0, climbed: [Int] = []
while walk < 100 { walk = VolumeMath.up(walk); climbed.append(walk) }
chk(climbed.count == 16, "volume: 16 presses from silence to full", "\(climbed.count)")
var back = 100, fell = 0
while back > 0 { back = VolumeMath.down(back); fell += 1 }
chk(fell == 16, "volume: 16 presses from full to silence", "\(fell)")
chk(VolumeMath.gain(forPercent: 0) == 0 && VolumeMath.gain(forPercent: 100) == 1, "volume: 0 is silent and 100 is unity")
chk(abs(VolumeMath.gain(forPercent: 50) - 0.25) < 1e-6, "volume: 50 % is a quarter of the amplitude (square law)")
chk((0..<100).allSatisfy { VolumeMath.gain(forPercent: $0) < VolumeMath.gain(forPercent: $0 + 1) }, "volume: the gain rises strictly with the percent")
chk(VolumeMath.gain(forPercent: 150) == 1 && VolumeMath.gain(forPercent: -5) == 0, "volume: gain is clamped")
chk(VolumeMath.parsePercent("70") == 70 && VolumeMath.parsePercent(" 0 ") == 0 && VolumeMath.parsePercent("100") == 100, "volume: parses 0…100")
chk(VolumeMath.parsePercent("101") == nil && VolumeMath.parsePercent("-1") == nil && VolumeMath.parsePercent("loud") == nil && VolumeMath.parsePercent("") == nil, "volume: rejects anything else")
chk(VolumeMath.defaultPercent < 100 && VolumeMath.defaultPercent > 0, "volume: the first-run volume is neither silent nor full scale")


// --- retrying a failed software-volume start ---
chk(VolumeMath.retryDelay(afterFailures: 0) == nil, "retry: no failure yet → no retry")
chk((1...6).map { VolumeMath.retryDelay(afterFailures: $0) } == [2, 4, 8, 15, 30, 30], "retry: 2, 4, 8, 15, 30, 30 seconds")
chk(VolumeMath.retryDelay(afterFailures: 7) == nil && VolumeMath.retryDelay(afterFailures: 500) == nil, "retry: gives up after six, until the audio setup changes or the user asks")
chk(zip((1...5).map { VolumeMath.retryDelay(afterFailures: $0)! }, (2...6).map { VolumeMath.retryDelay(afterFailures: $0)! }).allSatisfy { $0 <= $1 }, "retry: the delay never shrinks")
chk(VolumeMath.retryDelay(afterFailures: 1)! >= 2, "retry: never immediate (an instant retry loop is what hammered the audio server)")
chk((1...5).map { VolumeMath.probeDelay(afterChecks: $0) } == [5, 10, 20, 30, 30], "probe: 5, 10, 20, then every 30 seconds")
chk(VolumeMath.probeDelay(afterChecks: 0) == 30 && VolumeMath.probeDelay(afterChecks: 100000) == 30, "probe: never ends, never tighter than 30 s once settled")

// --- the native overlay's blocks: 16, filled like the system's ---
chk(NativeVolumeHUD.filledBlocks(forPercent: 0) == 0 && NativeVolumeHUD.filledBlocks(forPercent: 100) == 16, "overlay: 0 and 100 → empty and full")
chk(NativeVolumeHUD.filledBlocks(forPercent: 50) == 8 && NativeVolumeHUD.filledBlocks(forPercent: 69) == 11, "overlay: 50 % → 8 blocks, 69 % → 11")
chk(NativeVolumeHUD.filledBlocks(forPercent: 3) == 0 && NativeVolumeHUD.filledBlocks(forPercent: 4) == 1, "overlay: rounds to the nearest block")
chk(VolumeMath.grid.map(NativeVolumeHUD.filledBlocks(forPercent:)) == Array(0...16), "overlay: each 1/16 step fills exactly one more block")
chk(NativeVolumeHUD.filledBlocks(forPercent: 500) == 16 && NativeVolumeHUD.filledBlocks(forPercent: -9) == 0, "overlay: out-of-range is clamped")

// --- VolumeSnapshot: the JSON an external client reads from `owl-monitor volume --json` ---
func vjson(_ s: VolumeSnapshot) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(s.json.utf8))) as? [String: Any] ?? [:] }
// Build beside running servers: pause the others only when RAM is short (always on a small Mac).
let GiB = 1_073_741_824.0
chk(MemoryGuard.shouldPauseServersForBuild(systemGB: 8, buildHeapGB: 4, memUsed: 2 * GiB, memTotal: 8 * GiB, memoryLevel: 1),
    "8 GB Mac: a build always pauses the other servers (the SIGKILL lesson)")
chk(!MemoryGuard.shouldPauseServersForBuild(systemGB: 24, buildHeapGB: 4, memUsed: 8 * GiB, memTotal: 24 * GiB, memoryLevel: 1),
    "24 GB Mac, 16 GB free, 4 GB build: the servers keep running")
chk(MemoryGuard.shouldPauseServersForBuild(systemGB: 24, buildHeapGB: 4, memUsed: 19 * GiB, memTotal: 24 * GiB, memoryLevel: 1),
    "24 GB Mac with 5 GB free < 4 GB heap + 2 GB headroom: pause")
chk(MemoryGuard.shouldPauseServersForBuild(systemGB: 24, buildHeapGB: 4, memUsed: 6 * GiB, memTotal: 24 * GiB, memoryLevel: 2),
    "kernel memory warning: pause whatever the free count says")
chk(MemoryGuard.shouldPauseServersForBuild(systemGB: 24, buildHeapGB: 16, memUsed: 8 * GiB, memTotal: 24 * GiB, memoryLevel: 1),
    "a 16 GB build heap needs 18 GB free: pause")
chk(!MemoryGuard.shouldPauseServersForBuild(systemGB: 16, buildHeapGB: 4, memUsed: 4 * GiB, memTotal: 16 * GiB, memoryLevel: 0),
    "16 GB Mac with room and the kernel level unreadable: run beside them")

let soft = VolumeSnapshot(active: true, mode: .software, enabled: true, percent: 56, muted: false, device: "MAG274Q QD E2", reason: nil, permission: "granted")
let sj = vjson(soft)
chk(sj["active"] as? Bool == true && sj["percent"] as? Int == 56 && sj["muted"] as? Bool == false && sj["device"] as? String == "MAG274Q QD E2",
    "volume json: active / percent / muted / device")
chk(sj["mode"] as? String == "software" && sj["enabled"] as? Bool == true && sj["permission"] as? String == "granted", "volume json: mode / enabled / permission")
chk(sj["reason"] is NSNull, "volume json: no reason while active")
let idle = VolumeSnapshot(active: false, mode: .off, enabled: false, percent: 50, muted: false, device: "MAG274Q QD E2", reason: "disabled", permission: "undetermined")
let ij = vjson(idle)
chk(ij["active"] as? Bool == false && ij["reason"] as? String == "disabled" && ij["mode"] as? String == "off", "volume json: inactive carries the reason")
let hw = VolumeSnapshot(active: true, mode: .hardware, enabled: false, percent: 31, muted: true, device: "G432 Gaming Headset", reason: nil, permission: nil)
chk(vjson(hw)["permission"] is NSNull && vjson(hw)["mode"] as? String == "hardware" && vjson(hw)["muted"] as? Bool == true, "volume json: hardware mode needs no permission")
chk(VolumeSnapshot(active: false, mode: .off, enabled: false, percent: 0, muted: false, device: nil, reason: "noOutput", permission: nil).json.contains("\"device\" : null"),
    "volume json: no device → null")
chk(soft.text == "Volume 56% — software, MAG274Q QD E2", "volume text: active", soft.text)
chk(hw.text == "Volume muted (31%) — hardware, G432 Gaming Headset", "volume text: muted", hw.text)
chk(idle.text.contains("owl-monitor volume on"), "volume text: says how to turn it on", idle.text)
let softIdle = VolumeSnapshot(active: true, mode: .software, enabled: true, percent: 56, muted: false, device: "MAG274Q QD E2", reason: nil, permission: "granted", engine: "idle")
chk(softIdle.json.contains("\"engine\" : \"idle\"") && softIdle.text.contains("engine idle"),
    "volume JSON/text report a paused engine as idle")
chk(hw.json.contains("\"engine\" : null"), "volume JSON: engine is null outside software mode")
let denied = VolumeSnapshot(active: false, mode: .off, enabled: true, percent: 50, muted: false, device: nil, reason: "permissionDenied", permission: "denied")
chk(denied.text.contains("System Audio Recording"), "volume text: says where to allow it", denied.text)

// --- the persisted settings ---
let decoder = JSONDecoder()
if let fresh = try? decoder.decode(AppSettings.self, from: Data("{}".utf8)) {
    chk(!fresh.volumeEnabled && fresh.volumePercent == VolumeMath.defaultPercent && !fresh.volumeMuted, "volume settings: a fresh install is off, at the default level, unmuted")
}
if let old = try? decoder.decode(AppSettings.self, from: Data(#"{"volumePercent": 999}"#.utf8)) {
    chk(old.volumePercent == 100, "volume settings: an out-of-range saved level is clamped")
}
if let negative = try? decoder.decode(AppSettings.self, from: Data(#"{"volumePercent": -4}"#.utf8)) {
    chk(negative.volumePercent == 0, "volume settings: a negative level is clamped")
}
let kept = AppSettings(volumeEnabled: true, volumePercent: 31, volumeMuted: true)
if let data = try? JSONEncoder().encode(kept), let back = try? decoder.decode(AppSettings.self, from: data) {
    chk(back.volumeEnabled && back.volumePercent == 31 && back.volumeMuted, "volume settings: round-trip")
} else { chk(false, "volume settings: round-trip") }

print(fail == 0 ? "ALL MEMGUARD TESTS PASSED" : "\(fail) MEMGUARD TEST(S) FAILED")
exit(Int32(fail))
