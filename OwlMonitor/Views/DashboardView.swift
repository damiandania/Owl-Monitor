import SwiftUI
import AppKit

/// Per-project header card: identity and the live server status/run control in one compact row.
/// Open in Browser / Editor / Finder live in the window toolbar (see `ProjectOpenGroup`); Activity
/// and the terminal are global (see ActivityView / GlobalTerminalView).
struct DashboardView: View {
    @Environment(AppState.self) private var app
    let project: Project

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Identity row: icon · name · git branch.
            HStack(spacing: 12) {
                ProjectIconView(project: project, size: 30)
                Text(project.name).font(.title2.bold()).lineLimit(1)
                    .help(project.path)
                BranchWorktreeMenu(project: project)
                UncommittedDiffStat(project: project)
                Spacer()
            }
            // One play/stop button per run-control the project has — dev, worker, build, preview, … —
            // all from AppState.runControls(for:), so a new process type appears here automatically.
            // The dev server is the card's primary action, so it alone is prominent.
            HStack(spacing: 10) {
                ForEach(app.runControls(for: project)) { control in
                    RunControlButton(title: control.title, status: control.status,
                                     errorText: { control.errorText },
                                     prominent: control.kind == "dev", onToggle: control.onToggle)
                }
                Spacer(minLength: 0)
            }
            // Live CPU/RAM charts for the project's active dev/preview tree. Isolated in
            // SessionChartsView so its churn doesn't re-render this card.
            if app.settings.showCharts, let session = activeSession {
                Divider()
                SessionChartsView(session: session)
            }
        }
        .dmCard()
    }

    /// The project's active supervised session — nil when nothing is live, so the charts stay hidden.
    private var activeSession: DevSession? { app.activeSession(for: project) }
}

/// Group 2 of the window toolbar: open the running server in the browser, the project in the editor,
/// and the project folder in Finder — as one united `ControlGroup`. Acts on the selected project.
struct ProjectOpenGroup: View {
    @Environment(AppState.self) private var app

    var body: some View {
        if let project = app.selectedProject {
            ControlGroup {
                // The LIVE server, dev OR preview. This used to read only the dev session, so with a
                // preview up the button vanished and the build it was serving couldn't be opened.
                if let port = app.activeSession(for: project)?.effectivePort {
                    Button { app.openInBrowser(project) } label: {
                        Label("Open in Browser", systemImage: "globe")
                    }
                    .help("Open localhost:\(String(port)) in \(app.settings.browser ?? String(localized: "the default browser"))")
                }
                Button { app.openInEditor(project) } label: {
                    Label("Open in Editor", systemImage: "chevron.left.forwardslash.chevron.right")
                }
                .help("Open the project in \(app.settings.editor ?? app.installedEditors.first ?? "Visual Studio Code")")
                Button { app.openInFinder(project) } label: {
                    Label("Open in Finder", systemImage: "folder")
                }
                .help("Open the project folder in Finder")
            }
        }
    }
}

// MARK: - Shared project actions
