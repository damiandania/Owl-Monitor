import SwiftUI

extension ProcessRow {
    /// Supervised by Owl Monitor: stopped through its supervisor rather than killed by pid.
    var isSupervised: Bool { isDevServer || isBuild || isWorker }
}

extension View {
    /// Asks before ending a process Owl Monitor didn't start: that can't be undone, and whatever it had
    /// unsaved is lost. Set `row` to ask; stopping a supervised process is routine and never comes here.
    func killConfirmation(_ row: Binding<ProcessRow?>) -> some View {
        modifier(KillConfirmation(item: row, name: \.name, isClaude: \.isClaude) { $0.killProcessRow($1) })
    }

    /// The same question for a process the pressure evaluation suggested.
    func killConfirmation(_ suggestion: Binding<ResourceAdvisor.Recommendation?>) -> some View {
        modifier(KillConfirmation(item: suggestion, name: \.name, isClaude: { _ in false }) { $0.killSuggestion($1) })
    }
}

private struct KillConfirmation<Item: Identifiable>: ViewModifier where Item.ID == Int32 {
    @Environment(AppState.self) private var app
    @Binding var item: Item?
    let name: (Item) -> String
    let isClaude: (Item) -> Bool
    let kill: (AppState, Item) -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(title, isPresented: Binding(get: { item != nil }, set: { if !$0 { item = nil } }),
                                   titleVisibility: .visible, presenting: item) { item in
            Button(isClaude(item) ? "Stop Shell" : "Kill Process", role: .destructive) { kill(app, item) }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(isClaude(item)
                 ? "Claude Code started this command (PID \(String(item.id))). It ends at once, and the session sees it fail."
                 : "Owl Monitor didn't start it (PID \(String(item.id))). It ends at once and loses anything unsaved.")
        }
    }

    private var title: Text {
        guard let item else { return Text(verbatim: "") }
        return isClaude(item) ? Text("Stop “\(name(item))”?") : Text("Kill “\(name(item))”?")
    }
}
