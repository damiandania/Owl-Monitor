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

    /// A volume command word → its argument, or nil: "set 70", "70", "+" … — the CLI accepts 0…100 only.
    static func parsePercent(_ text: String) -> Int? {
        guard let n = Int(text.trimmingCharacters(in: .whitespaces)), (0...100).contains(n) else { return nil }
        return n
    }
}
