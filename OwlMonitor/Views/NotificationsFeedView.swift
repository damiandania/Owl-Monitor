import SwiftUI

/// The last 5 notifications as a "Recent" section inside the project sidebar list (most-recent
/// first). A click goes to what the event is about, as a sidebar row should: its project and that
/// project's log, or the pressure tab for a machine-wide event. The whole timeline is in History, one
/// step away in the context menu.
struct NotificationsFeedView: View {
    @Environment(AppState.self) private var app
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if !app.recentNotifications.isEmpty {
            Section("Recent") {
                ForEach(app.recentNotifications) { n in
                    Button {
                        show(n)
                    } label: {
                        Label {
                            // The time goes under the title: beside it, a sidebar's width cut both short.
                            VStack(alignment: .leading, spacing: 1) {
                                Text(n.title).lineLimit(1)
                                // Never later than now: a just-posted event read "in 0 seconds".
                                Text(min(n.date, .now.addingTimeInterval(-1)), format: .relative(presentation: .named))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } icon: {
                            // A fixed colour, because it carries the event's meaning (crash, build, …).
                            Image(systemName: n.icon).foregroundStyle(n.tint)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(n.body)
                    .contextMenu { Button("Show History") { openWindow(id: "history") } }
                }
                // These rows aren't projects: without this, the enclosing `List(selection:)` treats
                // a click as selecting the row and writes the notification's UUID into
                // `selectedProjectID` (both are UUIDs) — which matches no project, so the detail pane
                // flips to "No project selected". Disabling selection lets the Button handle the tap.
                .selectionDisabled()
            }
        }
    }

    private func show(_ n: NotificationItem) {
        if n.projectID != nil || (n.category == .pressure && app.systemUnderPressure) {
            app.focusFromNotification(projectID: n.projectID, showLogs: n.category == .builds)
        } else {
            openWindow(id: "history")   // about no project, and nothing live to show
        }
    }
}
