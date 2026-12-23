import Foundation

// Headless tests for the pure notification policy: gating by settings, event classification, throttle.

var fail = 0
func check(_ cond: Bool, _ msg: String) {
    if cond { print("PASS \(msg)") } else { print("FAIL \(msg)"); fail = 1 }
}

// --- shouldNotify: master + per-category gating ---
var s = AppSettings()   // all notification flags default to true
check(NotificationPolicy.shouldNotify(.failures, s), "default: failures enabled")
check(NotificationPolicy.shouldNotify(.pressure, s), "default: pressure enabled")
s.notifyFailures = false
check(!NotificationPolicy.shouldNotify(.failures, s), "failures toggle gates failures")
check(NotificationPolicy.shouldNotify(.recovery, s), "other categories unaffected")
s.notificationsEnabled = false
check(!NotificationPolicy.shouldNotify(.recovery, s), "master off suppresses all (recovery)")
check(!NotificationPolicy.shouldNotify(.builds, s), "master off suppresses all (builds)")

// --- classify: event → (category, severity, action) ---
func cls(_ e: SupervisionEvent) -> (NotificationCategory, NotificationSeverity, NotificationAction) {
    NotificationPolicy.classify(e)
}
do { let (c, sev, a) = cls(.crashed(project: "x", code: 1))
     check(c == .failures && sev == .urgent && a == .restart, "crashed → failures/urgent/restart") }
do { let (c, sev, a) = cls(.failed(project: "x", reason: "boom"))
     check(c == .failures && sev == .urgent && a == .restart, "failed → failures/urgent/restart") }
do { let (c, sev, a) = cls(.oomRetry(project: "x", newHeapGB: 8))
     check(c == .failures && sev == .passive && a == .none, "oomRetry → failures/passive/none") }
do { let (c, sev, _) = cls(.hung(project: "x"))
     check(c == .failures && sev == .passive, "hung → failures/passive") }
do { let (c, _, _) = cls(.recycled(project: "x")); check(c == .recovery, "recycled → recovery") }
do { let (c, _, _) = cls(.recovered(project: "x")); check(c == .recovery, "recovered → recovery") }
do { let (c, sev, a) = cls(.buildFinished(project: "x", success: true))
     check(c == .builds && sev == .passive && a == .none, "build success → builds/passive/none") }
do { let (c, sev, a) = cls(.buildFinished(project: "x", success: false))
     check(c == .builds && sev == .urgent && a == .openLogs, "build failure → builds/urgent/openLogs") }

// --- make: title/body + carries the classification ---
let item = NotificationPolicy.make(from: .crashed(project: "Web", code: 9), projectID: nil)
check(item.title == "Dev server crashed" && item.body.contains("code 9"), "make: crashed title/body")
check(item.category == .failures && item.severity == .urgent && item.action == .restart, "make: carries classification")
let oom = NotificationPolicy.make(from: .oomRetry(project: "Api", newHeapGB: 6), projectID: nil)
check(oom.body.contains("6 GB"), "make: oomRetry mentions the new heap")

// --- machine-pressure factories ---
let pressure = NotificationPolicy.machineUnderPressure(reason: "swap full")
check(pressure.category == .pressure && pressure.severity == .urgent && pressure.action == .none
      && pressure.body == "swap full", "machineUnderPressure: urgent, no button, carries reason")
check(NotificationPolicy.machineUnderPressure(reason: "").body == "The machine is stuck.",
      "machineUnderPressure: empty reason → default body")
let cleared = NotificationPolicy.pressureCleared()
check(cleared.category == .pressure && cleared.severity == .passive, "pressureCleared → pressure/passive")
let orphan1 = NotificationPolicy.orphansClosed(count: 1, names: "node")
check(orphan1.title == "Closed orphaned dev process" && orphan1.severity == .passive
      && orphan1.action == .none, "orphansClosed(1): singular title, passive/none")
check(NotificationPolicy.orphansClosed(count: 2, names: "node, vite").title == "Closed orphaned dev processes",
      "orphansClosed(2): plural title")
let extBuild = NotificationPolicy.externalProcessDetected(name: "MiddleSpace · build", isBuild: true)
check(extBuild.category == .pressure && extBuild.severity == .passive && extBuild.action == .none
      && extBuild.title == "Unsupervised build detected", "externalProcessDetected(build): pressure/passive, build title")
check(NotificationPolicy.externalProcessDetected(name: "MiddleSpace :3000", isBuild: false).title
      == "Unsupervised dev server detected", "externalProcessDetected(server): server title")

