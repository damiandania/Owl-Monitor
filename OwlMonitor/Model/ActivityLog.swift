import Foundation

/// One entry of Owl Monitor's own activity log: something the app did or saw, when, and why. A server
/// that started or stopped and its cause, a build, a memory decision, an orphan it closed, an error.
///
/// The app (`AppLog`) writes every record to `activity.jsonl`, and errors to `errors.jsonl` as well,
/// so a burst of routine records can't push an error out. Each file keeps its newest
/// `ActivityLog.limit` records. `owl-monitor activity` and `owl-monitor errors` read the files
/// directly, so they work while the app is closed. Shared with the CLI target: Foundation only.
struct ActivityRecord: Codable, Sendable, Equatable {
    enum Level: String, Codable, Sendable, CaseIterable { case info, warning, error }

    var date: Date
    var level: Level
    var message: String
    /// The project it concerns, if any: its name, and its folder (what the CLI filters on).
    var project: String? = nil
    var path: String? = nil
    /// Why it happened, for a start, stop or restart: "build of Portfolio paused it for RAM",
    /// "owl-monitor up — Claude Code in ~/Dev/Portfolio", "idle for 30 min".
    var cause: String? = nil

    private enum CodingKeys: String, CodingKey { case date, level, message, project, path, cause }

    init(date: Date = Date(), level: Level, message: String,
         project: String? = nil, path: String? = nil, cause: String? = nil) {
        self.date = date
        self.level = level
        self.message = message
        self.project = project
        self.path = path
        self.cause = cause
    }

    // The date is written as local ISO 8601 with milliseconds ("2026-12-23T10:14:05.123+01:00"): readable
    // for a person and an agent alike, and fine-grained enough to order records written in the same second.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let text = try c.decode(String.self, forKey: .date)
        guard let date = try? Date(text, strategy: ActivityLog.dateStyle) else {
            throw DecodingError.dataCorruptedError(forKey: .date, in: c, debugDescription: "bad date \(text)")
        }
        self.date = date
        level = try c.decode(Level.self, forKey: .level)
        message = try c.decode(String.self, forKey: .message)
        project = try c.decodeIfPresent(String.self, forKey: .project)
        path = try c.decodeIfPresent(String.self, forKey: .path)
        cause = try c.decodeIfPresent(String.self, forKey: .cause)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(date.formatted(ActivityLog.dateStyle), forKey: .date)
        try c.encode(level, forKey: .level)
        try c.encode(message, forKey: .message)
        try c.encodeIfPresent(project, forKey: .project)
        try c.encodeIfPresent(path, forKey: .path)
        try c.encodeIfPresent(cause, forKey: .cause)
    }

    /// Whether this record concerns the project at `folder` (or a folder inside it, e.g. a worktree's cwd).
    func concerns(folder: String) -> Bool {
        guard let path else { return false }
        return folder == path || folder.hasPrefix(path.hasSuffix("/") ? path : path + "/")
    }
}

/// What a record can be about: a project (`Project` conforms). A protocol rather than `Project` itself
/// so the suites and the CLI that compile this file don't need the model.
protocol ActivitySubject {
    var name: String { get }
    var path: String { get }
}

/// Where the activity files live, how they are read and written, and how a record prints.
enum ActivityLog {
    /// Records kept per file; older ones are dropped as new ones arrive.
    static let limit = 1000

    static var directory: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/OwlMonitor", isDirectory: true)
    }
    /// Every record.
    static var activityURL: URL { directory.appendingPathComponent("activity.jsonl") }
    /// Only the errors, in a file of their own.
    static var errorsURL: URL { directory.appendingPathComponent("errors.jsonl") }

    static let dateStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .current)

    /// One JSON line (no trailing newline), or nil if it can't be encoded.
    static func line(for record: ActivityRecord) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(record) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// The records in `text`, in file order (oldest first). Lines that don't parse are skipped, so a
    /// half-written last line or a future field never breaks the reader.
    static func records(in text: String) -> [ActivityRecord] {
        let decoder = JSONDecoder()
        return text.split(separator: "\n").compactMap { try? decoder.decode(ActivityRecord.self, from: Data($0.utf8)) }
    }

    /// The records in the file at `url`, oldest first (empty when it doesn't exist yet).
    static func read(_ url: URL) -> [ActivityRecord] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return records(in: text)
    }

    /// The newest `count` of `lines` (all of them when there are fewer), keeping their order.
    static func newest<T>(_ lines: [T], count: Int) -> [T] {
        lines.count > count ? Array(lines.suffix(count)) : lines
    }

    /// "10:14:05" in the Mac's time zone, 24-hour whatever the locale says.
    static func clock(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        return String(format: "%02d:%02d:%02d", c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    /// "2026-12-23 10:14:05".
    static func stamp(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d ", c.year ?? 0, c.month ?? 0, c.day ?? 0) + clock(date)
    }

    /// One printed line: `2026-12-23 10:14:05  error    Control Center · Build failed (exit 1) — cause: …`.
    static func text(_ r: ActivityRecord) -> String {
        let level = r.level.rawValue.padding(toLength: 7, withPad: " ", startingAt: 0)
        let subject = r.project.map { "\($0) · " } ?? ""
        let cause = r.cause.map { " — cause: \($0)" } ?? ""
        return "\(stamp(r.date))  \(level)  \(subject)\(r.message)\(cause)"
    }
}
