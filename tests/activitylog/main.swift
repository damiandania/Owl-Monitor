import Foundation

// Owl Monitor's own activity log: the record format the app writes and `owl-monitor activity` reads,
// the 1000-record cap, the errors file, and the project filter. Headless; writes only to a temp dir.

var fail = 0
func chk(_ c: Bool, _ l: String, _ d: String = "") {
    print((c ? "PASS " : "FAIL ") + l + (d.isEmpty ? "" : " — " + d)); if !c { fail += 1 }
}

// --- one record survives a write and a read, milliseconds included ---
let when = Date(timeIntervalSince1970: 1_798_000_000.123)
let rec = ActivityRecord(date: when, level: .warning, message: "Stopped the dev server",
                         project: "Control Center", path: "/Users/d/Dev/Control Center",
                         cause: "the build of Portfolio paused it for RAM")
let line = ActivityLog.line(for: rec) ?? ""
chk(!line.contains("\n"), "a record is one line")
chk(line.contains("\"level\":\"warning\"") && line.contains("Control Center"), "the line is readable JSON", line)
let back = ActivityLog.records(in: line + "\n")
let sameText = back.count == 1 && back[0].message == rec.message && back[0].cause == rec.cause
let drift: TimeInterval = back.first.map { abs($0.date.timeIntervalSince(when)) } ?? 1
chk(sameText && drift < 0.002, "it reads back the same, to the millisecond", "drift \(drift)")

// --- a broken or half-written line is skipped, the rest is kept ---
let mixed = line + "\n{not json\n" + line + "\n{\"date\":\"x\""
chk(ActivityLog.records(in: mixed).count == 2, "bad lines are skipped")

// --- printed line: time, level, project, message, cause ---
let printed = ActivityLog.text(rec)
chk(printed.contains("warning") && printed.contains("Control Center · Stopped the dev server")
    && printed.hasSuffix("— cause: the build of Portfolio paused it for RAM"), "the printed line has it all", printed)
chk(ActivityLog.clock(when).count == 8 && ActivityLog.stamp(when).count == 19, "clock and stamp have fixed widths",
    ActivityLog.stamp(when))

// --- the project filter: its folder or a folder inside it, never a sibling with a longer name ---
chk(rec.concerns(folder: "/Users/d/Dev/Control Center"), "filter: the project's own folder")
chk(rec.concerns(folder: "/Users/d/Dev/Control Center/.claude/worktrees/x"), "filter: a folder inside it")
chk(!rec.concerns(folder: "/Users/d/Dev/Control Center 2"), "filter: not a sibling whose name starts the same")
chk(!ActivityRecord(level: .info, message: "Owl Monitor started").concerns(folder: "/"), "filter: an app-wide record has no project")

// --- newest(…) keeps order ---
chk(ActivityLog.newest([1, 2, 3, 4], count: 2) == [3, 4] && ActivityLog.newest([1], count: 5) == [1], "newest keeps the last ones in order")

// --- the writer: at most `limit` records per file, errors also in their own file ---
let dir = FileManager.default.temporaryDirectory.appendingPathComponent("owl-activity-\(getpid())", isDirectory: true)
try? FileManager.default.removeItem(at: dir)
let writer = ActivityLogWriter(directory: dir, limit: 5)
for i in 1...12 {
    writer.append(ActivityRecord(level: i % 4 == 0 ? .error : .info, message: "record \(i)"))
}
writer.flush()
let all = ActivityLog.read(writer.activityURL)
chk(all.map(\.message) == (8...12).map { "record \($0)" }, "activity file: only the newest 5, oldest first",
    all.map(\.message).joined(separator: ", "))
let errors = ActivityLog.read(writer.errorsURL)
chk(errors.map(\.message) == ["record 4", "record 8", "record 12"], "errors file: every error, apart from the rest",
    errors.map(\.message).joined(separator: ", "))
// A new writer over the same files (the app relaunched) counts what is there and keeps the cap.
let again = ActivityLogWriter(directory: dir, limit: 5)
again.append(ActivityRecord(level: .info, message: "record 13"))
again.flush()
let reopened = ActivityLog.read(again.activityURL)
chk(reopened.count == 5 && reopened.last?.message == "record 13" && reopened.first?.message == "record 9",
    "after a relaunch the cap still holds", reopened.map(\.message).joined(separator: ", "))
try? FileManager.default.removeItem(at: dir)

// --- outside the app bundle AppLog keeps records in memory only (tests never touch the real log) ---
MainActor.assumeIsolated {
    let before = (try? String(contentsOf: ActivityLog.activityURL, encoding: .utf8))?.count ?? -1
    AppLog.shared.error("test-only record that must not be saved")
    AppLog.shared.flush()
    let after = (try? String(contentsOf: ActivityLog.activityURL, encoding: .utf8))?.count ?? -1
    chk(before == after, "a test binary never writes the user's activity log")
    chk(AppLog.shared.entries.last?.contains("[error] test-only record") == true, "…but the record is in memory",
        AppLog.shared.entries.last ?? "")
}

print(fail == 0 ? "ALL ACTIVITY LOG TESTS PASSED" : "\(fail) ACTIVITY LOG TEST(S) FAILED")
exit(Int32(fail))
