import Foundation

/// Memory and percentages as text, the same in every table, meter, chart and message, with the decimal
/// separator of the reader's locale.
enum ValueText {
    static let gigabyte = 1_073_741_824.0
    private static let megabyte = 1_048_576.0

    /// "820 MB", or "2.1 GB" from a gigabyte up.
    static func memory(_ bytes: Double) -> String {
        bytes >= gigabyte ? "\(decimal(bytes / gigabyte, digits: 1)) GB" : "\(Int(bytes / megabyte)) MB"
    }

    /// "13.8 / 24 GB".
    static func memory(_ used: Double, of total: Double) -> String {
        "\(decimal(used / gigabyte, digits: 1)) / \(decimal(total / gigabyte, digits: 0)) GB"
    }

    /// `value` on a 0–100 scale (per-core CPU can exceed it): "40%".
    static func percent(_ value: Double, digits: Int = 0) -> String {
        "\(decimal(value, digits: digits))%"
    }

    static func decimal(_ value: Double, digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(digits)))
    }
}
