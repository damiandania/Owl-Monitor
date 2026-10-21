import Foundation

/// The arithmetic of the volume control, pure so it is unit-tested without any audio hardware.
enum VolumeMath {
    /// macOS volume keys move in 16 steps; the CLI's `up` / `down` do the same.
    static let steps = 16

    /// What a fresh install starts at — and what an unreadable saved value falls back to. Never full scale:
    /// the first time the engine starts must not be a blast.
    static let defaultPercent = 50

    /// The percentage at each of the 17 step positions: 0, 6, 13, 19, 25, 31, 38, 44, 50, 56, 63, 69, 75,
    /// 81, 88, 94, 100 (the 1/16 grid, rounded).
    static let grid: [Int] = (0...steps).map { Int((Double($0) * 100 / Double(steps)).rounded()) }

    static func clamp(_ percent: Int) -> Int { min(100, max(0, percent)) }

    /// The next step above `percent`: from a grid value, one step up; from a value in between, the next
    /// grid value. 100 stays 100.
    static func up(_ percent: Int) -> Int { grid.first { $0 > clamp(percent) } ?? 100 }

    /// The next step below `percent`; 0 stays 0.
    static func down(_ percent: Int) -> Int { grid.last { $0 < clamp(percent) } ?? 0 }

    /// The linear gain to multiply the signal by for a volume `percent`. A square law — 50 % is a quarter of
    /// the amplitude (−12 dB) — because loudness is heard roughly logarithmically: a straight line would
    /// make the top half of the slider do almost nothing and the bottom a lurch. 0 is silent, 100 is unity.
    static func gain(forPercent percent: Int) -> Float {
        let p = Float(clamp(percent)) / 100
        return p * p
    }

    /// Seconds to wait before retrying a software-volume start that has failed `failures` times in a row (1 = the
    /// first failure), or nil to stop retrying until the audio setup changes or the user asks. Grows — 2, 4, 8, 15,
    /// 30, 30 — and ends after six: an immediate, endless retry hammered the audio server (each attempt mutes and
    /// un-mutes the output) and is what once left the sound unusable.
    static func retryDelay(afterFailures failures: Int) -> Double? {
        let delays: [Double] = [2, 4, 8, 15, 30, 30]
        guard failures >= 1, failures <= delays.count else { return nil }
        return delays[failures - 1]
    }

    /// Seconds between SILENT checks of a device that isn't playing audio (nothing is muted by them, so they can
    /// go on for as long as it takes): 5, 10, 20, then every 30 — forever, until it plays or the user gives up.
    /// A check on a dead output itself blocks for ~10 s, so these are spaced from its end.
    static func probeDelay(afterChecks checks: Int) -> Double {
        let delays: [Double] = [5, 10, 20]
        return checks >= 1 && checks <= delays.count ? delays[checks - 1] : 30
    }

    /// A volume command word → its argument, or nil: "set 70", "70", "+" … — the CLI accepts 0…100 only.
    static func parsePercent(_ text: String) -> Int? {
        guard let n = Int(text.trimmingCharacters(in: .whitespaces)), (0...100).contains(n) else { return nil }
        return n
    }
}
