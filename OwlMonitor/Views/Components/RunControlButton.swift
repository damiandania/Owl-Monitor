import SwiftUI

extension Color {
    /// The preview button / tab / menu-bar dot: a production BUILD being served, not dev sources — a
    /// distinct colour so it's never mistaken for the green dev server at a glance. Deep enough to
    /// keep a filled button's white label readable (~5:1 contrast).
    static let previewMagenta = Color(red: 0.80, green: 0.10, blue: 0.55)
}

/// The unified status of a run-control, so all four controls (dev / worker / build / preview) derive
/// their colour, label, icon and in-progress animation from ONE place and stay perfectly consistent
/// (e.g. "Stopped" is red everywhere, "Building…"/"Launching…" pulse everywhere). Equatable so a
/// view can animate on ANY transition (colour, label, icon) with a single `.animation(value:)`.
enum RunStatus: Equatable {
    case idle               // not started — gray, no label, ▶
    case starting(String)   // launching / building — orange, breathing, ■
    case running(String)    // up — green, ■
    case serving(String)    // preview serving the production build — magenta, ■
    case done(String)       // finished OK (a build) — green, ▶
    case stopped            // cleanly stopped — red, ▶
    case failed             // crashed / errored — red, ▶ and a ⚠︎ that opens the terminal error

    var label: String {
        switch self {
        case .idle: return ""
        case .starting(let l), .running(let l), .serving(let l), .done(let l): return l
        case .stopped: return "Stopped"
        case .failed: return "Failed"
        }
    }

    var color: Color {
        switch self {
        case .idle: return .secondary
        case .starting: return .orange
        case .running, .done: return .green
        case .serving: return .previewMagenta
        case .stopped, .failed: return .red
        }
    }

    /// Stop icon while in progress / up; play icon otherwise.
    var showsStop: Bool {
        switch self { case .starting, .running, .serving: return true; default: return false }
    }

    /// Launching / building — the play/stop symbol breathes to signal work in progress.
    var isInProgress: Bool { if case .starting = self { return true }; return false }

    /// Came up or finished OK — the moment the control pops once to confirm it (see `View.pop`).
    var isSuccess: Bool {
        switch self { case .running, .serving, .done: return true; default: return false }
    }

    var hasFailed: Bool { self == .failed }
}

/// One project run-control — dev server, worker, build or preview — as a native capsule button: the
/// play/stop symbol, the action name (bold) and a short status; clicking toggles it. The card's
/// primary action (the dev server) is prominent and filled with its status colour; the others are
/// bordered, with the symbol in their status colour. While launching/building the symbol breathes.
/// When failed, a red ⚠︎ button beside it opens the terminal error. All controls share one
/// `RunStatus`.
struct RunControlButton: View {
    let title: String
    let status: RunStatus
    /// The terminal error of a failed run. A closure, so the log is only read (and observed) while the
    /// error popover is open.
    let errorText: () -> String
    /// The card's primary action — filled (`.borderedProminent`) rather than bordered.
    var prominent = false
    let onToggle: () -> Void

    @State private var showError = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// A prominent button's fill turns gray when the window isn't key (standard macOS); its symbol
    /// then takes the status colour instead, so the state still reads at a glance from behind
    /// another app.
    @Environment(\.controlActiveState) private var controlActiveState

    var body: some View {
        HStack(spacing: 6) {
            toggleButton
            if status.hasFailed {
                errorButton
                    .transition(.pop(reduceMotion: reduceMotion))
            }
        }
        // One animation for every state change — the colour cross-fades (gray → orange → green /
        // magenta → red) and the button eases to its new label's width, instead of jumping. Under
        // Reduce Motion it's a short fade: a colour change isn't motion, so it still reads.
        .animation(Motion.state(reduceMotion), value: status)
        // One-shot punctuation for the two moments that matter: a crash shakes the control once, and
        // coming up / finishing OK pops it once. Neither plays on appearance, only on the change.
        .shake(when: status.hasFailed)
        .pop(when: status.isSuccess)
    }

    @ViewBuilder private var toggleButton: some View {
        let button = Button(action: onToggle) {
            Label {
                HStack(spacing: 5) {
                    Text(title).fontWeight(.semibold)
                    if !status.label.isEmpty {   // idle → just the name
                        Text(LocalizedStringKey(status.label))
                            .contentTransition(.opacity)   // "Launching…" → "Running" cross-fades
                    }
                }
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)   // never wrap "Preview" → "Pre-view"
            } icon: {
                Image(systemName: status.showsStop ? "stop.fill" : "play.fill")
                    // Morph ▶ ↔ ■ instead of swapping glyphs abruptly.
                    .contentTransition(.symbolEffect(.replace))
                    // In progress → the symbol breathes; held still under Reduce Motion, where the
                    // orange colour and "Launching…"/"Building…" already say it.
                    .symbolEffect(.breathe, isActive: status.isInProgress && !reduceMotion)
                    .foregroundStyle(symbolColor)
            }
        }
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(status == .idle ? nil : status.color)
        .help(status.showsStop ? "Stop \(title)" : "Start \(title)")
        .accessibilityLabel("\(status.showsStop ? "Stop" : "Start") \(title)")
        .accessibilityValue(status.label)

        if prominent {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }

    /// The symbol's colour: on a filled button (prominent, in the key window) it is the label's own
    /// white, as it is on an idle prominent one, which has no status to show; everywhere else it
    /// carries the status colour.
    private var symbolColor: AnyShapeStyle {
        if prominent && (status == .idle || controlActiveState == .key) { return AnyShapeStyle(.foreground) }
        return AnyShapeStyle(status.color)
    }

    /// The red ⚠︎ beside a failed control: opens the terminal error in a popover.
    private var errorButton: some View {
        Button { showError = true } label: {
            Label("Show \(title) Error", systemImage: "exclamationmark.triangle.fill")
                .labelStyle(.iconOnly)
                .foregroundStyle(.red)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        .controlSize(.large)
        .help("Show \(title) Error")
        .popover(isPresented: $showError, arrowEdge: .bottom) {
            ErrorPopover(title: title, detail: errorText())
        }
    }
}

/// The failure popover opened from a run-control's ⚠︎ button: the terminal error, selectable and
/// copyable.
private struct ErrorPopover: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("\(title) error", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline).foregroundStyle(.red)
                Spacer(minLength: 16)
                CopyButton(help: String(localized: "Copy the error")) { detail }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.circle)
                    .controlSize(.small)
            }
            ScrollView {
                Text(detail.isEmpty ? "No output." : detail)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: 440, height: 260)
        }
        .padding(14)
    }
}