// --- throttle ---
check(NotificationThrottle.defaultWindow == 15, "throttle default window is 15s")
let now = Date()
check(!NotificationThrottle.shouldSuppress(key: "k", now: now, last: nil, window: 15), "no prior → not suppressed")
check(NotificationThrottle.shouldSuppress(key: "k", now: now, last: now.addingTimeInterval(-5), window: 15), "5s ago within 15s → suppressed")
check(!NotificationThrottle.shouldSuppress(key: "k", now: now, last: now.addingTimeInterval(-20), window: 15), "20s ago → not suppressed")

// --- EventStore: persist history to JSONL, read back newest-first, rotate by size (C1) ---
MainActor.assumeIsolated {
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("dm-events-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }

    func ev(_ title: String, _ when: Date) -> PersistedEvent {
        PersistedEvent(id: UUID(), date: when, category: .failures, urgent: true,
                       title: title, body: "b", projectID: nil, projectName: "P")
    }
    let store = EventStore(directory: tmp)
    check(store.load().isEmpty, "events: empty before any append")
    let t0 = Date()
    store.append(ev("first", t0))
    store.append(ev("second", t0.addingTimeInterval(1)))
    let loaded = store.load()
    check(loaded.count == 2, "events: two events persisted")
    check(loaded.first?.title == "second", "events: newest-first ordering")
    check(loaded.first?.projectName == "P" && loaded.first?.category == .failures, "events: fields round-trip")

    // Cap: never more than `limit` events on disk; the oldest go first.
    let capDir = tmp.appendingPathComponent("cap", isDirectory: true)
    let small = EventStore(directory: capDir, limit: 5)
    for i in 0..<12 { small.append(ev("e\(i)", t0.addingTimeInterval(Double(i)))) }
    let kept = small.load()
    check(kept.count == 5, "events: capped at the limit (got \(kept.count))")
    check(kept.first?.title == "e11" && kept.last?.title == "e7", "events: the newest are kept, newest first")
    let fileLines = ((try? String(contentsOf: small.fileURL, encoding: .utf8)) ?? "").split(separator: "\n").count
    check(fileLines == 5, "events: the file itself holds only the limit (got \(fileLines))")
    check(EventStore(directory: capDir, limit: 5).load().count == 5, "events: a reopened store keeps the cap")

    // An old rolled events.jsonl.1 is folded in once and only the newest `limit` survive.
    let oldDir = tmp.appendingPathComponent("old", isDirectory: true)
    try? FileManager.default.createDirectory(at: oldDir, withIntermediateDirectories: true)
    let enc = JSONEncoder()
    func jsonl(_ range: Range<Int>) -> String {
        range.map { String(data: try! enc.encode(ev("o\($0)", t0.addingTimeInterval(Double($0)))), encoding: .utf8)! }
            .joined(separator: "\n") + "\n"
    }
    try? jsonl(0..<8).write(to: oldDir.appendingPathComponent("events.jsonl.1"), atomically: true, encoding: .utf8)
    try? jsonl(8..<11).write(to: oldDir.appendingPathComponent("events.jsonl"), atomically: true, encoding: .utf8)
    let folded = EventStore(directory: oldDir, limit: 6)
    check(!FileManager.default.fileExists(atPath: folded.fileURL.path + ".1"), "events: the old .1 file is gone")
    let foldedEvents = folded.load()
    check(foldedEvents.count == 6 && foldedEvents.first?.title == "o10" && foldedEvents.last?.title == "o5",
          "events: old + current folded, newest 6 kept (got \(foldedEvents.map(\.title)))")
}

// --- WebhookNotifier: URL validation + Slack/Discord-compatible payload (pure) ---
check(WebhookNotifier.isValid("https://hooks.slack.com/services/T/B/X"), "webhook: https URL valid")
check(WebhookNotifier.isValid("http://localhost:9000/hook"), "webhook: http URL valid")
check(!WebhookNotifier.isValid(""), "webhook: empty invalid")
check(!WebhookNotifier.isValid("not a url"), "webhook: junk invalid")
check(!WebhookNotifier.isValid("ftp://x/y"), "webhook: non-http scheme invalid")
check(!WebhookNotifier.isValid("https://"), "webhook: no host invalid")
do {
    let data = WebhookNotifier.payload(title: "Build failed", body: "MiddleSpace build failed.")
    let obj = try! JSONSerialization.jsonObject(with: data) as! [String: String]
    check(obj["text"] == "Build failed — MiddleSpace build failed.", "webhook: Slack `text` = title — body")
    check(obj["content"] == obj["text"], "webhook: Discord `content` matches `text`")
    let bare = WebhookNotifier.payload(title: "Swap 70% full", body: "")
    let bareObj = try! JSONSerialization.jsonObject(with: bare) as! [String: String]
    check(bareObj["text"] == "Swap 70% full", "webhook: empty body → just the title")
}

print(fail == 0 ? "ALL NOTIFICATIONS TESTS PASSED" : "SOME NOTIFICATIONS TESTS FAILED")
exit(Int32(fail))
