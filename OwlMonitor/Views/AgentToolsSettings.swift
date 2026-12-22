import SwiftUI
import AppKit

/// A visual inventory of the skills, installed plugins, MCP connectors and command-line tools
/// available globally or in one supervised project. The inventory is deliberately read-only except
/// for the existing skill actions (show, move, delete, add with Claude).
///
/// Native pieces only: a segmented category picker (with counts) under the toolbar, the scope picker
/// and Refresh in the toolbar, `.searchable` filtering the visible category, a grouped `Form` for the
/// rows and `ContentUnavailableView` when there's nothing to list. No glass here — this is content.
struct AgentToolsSettings: View {
    @Environment(AppState.self) private var app
    @State private var scope: Scope = .global
    @State private var category: Category = .skills
    @State private var snapshot = AgentToolCatalog.Snapshot()
    @State private var pendingDeletion: SkillCatalog.Skill?
    @State private var errorMessage: String?
    @State private var search = ""

    private enum Scope: Hashable { case global, project(Project.ID) }
    private enum Category: String, CaseIterable, Identifiable {
        case skills = "Skills"
        case plugins = "Plugins"
        case connectors = "MCP"
        case commandLineTools = "CLIs"
        var id: String { rawValue }
    }

    var body: some View {
        content
            // The category switcher sits in a bar under the toolbar (it joins the scroll edge
            // effect), keeping the toolbar to the scope picker, Refresh and search.
            .safeAreaBar(edge: .top) {
                Picker("Category", selection: $category) {
                    ForEach(Category.allCases) { item in
                        Text(verbatim: "\(item.rawValue) \(count(of: item))").tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .padding(.vertical, 8)
            }
            .navigationTitle("AI Tools")
            .navigationSubtitle(scopePath)
            .toolbar {
                ToolbarItemGroup {
                    Picker("Scope", selection: $scope) {
                        Label("Global", systemImage: "globe").tag(Scope.global)
                        ForEach(app.projects) { project in
                            Label(project.name, systemImage: "folder").tag(Scope.project(project.id))
                        }
                    }
                    .pickerStyle(.menu)
                    .help("Show the tools available everywhere, or in one project")
                    Button(action: reload) {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .help("Refresh inventory")
                }
            }
            .searchable(text: $search, prompt: searchPrompt)
            .onAppear(perform: reload)
            .onChange(of: scope) { reload() }
            .onChange(of: app.projects) {
                if case .project(let id) = scope, !app.projects.contains(where: { $0.id == id }) {
                    scope = .global
                } else {
                    reload()
                }
            }
            .confirmationDialog(
                pendingDeletion.map { "Delete \($0.name)?" } ?? "",
                isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
                titleVisibility: .visible
            ) {
                if let skill = pendingDeletion {
                    Button("Delete every copy of \(skill.name)", role: .destructive) { delete(skill) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                if let skill = pendingDeletion {
                    Text("Removes \(skill.name) from .claude, .agents and .codex in this scope.")
                }
            }
            .alert("Couldn't update AI Tools", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
    }

    /// The visible category: its rows, or an empty state — nothing in this scope, or nothing
    /// matching the search.
    @ViewBuilder private var content: some View {
        if count(of: category) == 0 {
            emptyState
        } else if visibleCount == 0 {
            ContentUnavailableView.search(text: search)
        } else {
            Form {
                switch category {
                case .skills: skillsSections
                case .plugins: pluginsSection
                case .connectors: connectorsSection
                case .commandLineTools: commandLineToolsSection
                }
            }
            .formStyle(.grouped)
        }
    }

    @ViewBuilder private var emptyState: some View {
        switch category {
        case .skills:
            ContentUnavailableView {
                Label("No Skills", systemImage: "puzzlepiece.extension")
            } description: {
                Text("No skills found in \(scopePath).")
            } actions: {
                addWithClaudeButton
            }
        case .plugins:
            ContentUnavailableView("No Plugins", systemImage: "shippingbox",
                                   description: Text("No plugins detected in this scope."))
        case .connectors:
            ContentUnavailableView("No MCP Servers", systemImage: "network.slash",
                                   description: Text("No MCP connectors detected in this scope."))
        case .commandLineTools:
            ContentUnavailableView("No Command-Line Tools", systemImage: "terminal",
                                   description: Text("No command-line tools detected in this scope."))
        }
    }

    // MARK: Skills

    @ViewBuilder private var skillsSections: some View {
        Section("Skills") {
            ForEach(filteredSkills) { skillRow($0) }
        }
        Section {
            LabeledContent {
                addWithClaudeButton
            } label: {
                Text("New skill")
                Text("Claude asks what you want before creating files.")
            }
        }
    }

    private var addWithClaudeButton: some View {
        Button { errorMessage = SkillCatalog.askClaudeToAddSkill(in: baseURL) } label: {
            Label("Add with Claude", systemImage: "plus")
        }
    }

    private func skillRow(_ skill: SkillCatalog.Skill) -> some View {
        LabeledContent {
            HStack(spacing: 4) {
                revealButton("Show in Finder", url: skill.directory)
                moveMenu(for: skill)
                Button(role: .destructive) { pendingDeletion = skill } label: {
                    Label("Delete Every Copy", systemImage: "trash")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Delete every copy")
            }
        } label: {
            Text(skill.name)
            if let description = skill.description, !description.isEmpty {
                Text(description).lineLimit(2)
            }
        }
    }

    private func moveMenu(for skill: SkillCatalog.Skill) -> some View {
        Menu {
            let home = URL(fileURLWithPath: NSHomeDirectory())
            if home.standardizedFileURL.path != baseURL.standardizedFileURL.path {
                Button("Global") { move(skill, to: home) }
            }
            let destinations = app.projects.filter {
                URL(fileURLWithPath: $0.path).standardizedFileURL.path != baseURL.standardizedFileURL.path
            }
            if !destinations.isEmpty { Divider() }
            ForEach(destinations) { project in
                Button(project.name) { move(skill, to: URL(fileURLWithPath: project.path)) }
            }
        } label: {
            Label("Move Skill", systemImage: "arrow.right.circle")
        }
        .labelStyle(.iconOnly)
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Move skill")
    }

    // MARK: Plugins

    private var pluginsSection: some View {
        Section {
            ForEach(filteredPlugins) { plugin in
                LabeledContent {
                    revealButton("Show Plugin in Finder", url: plugin.directory)
                } label: {
                    HStack(spacing: 7) {
                        Text(plugin.name)
                        providerBadge(plugin.provider)
                        if let version = plugin.version {
                            Text(version).font(.caption2.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                    if let description = plugin.description, !description.isEmpty {
                        Text(description).lineLimit(1)
                    }
                }
            }
        } header: {
            Text("Plugins")
        } footer: {
            Text("Installed plugin bundles.")
        }
    }

    // MARK: MCP

    private var connectorsSection: some View {
        Section {
            ForEach(filteredConnectors) { connector in
                LabeledContent {
                    revealButton("Show Configuration in Finder", url: connector.configuration)
                } label: {
                    HStack(spacing: 7) {
                        Text(connector.name)
                        providerBadge(connector.provider)
                    }
                }
            }
        } header: {
            Text("MCP Servers")
        } footer: {
            Text("Servers declared in agent configuration.")
        }
    }

    // MARK: Command-line tools

    private var commandLineToolsSection: some View {
        Section {
            ForEach(filteredCommandLineTools) { tool in
                LabeledContent {
                    HStack(spacing: 8) {
                        Text(tool.origin)
                            .font(.caption2.weight(.semibold)).foregroundStyle(.orange)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(.orange.opacity(0.12), in: Capsule())
                        revealButton("Show Executable in Finder", url: tool.executable)
                    }
                } label: {
                    Text(tool.name)
                    Text(tool.executable.deletingLastPathComponent().path
                        .replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .font(.caption.monospaced()).lineLimit(1)
                }
            }
        } header: {
            Text("Command-line Tools")
        } footer: {
            Text(isGlobal ? "Development CLIs installed directly by you." : "Executables installed inside this project.")
        }
    }

    // MARK: Filtering

    private func matches(_ fields: String?...) -> Bool {
        search.isEmpty || fields.contains { $0?.localizedCaseInsensitiveContains(search) == true }
    }

    private var filteredSkills: [SkillCatalog.Skill] {
        snapshot.skills.filter { matches($0.name, $0.description) }
    }
    private var filteredPlugins: [AgentToolCatalog.Plugin] {
        snapshot.plugins.filter { matches($0.name, $0.description) }
    }
    private var filteredConnectors: [AgentToolCatalog.Connector] {
        snapshot.connectors.filter { matches($0.name) }
    }
    private var filteredCommandLineTools: [AgentToolCatalog.CommandLineTool] {
        snapshot.commandLineTools.filter { matches($0.name, $0.origin) }
    }

    /// Everything in the scope, per category (the segment counts ignore the search).
    private func count(of item: Category) -> Int {
        switch item {
        case .skills: return snapshot.skills.count
        case .plugins: return snapshot.plugins.count
        case .connectors: return snapshot.connectors.count
        case .commandLineTools: return snapshot.commandLineTools.count
        }
    }

    /// What the search leaves of the visible category.
    private var visibleCount: Int {
        switch category {
        case .skills: return filteredSkills.count
        case .plugins: return filteredPlugins.count
        case .connectors: return filteredConnectors.count
        case .commandLineTools: return filteredCommandLineTools.count
        }
    }

    private var searchPrompt: Text {
        switch category {
        case .skills: return Text("Filter skills")
        case .plugins: return Text("Filter plugins")
        case .connectors: return Text("Filter MCP servers")
        case .commandLineTools: return Text("Filter by name or source")
        }
    }

    // MARK: Shared UI/actions

    /// An icon-only Show-in-Finder button; VoiceOver reads `title`, the pointer shows it as help.
    private func revealButton(_ title: LocalizedStringKey, url: URL) -> some View {
        Button { reveal(url) } label: { Label(title, systemImage: "folder") }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help(title)
    }

    @ViewBuilder private func providerBadge(_ provider: AgentToolCatalog.Provider) -> some View {
        switch provider {
        case .codex:
            brandBadge("Codex", asset: "CodexLogo", foreground: .white, background: .black,
                       border: .white.opacity(0.18))
        case .claude:
            brandBadge("Claude", asset: "ClaudeLogo",
                       foreground: Color(red: 1.0, green: 0.66, blue: 0.44),
                       background: Color(red: 0.30, green: 0.13, blue: 0.07),
                       border: Color(red: 0.78, green: 0.34, blue: 0.18).opacity(0.45))
        case .project:
            Label("Project", systemImage: "folder.fill")
                .labelStyle(.titleAndIcon)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(.quaternary, in: Capsule())
        }
    }

    private func brandBadge(
        _ title: String, asset: String, foreground: Color, background: Color, border: Color
    ) -> some View {
        HStack(spacing: 4) {
            Image(asset).renderingMode(.template).resizable().scaledToFit()
                .frame(width: 10, height: 10)
            Text(title)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(foreground)
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(background, in: Capsule())
        .overlay(Capsule().stroke(border, lineWidth: 0.5))
    }

    private var baseURL: URL {
        switch scope {
        case .global: return URL(fileURLWithPath: NSHomeDirectory())
        case .project(let id):
            return app.projects.first(where: { $0.id == id })
                .map { URL(fileURLWithPath: $0.path) }
                ?? URL(fileURLWithPath: NSHomeDirectory())
        }
    }

    private var isGlobal: Bool {
        if case .global = scope { return true }
        return false
    }

    private var scopePath: String {
        baseURL.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    private func reload() {
        snapshot = AgentToolCatalog.snapshot(at: baseURL, global: isGlobal)
    }

    private func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func move(_ skill: SkillCatalog.Skill, to destination: URL) {
        do {
            try SkillCatalog.moveAllCopies(named: skill.name, from: baseURL, to: destination)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete(_ skill: SkillCatalog.Skill) {
        defer { pendingDeletion = nil }
        do {
            try SkillCatalog.removeAllCopies(named: skill.name, at: baseURL)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
