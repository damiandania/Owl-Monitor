import SwiftUI

struct ProjectSidebar: View {
    @Environment(AppState.self) private var app
    /// Shows the "Add Project" open panel — owned by the window (RootSplitView), which hosts the
    /// window's one file importer, so the sidebar's + and the empty detail state share it.
    @Binding var importing: Bool
    /// Folder groups the user has collapsed. Empty ⇒ every group expanded (the default).
    @State private var collapsed: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var app = app

        List(selection: $app.selectedProjectID) {
            // One native collapsible section per folder group: two levels at most (folder → project),
            // the sidebar's own disclosure control, and every selectable row a direct child of its
            // section — nesting them in a DisclosureGroup is what used to make `List(selection:)`
            // mis-lay-out a selected row on macOS.
            ForEach(groups, id: \.id) { group in
                Section(isExpanded: expansion(of: group.id)) {
                    ForEach(group.projects) { project in
                        projectRow(project)
                    }
                } header: {
                    Text(group.name).help(group.id)
                }
            }
            // Last 5 notifications as a "Recent" section on the same sidebar.
            NotificationsFeedView()
        }
        // Double-click (or Return) starts the project's server, and again stops it — the same toggle
        // as the Dev button. The native primary action, so a single click still selects at once.
        .contextMenu(forSelectionType: Project.ID.self) { ids in
            if let project = project(in: ids) {
                Button(isRunning(project) ? "Stop Server" : "Start Server") { toggleServer(project) }
                Divider()
                Button("Remove Project", role: .destructive) { app.removeProject(project.id) }
            }
        } primaryAction: { ids in
            if let project = project(in: ids) { toggleServer(project) }
        }
        .overlay {
            if app.projects.isEmpty {
                ContentUnavailableView {
                    Label("No Projects", systemImage: "folder.badge.plus")
                } description: {
                    Text("Add a project folder to start monitoring it.")
                } actions: {
                    Button("Add Project…") { importing = true }
                }
            }
        }
        .toolbar {
            // .navigation sits past the sidebar toggle, which puts the owl at the head of the detail
            // pane's toolbar — directly left of the window title, as the app's mark beside the
            // selected project's name.
            ToolbarItem(placement: .navigation) {
                BrandMark(size: 18, showsWordmark: false)
            }
            // Without this the owl gets the standard toolbar glass capsule behind it and reads as a
            // button you can click. It's a brand mark, not a control.
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem {
                Button { importing = true } label: {
                    Label("Add Project", systemImage: "plus")
                }
                .help("Add a project folder…")
            }
        }
    }

    /// One project row: icon · name · running dot. Selectable (tagged); its actions are the list's
    /// context menu and double-click.
    @ViewBuilder private func projectRow(_ project: Project) -> some View {
        let state = app.session(for: project)?.state
        Label {
            HStack(spacing: 8) {
                Text(project.name).lineLimit(1)
                if let state, state.isActive {
                    Spacer(minLength: 4)
                    // Running indicator: status tint (green = running, orange = launching, …) — a
                    // fixed colour because it carries meaning. drawingGroup so the selected-row
                    // vibrancy can't darken it (see StatusDot).
                    StatusDot(color: state.tint, size: 9, drawingGroup: true, accessibilityLabel: state.label)
                        .help("Server: \(state.label)")
                        // Pops in when the server starts; Reduce Motion keeps it to a plain fade.
                        .transition(.pop(reduceMotion: reduceMotion))
                }
            }
        } icon: {
            // A favicon is the project's own picture; the framework symbol fallback takes the
            // sidebar's accent tint like any other sidebar icon.
            ProjectIconView(project: project, size: 16)
        }
        // Cross-fades the dot's colour (orange → green) and runs its enter/exit transition.
        .animation(Motion.state(reduceMotion), value: state)
        .help("Double-click to start or stop the server")
        .tag(project.id)
    }

    /// Projects grouped by the folder the user dropped (`groupRoot`), falling back to the immediate
    /// parent for projects added directly. So dropping a parent like `~/Dev/42` keeps every project
    /// found inside it under one "42" group, regardless of how deep each one was nested. The group id
    /// is the full path (same-named folders elsewhere stay distinct), the display name its last path
    /// component. Defined on AppState so ⌘1…⌘9 number projects in exactly this order.
    private var groups: [(id: String, name: String, projects: [Project])] { app.projectGroups }

    private func expansion(of id: String) -> Binding<Bool> {
        Binding(
            get: { !collapsed.contains(id) },
            set: { expanded in
                if expanded { collapsed.remove(id) } else { collapsed.insert(id) }
            })
    }

    /// The project a context-menu / double-click acted on. The ids can also be a "Recent"
    /// notification's (its rows live in the same list), which match no project and are ignored.
    private func project(in ids: Set<Project.ID>) -> Project? {
        app.projects.first { ids.contains($0.id) }
    }

    private func isRunning(_ project: Project) -> Bool {
        app.session(for: project)?.state.isActive == true
    }

    private func toggleServer(_ project: Project) {
        if isRunning(project) { app.stop(project) } else { app.launch(project) }
    }
}
