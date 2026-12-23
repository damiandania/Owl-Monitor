import SwiftUI

/// The terminal card's "System Pressure" pane, shown when the machine is detected as stuck: a fast
/// (Haiku) evaluation of which heavy/orphan processes are safe to kill, each with a skull button that
/// kills it.
struct PressureSuggestionsView: View {
    @Environment(AppState.self) private var app
    /// The unsupervised process waiting for a yes (stopping our own server needs none).
    @State private var pendingKill: ResourceAdvisor.Recommendation?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Label {
                    Text("System under pressure")
                } icon: {
                    // The system warning colours (yellow sign, dark mark) read in both appearances;
                    // the title itself stays primary, so it never depends on a tinted text colour.
                    Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                }
                .font(.callout.weight(.semibold))
                Spacer()
                if app.isEvaluatingPressure { ProgressView().controlSize(.mini) }
            }

            Text(app.systemSampler.pressureReason)
                .font(.caption)
                .foregroundStyle(.secondary)

            if app.killSuggestions.isEmpty {
                Text(app.isEvaluatingPressure ? "Finding processes to free up…"
                                              : "Nothing safe to kill automatically.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(app.killSuggestions) { rec in
                    row(rec)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Content tint, not glass: a pale warning wash, concentric with the terminal card around it.
        .background(.yellow.opacity(0.13), in: .cardInset)
        .confirmationDialog(pendingKill.map { Text("Kill “\($0.name)”?") } ?? Text(verbatim: ""),
                            isPresented: Binding(get: { pendingKill != nil }, set: { if !$0 { pendingKill = nil } }),
                            titleVisibility: .visible, presenting: pendingKill) { rec in
            Button("Kill Process", role: .destructive) { app.killSuggestion(rec) }
            Button("Cancel", role: .cancel) {}
        } message: { rec in
            Text("Owl Monitor didn't start it (PID \(String(rec.id))). It ends at once and loses anything unsaved.")
        }
    }

    private func row(_ rec: ResourceAdvisor.Recommendation) -> some View {
        let title = rec.action == .stopDevServer
            ? String(localized: "Stop Dev Server")
            : String(localized: "Kill \(rec.name) (PID \(String(rec.id)))…")
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(rec.name).font(.callout.weight(.medium)).lineLimit(1)
                Text(rec.reason).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 4)
            Button {
                if rec.managed { app.killSuggestion(rec) } else { pendingKill = rec }
            } label: {
                Label {
                    Text(title)
                } icon: {
                    Image("skull").renderingMode(.template).resizable().frame(width: 15, height: 15)
                        .foregroundStyle(.red)
                }
                .labelStyle(.iconOnly)
            }
            // Bordered, not prominent: there can be several of these, and a destructive action is
            // never the view's emphasised one — the red skull already says what it does.
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(title)
        }
    }
}
