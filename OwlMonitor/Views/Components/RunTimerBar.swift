import SwiftUI

/// The status strip shown at the bottom of a terminal pane (in place of the unused stdin "chat"):
/// a live uptime counter for a running dev server / worker, or, for a build, the elapsed time on the
/// left, a progress bar in the middle, and the ETA (the last build's duration) on the right.
///
/// Every moving part is a system timer view (`Text(_:style: .timer)`, `ProgressView(timerInterval:)`),
/// which macOS advances on its own — no view refresh of ours ticks behind them.
struct RunTimerBar: View {
    enum Mode {
        case uptime(since: Date, port: Int?, packageManager: String)   // dev / worker / preview running
        case build(since: Date, estimate: TimeInterval?)               // build running; estimate = last duration
    }
    let mode: Mode

    var body: some View {
        switch mode {
        case .uptime(let since, let port, let pm):
            // Three even columns: uptime · port · package manager.
            HStack(spacing: 8) {
                Label {
                    HStack(spacing: 5) {
                        Text("Running for")
                        Text(since, style: .timer).monospacedDigit()
                    }
                } icon: {
                    Image(systemName: "clock")
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Label {
                    Text(verbatim: port.map { ":\($0)" } ?? "—").monospacedDigit()   // verbatim: no "3,000"
                } icon: {
                    Image(systemName: "network")
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .help("Port the server is bound to")

                Label(pm, systemImage: "shippingbox")
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .help("Package manager")
            }
            .labelStyle(TimerBarLabelStyle())
            .font(.caption)
            .foregroundStyle(.secondary)

        case .build(let since, let estimate):
            HStack(spacing: 10) {
                Text(since, style: .timer)
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                if let estimate, estimate > 0 {
                    // Fills from the build's start to its expected end, then stays full — the same as
                    // elapsed / estimate clamped to 1, advanced by the system.
                    ProgressView(timerInterval: since...since.addingTimeInterval(estimate), countsDown: false) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                    .progressViewStyle(.linear)
                    .accessibilityLabel("Build progress")
                    Text("~\(Self.clock(estimate))")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .help("The last build took \(Self.clock(estimate))")
                } else {
                    // No previous build to estimate from — show an indeterminate bar.
                    ProgressView().progressViewStyle(.linear)
                        .accessibilityLabel("Building")
                }
            }
        }
    }

    /// Seconds → "m:ss" (or "h:mm:ss" past an hour).
    static func clock(_ seconds: TimeInterval) -> String {
        let t = max(0, Int(seconds))
        return t >= 3600
            ? String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
            : String(format: "%d:%02d", t / 60, t % 60)
    }
}

/// Tight icon + title pairs for the timer strip — the icon a step smaller than the caption text.
private struct TimerBarLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.caption2)
            configuration.title
        }
    }
}
