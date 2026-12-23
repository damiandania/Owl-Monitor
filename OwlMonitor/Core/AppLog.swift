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

    func recent(_ count: Int = 120) -> String {
        entries.suffix(count).joined(separator: "\n")
    }
}

/// Appends records to `activity.jsonl` (all) and `errors.jsonl` (errors) off the main thread, and keeps
/// each at its newest `ActivityLog.limit` lines: once a file passes the limit it is rewritten (atomically,
/// so `owl-monitor activity` never reads half a file) with only the newest ones.
final class ActivityLogWriter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.owlmonitor.activity-log", qos: .utility)
    private let limit: Int
    private let directory: URL
    /// Lines in each file, counted once and then kept up to date. Only touched on `queue`.
    private var lineCounts: [URL: Int] = [:]

    init(directory: URL = ActivityLog.directory, limit: Int = ActivityLog.limit) {
        self.directory = directory
        self.limit = limit
    }

    var activityURL: URL { directory.appendingPathComponent(ActivityLog.activityURL.lastPathComponent) }
    var errorsURL: URL { directory.appendingPathComponent(ActivityLog.errorsURL.lastPathComponent) }

    func append(_ record: ActivityRecord) {
        guard let line = ActivityLog.line(for: record) else { return }
        let urls = record.level == .error ? [activityURL, errorsURL] : [activityURL]
        queue.async { [self] in
            for url in urls { write(line, to: url) }
        }
    }

    func flush() { queue.sync {} }

    private func write(_ line: String, to url: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var count = lineCounts[url] ?? Self.lines(in: url).count
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            fm.createFile(atPath: url.path, contents: data)
            count = 0
        }
        count += 1
        if count > limit {
            let kept = ActivityLog.newest(Self.lines(in: url), count: limit)
            let text = kept.joined(separator: "\n") + "\n"
            try? Data(text.utf8).write(to: url, options: .atomic)
            count = kept.count
        }
        lineCounts[url] = count
    }

    private static func lines(in url: URL) -> [Substring] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n")
    }
}
