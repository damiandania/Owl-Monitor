import SwiftUI
import AppKit

/// Settings ▸ AI Tools. Two jobs:
/// - **Owl Monitor**: what an agent needs to drive this app — the `owl-monitor` CLI, the Claude Code
///   hook that routes dev servers here, the commands agents run, and the activity / error logs.
/// - An inventory of the skills, plugins, MCP servers and command-line tools available globally or
///   in one project. Read-only except the skill actions (open, show, move, move to the Trash, add
///   with Claude).
///
/// macOS patterns, not custom chrome: a segmented category switcher in a bar under the toolbar;
/// lists with selection, a context menu, double-click and the Delete key (no rows of tiny icon
/// buttons); `+` / `−` and the selection's actions in a bottom bar; sections instead of per-row
/// provider badges; a system search field for the lists; `ContentUnavailableView` when there's
/// nothing to show; a grouped `Form` for the setup. Nothing goes in the window toolbar.
struct AgentToolsSettings: View {
    @Environment(AppState.self) private var app
    @AppStorage("aiToolsCategory") private var storedCategory = Category.owlMonitor.rawValue
    @State private var scope: Scope = .global
    @State private var snapshot = AgentToolCatalog.Snapshot()
    @State private var selection = Set<String>()
    @State private var errorMessage: String?
    @State private var search = ""
    @State private var setupRefresh = 0

    private enum Scope: Hashable { case global, project(Project.ID) }

    private enum Category: String, CaseIterable, Identifiable {
        case owlMonitor, skills, plugins, connectors, commandLineTools
        var id: String { rawValue }
        var title: String {
            switch self {
            case .owlMonitor: "Owl Monitor"
            case .skills: "Skills"
            case .plugins: "Plugins"
            case .connectors: "MCP"
            case .commandLineTools: "CLIs"
            }
        }
    }

    private var category: Category { Category(rawValue: storedCategory) ?? .owlMonitor }
    private var isInventory: Bool { category != .owlMonitor }

