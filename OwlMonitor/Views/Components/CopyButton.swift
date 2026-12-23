import SwiftUI
import AppKit

extension NSPasteboard {
    /// Replace the clipboard with `text`.
    static func copy(_ text: String) {
        general.clearContents()
        general.setString(text, forType: .string)
    }
}

/// An icon button that copies `text` to the clipboard and briefly morphs into a green checkmark,
/// popping once as it does, so the click registers; VoiceOver hears "Copied". The caller picks the
/// button style. `text` is a closure so a long log is only joined when it's copied.
struct CopyButton: View {
    var title: LocalizedStringKey = "Copy"
    let help: String
    let text: () -> String
    @State private var copied = false
    /// Cancels a pending revert, so a quick second copy isn't undone early by the first one's timer.
    @State private var resetCopied: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            NSPasteboard.copy(text())
            copied = true
            resetCopied?.cancel()
            resetCopied = Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled else { return }
                copied = false
            }
        } label: {
            Label {
                Text(copied ? "Copied" : title)
            } icon: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(copied ? Color.green : Color.secondary)
            }
            .labelStyle(.iconOnly)
            .pop(when: copied)
        }
        .help(help)
        .animation(Motion.state(reduceMotion), value: copied)
    }
}
