import Foundation
import Observation

/// Owl Monitor's OWN activity log (not the supervised servers' output): what the app did, when and why,
/// and the errors it hit. Kept in memory for the Doctor's Live Scan, and saved to disk (see
/// `ActivityLog`), the last 1000 records per file, for `owl-monitor activity` / `owl-monitor errors`.
@MainActor
@Observable
final class AppLog {
    static let shared = AppLog()
    /// The recent records as lines ("10:14:05 [error] …"), for the Live Scan backlog.
    private(set) var entries: [String] = []
    private let maxEntries = 500
    /// nil outside the app bundle: the test binaries compile this file and must not write into the
    /// user's real activity log.
    @ObservationIgnored private let writer: ActivityLogWriter? =
        Bundle.main.bundlePath.hasSuffix(".app") ? ActivityLogWriter() : nil

    private init() {
        event("Owl Monitor started")
    }

    /// Something the app did or saw.
    func event(_ message: String, project: (any ActivitySubject)? = nil, cause: String? = nil) {
        record(.info, message, project: project, cause: cause)
    }

    /// Something that went wrong but was handled (an auto-restart, a fallback, a retry).
    func warning(_ message: String, project: (any ActivitySubject)? = nil, cause: String? = nil) {
        record(.warning, message, project: project, cause: cause)
    }

    /// Detail worth seeing in the Live Scan but not worth one of the 1000 saved records (the volume
    /// engine pausing for silence, a routine check): kept in memory only.
    func trace(_ message: String) {
        entries.append("\(ActivityLog.clock(Date())) \(message)")
        if entries.count > maxEntries { entries.removeFirst(entries.count - maxEntries) }
    }

    /// A failure: also kept in the errors file.
    func error(_ message: String, project: (any ActivitySubject)? = nil, cause: String? = nil) {
        record(.error, message, project: project, cause: cause)
    }

    func record(_ level: ActivityRecord.Level, _ message: String,
                project: (any ActivitySubject)? = nil, cause: String? = nil) {
        let r = ActivityRecord(level: level, message: message,
                               project: project?.name, path: project?.path, cause: cause)
        let tag = level == .info ? "" : "[\(level.rawValue)] "
        let subject = r.project.map { "\($0) · " } ?? ""
        entries.append("\(ActivityLog.clock(r.date)) \(tag)\(subject)\(message)\(cause.map { " — cause: \($0)" } ?? "")")
        if entries.count > maxEntries { entries.removeFirst(entries.count - maxEntries) }
        writer?.append(r)
    }

    /// Write out whatever is still queued (on quit, before the process ends).
    func flush() { writer?.flush() }
}

/// Appends records to `activity.jsonl` (all) and `errors.jsonl` (errors) off the main thread, and keeps
/// each at its newest `ActivityLog.limit` lines: once a file passes the limit it is rewritten (atomically,
/// so `owl-monitor activity` never reads half a file) with only the newest ones.
final class ActivityLogWriter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.owlmonitor.activity-log", qos: .utility)
    /// Only touched on `queue`.
    private var activity, errors: CappedJSONLFile
    let activityURL, errorsURL: URL

    init(directory: URL = ActivityLog.directory, limit: Int = ActivityLog.limit) {
        activityURL = directory.appendingPathComponent(ActivityLog.activityURL.lastPathComponent)
        errorsURL = directory.appendingPathComponent(ActivityLog.errorsURL.lastPathComponent)
        activity = CappedJSONLFile(url: activityURL, limit: limit)
        errors = CappedJSONLFile(url: errorsURL, limit: limit)
    }

    func append(_ record: ActivityRecord) {
        guard let line = ActivityLog.line(for: record) else { return }
        let isError = record.level == .error
        queue.async { [self] in
            activity.append(line)
            if isError { errors.append(line) }
        }
    }

    func flush() { queue.sync {} }
}

/// A JSONL file that never keeps more than its newest `limit` lines: past it, it's rewritten (atomically)
/// with only those. The activity log, the errors and the History all are one. Best-effort: a line that
/// can't be written is dropped. Not synchronized: its owner uses it from one actor or queue.
struct CappedJSONLFile {
    let url: URL
    let limit: Int
    /// Lines in the file, counted once and then kept up to date, so an append doesn't re-read it.
    private var count: Int?

    init(url: URL, limit: Int) {
        self.url = url
        self.limit = max(1, limit)
    }

    mutating func append(_ line: String) {
        let fm = FileManager.default
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            let before = count ?? lines().count
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
            count = before + 1
        } else {
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            count = fm.createFile(atPath: url.path, contents: data) ? 1 : nil
        }
        if let count, count > limit { replace(with: lines()) }
    }

    /// The file's lines, oldest first (none when it doesn't exist yet).
    func lines() -> [Substring] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n")
    }

    /// Rewrite the file with the newest `limit` of `all`. Returns whether it was written.
    @discardableResult
    mutating func replace(with all: [Substring]) -> Bool {
        let kept = ActivityLog.newest(all, count: limit)
        let text = kept.joined(separator: "\n") + "\n"
        guard (try? Data(text.utf8).write(to: url, options: .atomic)) != nil else { return false }
        count = kept.count
        return true
    }

    mutating func delete() {
        try? FileManager.default.removeItem(at: url)
        count = nil
    }
}
