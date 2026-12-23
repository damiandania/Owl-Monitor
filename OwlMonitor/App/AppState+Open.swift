import SwiftUI
import AppKit

/// The actions behind the toolbar's open buttons AND the Server menu's keyboard shortcuts — one
/// implementation, so a click and a shortcut can never behave differently.
extension AppState {
    /// Projects grouped the way the sidebar shows them: by the folder the user dropped (`groupRoot`),
    /// else the immediate parent; groups in first-appearance order, projects keeping theirs. One
    /// definition, so the sidebar and ⌘1…⌘9 can never disagree about which project is "3".
    var projectGroups: [(id: String, name: String, projects: [Project])] {
        var order: [String] = []
        var byGroup: [String: [Project]] = [:]
        for p in projects {
            let key = p.groupRoot ?? URL(fileURLWithPath: p.path).deletingLastPathComponent().path
            if byGroup[key] == nil { order.append(key) }
            byGroup[key, default: []].append(p)
        }
        return order.map { (id: $0, name: URL(fileURLWithPath: $0).lastPathComponent, projects: byGroup[$0]!) }
    }

    /// Add the folders picked in an "Add Project…" open panel: each is added if it's a project, else
    /// every project found inside it. Shared by the sidebar's + and the empty detail state.
    func importProjectFolders(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result else { return }
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            addProjects(under: url.path)
            if access { url.stopAccessingSecurityScopedResource() }
        }
    }

    /// The project's live supervised server: dev if it's up, else a running preview (the two are
    /// mutually exclusive per project). nil when nothing is live.
    func activeSession(for project: Project) -> DevSession? {
        if let s = sessions[project.id], s.state.isActive { return s }
        if let p = previews[project.id], p.state.isActive { return p }
        return nil
    }

    /// `http://localhost:<port>/` of the project's live server, or nil when nothing is up.
    func serverURL(for project: Project) -> URL? {
        activeSession(for: project)?.effectivePort.flatMap { URL(string: "http://localhost:\($0)/") }
    }

    func openInBrowser(_ project: Project) {
        guard let url = serverURL(for: project) else { return }
        Self.open(target: url.absoluteString, withAppNamed: settings.browser, fallback: url)
    }

    /// Open `http://localhost:<port>/` in the chosen browser — for a specific server (a preview and the
    /// dev server of one project run on different ports, so "the project's URL" alone can't say which).
    func openInBrowser(port: Int) {
        guard let url = URL(string: "http://localhost:\(port)/") else { return }
        Self.open(target: url.absoluteString, withAppNamed: settings.browser, fallback: url)
    }

    private var editorName: String { settings.editor ?? installedEditors.first ?? "Visual Studio Code" }

    func openInEditor(_ project: Project) {
        Self.open(target: project.path, withAppNamed: editorName, fallback: URL(fileURLWithPath: project.path))
    }

    /// Open one file (e.g. a skill's SKILL.md) in the editor chosen in Settings.
    func openInEditor(file url: URL) {
        Self.open(target: url.path, withAppNamed: editorName, fallback: url)
    }

    func openInFinder(_ project: Project) {
        NSWorkspace.shared.open(URL(fileURLWithPath: project.path))
    }

    /// Put the live server's URL on the clipboard. Returns whether there was one to copy.
    @discardableResult
    func copyServerURL(_ project: Project) -> Bool {
        guard let url = serverURL(for: project) else { return false }
        NSPasteboard.copy(url.absoluteString)
        return true
    }

    /// Clear the selected terminal tab's on-screen log (⌘K). The tab id encodes which runner it shows
    /// (`s:`/`p:`/`w:`/`b:` + project id); the Claude and pressure tabs have no log of their own.
    func clearSelectedTerminal() {
        guard let tab = selectedTerminalID else { return }
        for p in projects {
            switch tab {
            case "s:\(p.id)": sessions[p.id]?.clearLog()
            case "p:\(p.id)": previews[p.id]?.clearLog()
            case "w:\(p.id)": workers[p.id]?.clearLog()
            case "b:\(p.id)": builds[p.id]?.clearLog()
            default: continue
            }
            return
        }
    }

    /// `open -a <app> <target>`, falling back to the system default handler when no app is set, the
    /// launch fails, OR `open` exits non-zero. That last case is the one that bites: `run()` only
    /// throws if `/usr/bin/open` itself can't start, so a configured browser or editor that isn't
    /// installed used to fail silently — `open` reported it on exit and nothing opened at all.
    static func open(target: String, withAppNamed appName: String?, fallback: URL) {
        guard let appName, !appName.isEmpty else { NSWorkspace.shared.open(fallback); return }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-a", appName, target]
        task.standardError = FileHandle.nullDevice
        task.terminationHandler = { proc in
            guard proc.terminationStatus != 0 else { return }
            DispatchQueue.main.async { NSWorkspace.shared.open(fallback) }
        }
        do { try task.run() } catch { NSWorkspace.shared.open(fallback) }
    }
}