    var body: some View {
        content
            // Everything lives in the pane, nothing in the window toolbar: a toolbar item adds a
            // second toolbar row in the Settings window, which pushed the sidebar (and the logo) down
            // only on this pane. Like System Settings, every pane keeps the same chrome.
            .safeAreaBar(edge: .top) { topBar }
            .navigationTitle("AI Tools")
            .onAppear(perform: reload)
            .onChange(of: scope) { selection = []; reload() }
            .onChange(of: storedCategory) { selection = []; search = "" }
            .onChange(of: app.projects) {
                if case .project(let id) = scope, !app.projects.contains(where: { $0.id == id }) {
                    scope = .global
                } else {
                    reload()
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

    // MARK: Chrome

    /// The category switcher, and for the inventory a filter row: which scope, search, refresh.
    private var topBar: some View {
        VStack(spacing: 8) {
            Picker("Category", selection: $storedCategory) {
                ForEach(Category.allCases) { item in
                    Text(verbatim: item == .owlMonitor ? item.title : "\(item.title) \(count(of: item))")
                        .tag(item.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            if isInventory {
                HStack(spacing: 8) {
                    Picker("Scope", selection: $scope) {
                        Label("Global", systemImage: "globe").tag(Scope.global)
                        Divider()
                        ForEach(app.projects) { project in
                            Label(project.name, systemImage: "folder").tag(Scope.project(project.id))
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                    .help("Show the tools available everywhere, or in one project")
                    SearchField(text: $search, prompt: searchPrompt)
                        .frame(maxWidth: 280)
                    Spacer(minLength: 0)
                    Button(action: reload) {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .keyboardShortcut("r")
                    .help("Refresh (⌘R)")
                }
                .padding(.horizontal, 20)
            }
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder private var content: some View {
        if category == .owlMonitor {
            AgentSetupForm(refreshToken: setupRefresh)
        } else if count(of: category) == 0 {
            emptyState
        } else if visibleCount == 0 {
            ContentUnavailableView.search(text: search)
        } else {
            inventoryList
                .listStyle(.inset)
                .safeAreaBar(edge: .bottom) { bottomBar }
        }
    }

    @ViewBuilder private var emptyState: some View {
        switch category {
        case .skills:
            ContentUnavailableView {
                Label("No Skills", systemImage: "puzzlepiece.extension")
            } description: {
                Text("No skills in \(scopePath).")
            } actions: {
                Button("Add with Claude…", action: addSkill)
            }
        case .plugins:
            ContentUnavailableView("No Plugins", systemImage: "shippingbox",
                                   description: Text("No Claude or Codex plugins are installed in \(scopePath)."))
        case .connectors:
            ContentUnavailableView("No MCP Servers", systemImage: "network.slash",
                                   description: Text("No agent configuration in \(scopePath) declares an MCP server."))
        case .commandLineTools, .owlMonitor:
            ContentUnavailableView("No Command-Line Tools", systemImage: "terminal",
                                   description: Text(isGlobal
                                       ? "No command-line tools found on your PATH."
                                       : "This project has no executables in node_modules/.bin, .venv/bin or bin."))
        }
    }

    // MARK: Lists

    @ViewBuilder private var inventoryList: some View {
        switch category {
        case .skills:
            List(selection: $selection) {
                Section {
                    ForEach(filteredSkills) { SkillRow(skill: $0) }
                } header: {
                    Text(isGlobal ? "Skills every project sees" : "Skills in this project")
                }
            }
            .contextMenu(forSelectionType: String.self) { ids in
                skillMenu(for: skills(ids))
            } primaryAction: { ids in
                skills(ids).forEach { app.openInEditor(file: $0.file) }
            }
            .onDeleteCommand { if !selectedSkills.isEmpty { trash(selectedSkills) } }
        case .plugins:
            List(selection: $selection) {
                ForEach(buckets(filteredPlugins, by: \.provider.rawValue)) { bucket in
                    Section(bucket.name) {
                        ForEach(bucket.items) { PluginRow(plugin: $0) }
                    }
                }
            }
            .contextMenu(forSelectionType: String.self) { ids in
                revealMenu(urls(for: ids))
            } primaryAction: { ids in reveal(urls(for: ids)) }
        case .connectors:
            List(selection: $selection) {
                ForEach(buckets(filteredConnectors, by: \.provider.rawValue)) { bucket in
                    Section(bucket.name) {
                        ForEach(bucket.items) { ConnectorRow(connector: $0) }
                    }
                }
            }
            .contextMenu(forSelectionType: String.self) { ids in
                if let url = urls(for: ids).first {
                    Button("Open Configuration") { app.openInEditor(file: url) }
                }
                revealMenu(urls(for: ids))
            } primaryAction: { ids in urls(for: ids).forEach { app.openInEditor(file: $0) } }
        case .commandLineTools, .owlMonitor:
            List(selection: $selection) {
                ForEach(buckets(filteredCommandLineTools, by: \.family)) { bucket in
                    Section(bucket.name) {
                        ForEach(bucket.items) { ToolRow(tool: $0) }
                    }
                }
            }
            .contextMenu(forSelectionType: String.self) { ids in
                if ids.count == 1, let tool = snapshot.commandLineTools.first(where: { ids.contains($0.id) }) {
                    Button("Copy Path") { copy(tool.executable.path) }
                }
                revealMenu(urls(for: ids))
            } primaryAction: { ids in reveal(urls(for: ids)) }
        }
    }

    /// The list's own actions: `+` / `−` for skills, then Show in Finder and Move To for the
    /// selection, and what the list holds on the right.
    private var bottomBar: some View {
        HStack(spacing: 4) {
            if category == .skills {
                Button(action: addSkill) {
                    Label("Add with Claude", systemImage: "plus")
                }
                .help("Add a skill with Claude")
                Button(role: .destructive) { trash(selectedSkills) } label: {
                    Label("Move to Trash", systemImage: "minus")
                }
                .disabled(selectedSkills.isEmpty)
                .help("Move the selected skills to the Trash")
                Divider().frame(height: 16).padding(.horizontal, 4)
            }
            Button { reveal(urls(for: selection)) } label: {
                Label("Show in Finder", systemImage: "folder")
            }
            .disabled(selection.isEmpty)
            .help("Show in Finder")
            if category == .skills {
                Menu {
                    moveTargets(for: selectedSkills)
                } label: {
                    Label("Move To", systemImage: "arrow.right.circle")
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(selectedSkills.isEmpty)
                .help("Move the selected skills to another project, or make them global")
            }
            Spacer(minLength: 12)
            Text(listSummary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var listSummary: String {
        if !selection.isEmpty {
            return String(localized: "\(selection.count) selected")
        }
        if !search.isEmpty {
            return String(localized: "\(visibleCount) of \(count(of: category))")
        }
        return scopePath
    }

    // MARK: Skill actions

    @ViewBuilder private func skillMenu(for skills: [SkillCatalog.Skill]) -> some View {
        if skills.isEmpty {
            Button("Add with Claude…", action: addSkill)
        } else {
            Button(skills.count == 1 ? "Open SKILL.md" : "Open SKILL.md Files") {
                skills.forEach { app.openInEditor(file: $0.file) }
            }
            Button("Show in Finder") { reveal(skills.map(\.directory)) }
            Menu("Move To") { moveTargets(for: skills) }
            Divider()
            Button("Move to Trash", role: .destructive) { trash(skills) }
        }
    }

    @ViewBuilder private func moveTargets(for skills: [SkillCatalog.Skill]) -> some View {
        let destinations = app.projects.filter {
            URL(fileURLWithPath: $0.path).standardizedFileURL.path != baseURL.standardizedFileURL.path
        }
        if !isGlobal {
            Button("Global") { move(skills, to: URL(fileURLWithPath: NSHomeDirectory())) }
            if !destinations.isEmpty { Divider() }
        }
        ForEach(destinations) { project in
            Button(project.name) { move(skills, to: URL(fileURLWithPath: project.path)) }
        }
    }

    private func addSkill() {
        errorMessage = SkillCatalog.askClaudeToAddSkill(in: baseURL)
    }

    private func move(_ skills: [SkillCatalog.Skill], to destination: URL) {
        do {
            for skill in skills {
                try SkillCatalog.moveAllCopies(named: skill.name, from: baseURL, to: destination)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        selection = []
        reload()
    }

    private func trash(_ skills: [SkillCatalog.Skill]) {
        // No confirmation: the Trash is the undo (put it back from Finder), per docs/DESIGN.md §5.5.
        defer { selection = []; reload() }
        do {
            for skill in skills { try SkillCatalog.removeAllCopies(named: skill.name, at: baseURL) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Selection helpers

    private func skills(_ ids: Set<String>) -> [SkillCatalog.Skill] {
        snapshot.skills.filter { ids.contains($0.id) }
    }

    private var selectedSkills: [SkillCatalog.Skill] {
        category == .skills ? skills(selection) : []
    }

    /// The files behind the selected rows of the visible list, for Show in Finder.
    private func urls(for ids: Set<String>) -> [URL] {
        switch category {
        case .skills: return skills(ids).map(\.directory)
        case .plugins: return snapshot.plugins.filter { ids.contains($0.id) }.map(\.directory)
        case .connectors:
            // Several servers can share one configuration file: reveal it once.
            var seen = Set<URL>()
            return snapshot.connectors.filter { ids.contains($0.id) }.map(\.configuration)
                .filter { seen.insert($0).inserted }
        case .commandLineTools: return snapshot.commandLineTools.filter { ids.contains($0.id) }.map(\.executable)
        case .owlMonitor: return []
        }
    }

    @ViewBuilder private func revealMenu(_ urls: [URL]) -> some View {
        if !urls.isEmpty {
            Button("Show in Finder") { reveal(urls) }
        }
    }

    // MARK: Filtering and grouping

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

    /// Rows grouped into sections, the biggest group first.
    private func buckets<T: Identifiable>(_ items: [T], by key: (T) -> String) -> [Bucket<T>] {
        Dictionary(grouping: items, by: key)
            .map { Bucket(name: $0.key, items: $0.value) }
            .sorted { $0.items.count != $1.items.count ? $0.items.count > $1.items.count : $0.name < $1.name }
    }

    /// Everything in the scope, per category (the segment counts ignore the search).
    private func count(of item: Category) -> Int {
        switch item {
        case .owlMonitor: return 0
        case .skills: return snapshot.skills.count
        case .plugins: return snapshot.plugins.count
        case .connectors: return snapshot.connectors.count
        case .commandLineTools: return snapshot.commandLineTools.count
        }
    }

    /// What the search leaves of the visible category.
    private var visibleCount: Int {
        switch category {
        case .owlMonitor: return 0
        case .skills: return filteredSkills.count
        case .plugins: return filteredPlugins.count
        case .connectors: return filteredConnectors.count
        case .commandLineTools: return filteredCommandLineTools.count
        }
    }

    private var searchPrompt: String {
        switch category {
        case .skills: return String(localized: "Filter skills")
        case .plugins: return String(localized: "Filter plugins")
        case .connectors: return String(localized: "Filter MCP servers")
        case .commandLineTools, .owlMonitor: return String(localized: "Filter by name or source")
        }
    }

    // MARK: Scope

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

    private var scopeName: String {
        if case .project(let id) = scope, let project = app.projects.first(where: { $0.id == id }) {
            return project.name
        }
        return String(localized: "your home folder")
    }

    private var scopePath: String {
        baseURL.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    // MARK: Actions

    private func reload() {
        snapshot = AgentToolCatalog.snapshot(at: baseURL, global: isGlobal)
        setupRefresh += 1
    }

    private func reveal(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

// MARK: - Rows

private struct Bucket<T: Identifiable>: Identifiable {
    let name: String
    let items: [T]
    var id: String { name }
}

private extension AgentToolCatalog.CommandLineTool {
    /// "Homebrew · automake" → "Homebrew": the section the tool is listed under.
    var family: String { origin.components(separatedBy: " · ").first ?? origin }
    /// "Homebrew · automake" → "automake", when it says more than the tool's own name.
    var detail: String? {
        let parts = origin.components(separatedBy: " · ")
        guard parts.count > 1, parts[1] != name else { return nil }
        return parts[1]
    }
}

private struct SkillRow: View {
    let skill: SkillCatalog.Skill

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(skill.name).fontWeight(.medium)
                if let description = skill.description, !description.isEmpty {
                    Text(description)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                ForEach(skill.mirrors, id: \.self) { AgentTag(source: $0) }
            }
        }
        .padding(.vertical, 3)
        .help(skill.description ?? skill.name)
    }
}

private struct PluginRow: View {
    let plugin: AgentToolCatalog.Plugin

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(plugin.name).fontWeight(.medium)
                if let version = plugin.version {
                    Text(version)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            if let description = plugin.description, !description.isEmpty {
                Text(description)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 3)
        .help(plugin.description ?? plugin.name)
    }
}

private struct ConnectorRow: View {
    let connector: AgentToolCatalog.Connector

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(connector.name).fontWeight(.medium)
            Text(connector.configuration.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.vertical, 3)
    }
}

private struct ToolRow: View {
    let tool: AgentToolCatalog.CommandLineTool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tool.name).fontWeight(.medium)
                Text(tool.executable.deletingLastPathComponent().path
                    .replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if let detail = tool.detail {
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Which agent sees a skill: a small, quiet tag (the agent's mark and name), so the description stays
/// the row's focus.
private struct AgentTag: View {
    let source: String   // ".claude", ".codex", ".agents"

    var body: some View {
        HStack(spacing: 3) {
            switch source {
            case ".claude": mark("ClaudeLogo")
            case ".codex": mark("CodexLogo")
            default: Image(systemName: "person.2").imageScale(.small)
            }
            Text(verbatim: title)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(.quaternary, in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title))
    }

    private var title: String {
        switch source {
        case ".claude": "Claude"
        case ".codex": "Codex"
        default: "Agents"
        }
    }

    private func mark(_ asset: String) -> some View {
        Image(asset).renderingMode(.template).resizable().scaledToFit().frame(width: 9, height: 9)
    }
}

/// The system search field (`NSSearchField`) for a pane's own filter row: `.searchable` would put it
/// in the window toolbar, which the Settings window must not grow.
private struct SearchField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.delegate = context.coordinator
        field.sendsSearchStringImmediately = true
        field.placeholderString = prompt
        field.controlSize = .regular
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        if field.stringValue != text { field.stringValue = text }
        field.placeholderString = prompt
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            text.wrappedValue = field.stringValue
        }
    }
}

// MARK: - Owl Monitor setup

/// AI Tools ▸ Owl Monitor: the CLI, the Claude Code hook, the commands agents run, and the logs they
/// read — everything an agent needs to drive this app, in one place.
private struct AgentSetupForm: View {
    let refreshToken: Int
    @State private var cli = CLIInstaller.status
    @State private var cliError: String?
    @State private var hookInstalled = ClaudeHookInstaller.isInstalled
    @State private var hookError: String?
    @State private var activityCount = 0
    @State private var errorCount = 0
    @State private var lastError: ActivityRecord?
    @State private var copied = false

    private static let appVersion =
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "?"

    private struct Command {
        let command: String
        let summary: LocalizedStringKey
    }

    private static let commands: [Command] = [
        Command(command: "owl-monitor up --wait", summary: "Start the dev server, wait until it answers"),
        Command(command: "owl-monitor build", summary: "Build, then restart what it stopped"),
        Command(command: "owl-monitor status --json", summary: "Every project: state, URL, last change"),
        Command(command: "owl-monitor logs --build", summary: "The whole output of the last build"),
        Command(command: "owl-monitor activity", summary: "What Owl Monitor did, and why"),
        Command(command: "owl-monitor errors", summary: "Only the failures"),
    ]

    var body: some View {
        Form {
            cliSection
            hookSection
            commandsSection
            logSection
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
        .onChange(of: refreshToken) { refresh() }
    }

    // MARK: CLI

    private var cliSection: some View {
        Section {
            LabeledContent {
                switch cli {
                case .linked:
                    Button("Uninstall", role: .destructive) { runCLI(CLIInstaller.uninstall) }
                case .missing:
                    Button("Install") { runCLI(CLIInstaller.install) }
                        .buttonStyle(.borderedProminent)
                case .copy, .otherLink:
                    Button("Replace with Link") { runCLI(CLIInstaller.install) }
                        .buttonStyle(.borderedProminent)
                }
            } label: {
                Text(verbatim: "owl-monitor")
                cliStatus
            }
            if cli == .linked && !CLIInstaller.isOnPATH {
                Label("`~/.local/bin` isn't on your PATH. Add it so terminals find `owl-monitor`.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            if let cliError {
                Label(cliError, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            }
        } header: {
            Text("Command-line tool")
        } footer: {
            Text("Agents and terminals drive Owl Monitor with `owl-monitor`. It's a link in `~/.local/bin` to the copy inside this app, so it's always the same version as the app.")
        }
    }

    @ViewBuilder private var cliStatus: some View {
        switch cli {
        case .linked:
            Label("Installed in ~/.local/bin · version \(Self.appVersion)", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .copy:
            Label("A separate copy, which may not match this app", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        case .otherLink(let destination):
            Label("Points to another copy: \(destination.replacingOccurrences(of: NSHomeDirectory(), with: "~"))",
                  systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        case .missing:
            Label("Not installed", systemImage: "circle")
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Hook

    private var hookSection: some View {
        Section {
            LabeledContent {
                if hookInstalled {
                    Button("Uninstall", role: .destructive) { runHook(ClaudeHookInstaller.uninstall) }
                } else {
                    Button("Install") { runHook(ClaudeHookInstaller.install) }
                        .buttonStyle(.borderedProminent)
                }
            } label: {
                Text("Route dev servers through Owl Monitor")
                Label(hookInstalled ? "Installed" : "Not installed",
                      systemImage: hookInstalled ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(hookInstalled ? Color.green : .secondary)
            }
            if let hookError {
                Label(hookError, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            }
        } header: {
            Text("Claude Code")
        } footer: {
            Text("Claude Code sessions that try `npm run dev`, `nuxt dev` or a build are stopped and told to use `owl-monitor`, so every server runs here. Adds a PreToolUse hook to `~/.claude/settings.json`.")
        }
    }

    // MARK: Commands

    private var commandsSection: some View {
        Section {
            ForEach(Self.commands, id: \.command) { item in
                LabeledContent {
                    Text(item.summary).foregroundStyle(.secondary)
                } label: {
                    Text(verbatim: item.command)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                }
            }
        } header: {
            Text("What agents run")
        } footer: {
            HStack(alignment: .firstTextBaseline) {
                Text("Paste the instructions into a project's AGENTS.md or CLAUDE.md so its agents use Owl Monitor. `owl-monitor --help` lists every command.")
                Spacer(minLength: 12)
                Button(copied ? "Copied" : "Copy Instructions", action: copyInstructions)
                    .fixedSize()
            }
        }
    }

    private func copyInstructions() {
        let text = """
        ## Dev servers and builds: Owl Monitor
        Run dev servers and builds through the `owl-monitor` CLI, never `npm run dev` or `npm run build` directly:
        - `owl-monitor up --wait` — start this project's dev server; prints the URL once it answers.
        - `owl-monitor build` — build it; ✅/❌ and a non-zero exit on failure. `owl-monitor logs --build` prints the whole error.
        - `owl-monitor status --json` — state, port, ready, url, lastError and lastChange of every project.
        - `owl-monitor restart` after changing the config or `.env`.
        - `owl-monitor activity .` — why this project's server started, stopped or restarted. `owl-monitor errors` — failures only.
        - `owl-monitor --help` for everything else.
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    // MARK: Logs

    private var logSection: some View {
        Section {
            LabeledContent("Activity") {
                Text("\(activityCount) of \(ActivityLog.limit) records")
            }
            LabeledContent("Errors") {
                if errorCount == 0 {
                    Label("None", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Text("\(errorCount) of \(ActivityLog.limit) records")
                }
            }
            if let lastError {
                LabeledContent {
                    Text(ActivityLog.stamp(lastError.date))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                } label: {
                    Text("Last error")
                    Text(lastError.project.map { "\($0) · \(lastError.message)" } ?? lastError.message)
                        .lineLimit(2)
                }
            }
        } header: {
            Text("Activity log")
        } footer: {
            HStack(alignment: .firstTextBaseline) {
                Text("What Owl Monitor did and why — every start, stop and restart with its cause — and its errors, the newest \(ActivityLog.limit) of each. Agents read them with `owl-monitor activity` and `owl-monitor errors`.")
                Spacer(minLength: 12)
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([ActivityLog.activityURL])
                }
                .fixedSize()
            }
        }
    }

    // MARK: Actions

    private func refresh() {
        cli = CLIInstaller.status
        hookInstalled = ClaudeHookInstaller.isInstalled
        AppLog.shared.flush()
        activityCount = ActivityLog.read(ActivityLog.activityURL).count
        let errors = ActivityLog.read(ActivityLog.errorsURL)
        errorCount = errors.count
        lastError = errors.last
    }

    private func runCLI(_ action: () throws -> Void) {
        do { try action(); cliError = nil } catch { cliError = error.localizedDescription }
        cli = CLIInstaller.status
    }

    private func runHook(_ action: () throws -> Void) {
        do { try action(); hookError = nil } catch { hookError = error.localizedDescription }
        hookInstalled = ClaudeHookInstaller.isInstalled
    }
}
