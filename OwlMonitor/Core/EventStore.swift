import Foundation

/// Append-only JSONL history of supervision / pressure events under Application Support, so a record
/// of crashes / recycles / builds / pressure survives an app restart (the in-app feed only keeps the
/// last few in memory). One compact JSON object per line, and never more than `limit` lines: past it
/// the file is rewritten (atomically) with the newest `limit`, the same rule as the activity log.
/// History is non-critical, so every operation is best-effort.
@MainActor
final class EventStore {
    /// How many events the History keeps.
    nonisolated static let limit = 1000

    /// Exposed for tests + diagnostics.
    let fileURL: URL
    private let limit: Int
    /// Lines in the file, counted once and then kept up to date, so an append doesn't re-read it.
    private var lineCount: Int?

    private var rolledURL: URL { URL(fileURLWithPath: fileURL.path + ".1") }

    /// `directory` defaults to `~/Library/Application Support/OwlMonitor`; tests pass a temp dir.
    init(directory: URL? = nil, limit: Int = EventStore.limit) {
        let base = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OwlMonitor", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        fileURL = base.appendingPathComponent("events.jsonl")
        self.limit = max(1, limit)
        foldRolledFile()
    }

    /// Append one event as a JSON line, then drop the oldest past the limit.
    func append(_ event: PersistedEvent) {
        guard let data = try? JSONEncoder().encode(event) else { return }
        let fm = FileManager.default
        if !fm.fileExists(atPath: fileURL.path) {
            fm.createFile(atPath: fileURL.path, contents: nil)
            lineCount = 0
        }
        guard let h = try? FileHandle(forWritingTo: fileURL) else { return }
        h.seekToEndOfFile()
        h.write(data)
        h.write(Data([0x0A]))   // newline-delimited
        try? h.close()

        let count = (lineCount ?? lines().count) + 1
        lineCount = count
        if count > limit { keepNewest() }
    }

    /// Persisted events, newest first (at most `limit`). Skips any unparseable line, so a future
    /// schema change never breaks the reader.
    func load(limit: Int? = nil) -> [PersistedEvent] {
        let decoder = JSONDecoder()
        let all = lines().compactMap { line in
            line.data(using: .utf8).flatMap { try? decoder.decode(PersistedEvent.self, from: $0) }
        }
        return Array(all.suffix(limit ?? self.limit).reversed())
    }

    /// Delete the entire persisted history. Best-effort; the next `append` recreates the file.
    /// Backs the History window's "Clear history" button.
    func clear() {
        try? FileManager.default.removeItem(at: fileURL)
        try? FileManager.default.removeItem(at: rolledURL)
        lineCount = 0
    }

    // MARK: - Private

    private func lines(in url: URL? = nil) -> [Substring] {
        guard let text = try? String(contentsOf: url ?? fileURL, encoding: .utf8) else { return [] }
        return text.split(separator: "\n")
    }

    /// Rewrite the file with its newest `limit` lines.
    private func keepNewest(_ all: [Substring]? = nil) {
        let all = all ?? lines()
        lineCount = min(all.count, limit)
        guard all.count > limit else { return }
        let kept = all.suffix(limit).joined(separator: "\n") + "\n"
        try? kept.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    /// Earlier versions rolled the file to `events.jsonl.1` at 2 MB, so the History held ~11 000
    /// events across the two files. Fold the old file in once, keep the newest `limit`, and trim a
    /// current file that is already over the limit.
    private func foldRolledFile() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: rolledURL.path) else {
            let all = lines()
            if all.count > limit { keepNewest(all) } else { lineCount = all.count }
            return
        }
        let all = lines(in: rolledURL) + lines()   // chronological across the old rotation
        if all.isEmpty {
            try? fm.removeItem(at: fileURL)
            lineCount = 0
        } else {
            let kept = all.suffix(limit).joined(separator: "\n") + "\n"
            guard (try? kept.write(to: fileURL, atomically: true, encoding: .utf8)) != nil else { return }
            lineCount = min(all.count, limit)
        }
        try? fm.removeItem(at: rolledURL)
    }
}
