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

    private var file: CappedJSONLFile
    /// Exposed for tests + diagnostics.
    var fileURL: URL { file.url }

    /// `directory` defaults to `~/Library/Application Support/OwlMonitor`; tests pass a temp dir.
    init(directory: URL? = nil, limit: Int = EventStore.limit) {
        let base = directory ?? ActivityLog.directory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        file = CappedJSONLFile(url: base.appendingPathComponent("events.jsonl"), limit: limit)
        foldRolledFile()
    }

    /// Append one event as a JSON line, then drop the oldest past the limit.
    func append(_ event: PersistedEvent) {
        guard let data = try? JSONEncoder().encode(event) else { return }
        file.append(String(decoding: data, as: UTF8.self))
    }

    /// Persisted events, newest first (at most `limit`). Skips any unparseable line, so a future
    /// schema change never breaks the reader.
    func load(limit: Int? = nil) -> [PersistedEvent] {
        let decoder = JSONDecoder()
        let all = file.lines().compactMap { try? decoder.decode(PersistedEvent.self, from: Data($0.utf8)) }
        return Array(all.suffix(limit ?? file.limit).reversed())
    }

    /// Delete the entire persisted history. Best-effort; the next `append` recreates the file.
    /// Backs the History window's "Clear History" button.
    func clear() {
        file.delete()
        try? FileManager.default.removeItem(at: rolledURL)
    }

    // MARK: - Private

    private var rolledURL: URL { URL(fileURLWithPath: fileURL.path + ".1") }

    /// Earlier versions rolled the file to `events.jsonl.1` at 2 MB, so the History held ~11 000
    /// events across the two files. Fold the old file in once, keep the newest `limit`, and trim a
    /// current file that is already over the limit.
    private func foldRolledFile() {
        let current = file.lines()
        guard FileManager.default.fileExists(atPath: rolledURL.path) else {
            if current.count > file.limit { file.replace(with: current) }
            return
        }
        let all = CappedJSONLFile(url: rolledURL, limit: file.limit).lines() + current   // chronological
        if all.isEmpty {
            file.delete()
        } else if !file.replace(with: all) {
            return   // keep the old file: nothing was folded in
        }
        try? FileManager.default.removeItem(at: rolledURL)
    }
}
