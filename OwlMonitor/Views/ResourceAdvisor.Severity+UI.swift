import SwiftUI

extension ResourceAdvisor.Severity {
    /// Its own shape per severity, so the colour is never the only cue.
    var symbol: String {
        switch self {
        case .high:   return "exclamationmark.octagon.fill"
        case .medium: return "exclamationmark.triangle.fill"
        case .low:    return "circle.fill"
        }
    }

    var label: String {
        switch self {
        case .high:   return String(localized: "High impact")
        case .medium: return String(localized: "Medium impact")
        case .low:    return String(localized: "Low impact")
        }
    }

    /// Tint for the severity symbol. Kept out of ResourceAdvisor so it stays UI-free.
    var tint: Color {
        switch self {
        case .high:   return .red
        case .medium: return .orange
        case .low:    return .secondary
        }
    }
}
