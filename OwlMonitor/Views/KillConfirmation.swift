import SwiftUI

extension ProcessRow {
    /// Supervised by Owl Monitor: stopped through its supervisor rather than killed by pid.
    var isSupervised: Bool { isDevServer || isBuild || isWorker }
}

extension View {
    /// Asks before ending a process Owl Monitor didn't start: that can't be undone, and whatever it had
    /// unsaved is lost. Set `row` to ask; stopping a supervised process is routine and never comes here.
    func killConfirmation(_ row: Binding<ProcessRow?>) -> some View { modifier(KillConfirmation(row: row)) }
}

private struct KillConfirmation: ViewModifier {
    @Environment(AppState.self) private var app
    @Binding var row: ProcessRow?

    func body(content: Content) -> some View {
        content.confirmationDialog(title, isPresented: Binding(get: { row != nil }, set: { if !$0 { row = nil } }),
                                   titleVisibility: .visible, presenting: row) { row in
            Button(row.isClaude ? "Stop Shell" : "Kill Process", role: .destructive) { app.killProcessRow(row) }
            Button("Cancel", role: .cancel) {}
        } message: { row in
            Text(row.isClaude
                 ? "Claude Code started this command (PID \(String(row.id))). It ends at once, and the session sees it fail."
                 : "Owl Monitor didn't start it (PID \(String(row.id))). It ends at once and loses anything unsaved.")
        }
    }

    private var title: Text {
        guard let row else { return Text(verbatim: "") }
        return row.isClaude ? Text("Stop “\(row.name)”?") : Text("Kill “\(row.name)”?")
    }
}
