import SwiftUI
import AppKit

@main
struct OwlMonitorApp: App {
    @State private var appState = AppState()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    // Notifications are wired in AppState.init (Notifier.attach): delegate, categories, authorization.

    var body: some Scene {
        // Single main window (not a WindowGroup): "Open Window" focuses the existing one
        // instead of spawning duplicates.
        Window("Owl Monitor", id: "main") {
            RootSplitView()
                .environment(appState)
                .environment(\.locale, appState.uiLocale)
                .frame(minWidth: 800, minHeight: 600)
                // Hand the shared AppState to the AppDelegate so the always-visible quota HUD (a
                // detached AppKit panel) can build the same menu the old MenuBarExtra showed.
                .onAppear { delegate.attach(appState: appState) }
        }
        .commands {
            AddProjectCommand(app: appState)
            SidebarCommands()          // View ▸ Show/Hide Sidebar
            ViewCommands()
            ServerCommands(app: appState)
            WindowCommands()
        }

        // The menu-bar item (MenuBarExtra) is gone: macOS hides menu-bar icons behind the notch, so
        // its role — the constellation status glyph + the controls menu — now lives in the always-
        // visible quota HUD beside the notch (see QuotaHUD / AppDelegate).

        // The real `Settings` scene: Owl Monitor ▸ Settings… with ⌘, for free, minimize/zoom dimmed
        // as the HIG asks, and the title follows the visible pane (each pane's `navigationTitle`).
        // Open it from code with `@Environment(\.openSettings)` or a `SettingsLink`.
        Settings {
            AppSettingsView().environment(appState).environment(\.locale, appState.uiLocale)
        }
        .defaultSize(width: 960, height: 660)
        .windowResizability(.contentMinSize)

        // Doctor and History are real windows (native title bar + traffic-light close button). Their
        // automatic Window-menu entries are replaced by "Doctor…" / "History…" (`WindowCommands`).
        Window("Doctor", id: "doctor") {
            DoctorSheet().environment(appState).environment(\.locale, appState.uiLocale)
        }
        .defaultSize(width: 900, height: 620)
        .windowResizability(.contentMinSize)
        .commandsRemoved()

        Window("History", id: "history") {
            HistoryView().environment(appState).environment(\.locale, appState.uiLocale)
        }
        .defaultSize(width: 480, height: 640)
        .windowResizability(.contentMinSize)
        .commandsRemoved()
    }
}

/// View ▸ Show/Hide Processes and Charts: the menu twins of the Activity card's two disclosures, sharing
/// their remembered state.
struct ViewCommands: Commands {
    static let processesKey = "activityProcessesShown"
    static let chartsKey = "activityChartsShown"
    @AppStorage(Self.processesKey) private var processesShown = true
    @AppStorage(Self.chartsKey) private var chartsShown = false

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Button(processesShown ? "Hide Processes" : "Show Processes") { processesShown.toggle() }
            Button(chartsShown ? "Hide Charts" : "Show Charts") { chartsShown.toggle() }
            Divider()
        }
    }
}

/// File ▸ Add Project… — the menu twin of the sidebar toolbar's + button (every toolbar item is
/// also a menu command). Same import as the sidebar's file importer: a folder that is a project is
/// added, any other folder is scanned for the projects inside it.
struct AddProjectCommand: Commands {
    let app: AppState

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add Project…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.allowsMultipleSelection = true
                panel.prompt = String(localized: "Add")
                guard panel.runModal() == .OK else { return }
                for url in panel.urls { app.addProjects(under: url.path) }
            }
        }
    }
}

/// Window ▸ Doctor… / History… — the menu twins of the main toolbar's Doctor and History buttons.
/// They replace the entries SwiftUI adds for each `Window` scene (removed with `.commandsRemoved()`)
/// so the labels can end in "…" like every command that opens a window.
struct WindowCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .windowArrangement) {
            Button("Doctor…") { openWindow(id: "doctor") }
            Button("History…") { openWindow(id: "history") }
        }
    }
}

/// The Server menu: every run action for the selected project, with keyboard shortcuts. The app had
/// none before — every start, stop, build or open meant reaching for the mouse. Items act on the
/// sidebar's selection and disable themselves when they can't apply. Keep Awake sits here too: it's
/// the toolbar cup's menu twin, and what it protects is a long dev or build session.
///
/// Each action re-reads `app.selectedProject` WHEN IT RUNS rather than capturing the value the menu
/// was built with: the titles and enabled states are best-effort, but a stale capture would make ⌘R
/// restart a project that's no longer selected. Every action is also a safe no-op when it doesn't
/// apply, so a menu that lags a state change can't do harm.
struct ServerCommands: Commands {
    let app: AppState

    var body: some Commands {
        CommandMenu("Server") {
            let project = app.selectedProject
            let devUp = project.map { app.sessions[$0.id]?.state.isActive == true } ?? false
            let live = project.flatMap { app.activeSession(for: $0) } != nil
            let building = project.flatMap { app.builds[$0.id]?.isRunning } ?? false

            Button(devUp ? "Restart" : "Start") {
                guard let p = app.selectedProject else { return }
                if let s = app.sessions[p.id], s.state.isActive { s.recycle(cause: "Restart from the Server menu") } else { app.launch(p) }
            }
            .keyboardShortcut("r")
            .disabled(project == nil)

            Button("Stop") {
                guard let p = app.selectedProject else { return }
                app.stop(p)
                app.stopPreview(p)   // dev and preview are mutually exclusive — stop whichever runs
            }
            .keyboardShortcut(".")
            .disabled(!live)

            // Hand RAM back in one go: stop every server except the one you're working on.
            let others = app.otherLiveServerCount(keeping: project)
            Button {
                app.stopOtherServers(keeping: app.selectedProject)
            } label: {
                // Separate keys (not one interpolated string) so each language gets a real sentence.
                switch others {
                case 0: Text("Stop Other Servers")
                case 1: Text("Stop 1 Other Server")
                default: Text("Stop \(others) Other Servers")
                }
            }
            .keyboardShortcut(".", modifiers: [.command, .option])
            .disabled(others == 0)

            Divider()

            Button("Build") { if let p = app.selectedProject { app.runBuild(p) } }
                .keyboardShortcut("b")
                .disabled(project?.buildCommand == nil || building)

            Button("Preview Production Build") { if let p = app.selectedProject { app.startPreview(p) } }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(project?.previewCommand == nil)

            Divider()

            Button("Open in Browser") { if let p = app.selectedProject { app.openInBrowser(p) } }
                .keyboardShortcut("o", modifiers: [.command, .shift])   // ⌘O means Open everywhere
                .disabled(!live)

            Button("Copy URL") { if let p = app.selectedProject { app.copyServerURL(p) } }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(!live)

            Button("Open in Editor") { if let p = app.selectedProject { app.openInEditor(p) } }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(project == nil)

            Button("Open in Finder") { if let p = app.selectedProject { app.openInFinder(p) } }
                .disabled(project == nil)

            Divider()

            Button("Clear Log") { app.clearSelectedTerminal() }
                .keyboardShortcut("k")

            Divider()

            // The menu twin of the toolbar's Keep Awake cup — same `SleepGuard`, same durations.
            // Turn Off is dimmed, not hidden, while the guard is off (HIG: dim unavailable items), like
            // Stop above; `disable()` is a no-op when nothing is held.
            Menu("Keep Awake") {
                Button("Turn Off") { app.sleepGuard.disable() }
                    .disabled(!app.sleepGuard.isActive)
                Divider()
                Button("15 Minutes") { app.sleepGuard.enable(for: 15 * 60) }
                Button("30 Minutes") { app.sleepGuard.enable(for: 30 * 60) }
                Button("1 Hour") { app.sleepGuard.enable(for: 60 * 60) }
                Button("2 Hours") { app.sleepGuard.enable(for: 2 * 60 * 60) }
                Button("Indefinitely") { app.sleepGuard.enable(for: nil) }
            }

            Divider()

            // ⌘1…⌘9 in sidebar order (AppState.projectGroups), so "3" is the third row you see.
            let ordered = app.projectGroups.flatMap(\.projects)
            ForEach(Array(ordered.prefix(9).enumerated()), id: \.element.id) { index, p in
                Button(p.name) { app.selectedProjectID = p.id }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
            }
        }
    }
}

/// Hosts the always-visible quota HUD (a floating panel beside the notch). Kept in an AppDelegate
/// because it's a plain AppKit window with no place in the SwiftUI scene graph, and it must come up
/// once at launch and live for the whole app session.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let claudeQuota = ClaudeQuotaMonitor()
    private let gptQuota = CodexQuotaMonitor()
    private var quotaHUD: QuotaHUDController?
    private var menuBarItem: MenuBarStatusController?
    private weak var appState: AppState?

    /// Called once from the main window's `onAppear` with the app's shared state — the HUD needs it to
    /// build the controls menu. Guarded so a window reopen doesn't spawn a second HUD.
    func attach(appState: AppState) {
        guard quotaHUD == nil else { return }
        self.appState = appState
        appState.claudeQuota = claudeQuota
        appState.codexQuota = gptQuota
        // One continuous notch bar: project-status icons (left) + notch + quota readout (right).
        quotaHUD = QuotaHUDController(claudeQuota: claudeQuota, gptQuota: gptQuota, appState: appState)
        // With an external display the notch bar would sit over the built-in notch, so the same info
        // moves to one grouped menu-bar item; the notch bar returns when the notched screen is alone.
        menuBarItem = MenuBarStatusController(claudeQuota: claudeQuota, gptQuota: gptQuota, appState: appState)
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.applyDisplayMode() } }
        appState.statusDisplayDidChange = { [weak self] in self?.applyDisplayMode() }
        applyDisplayMode()
    }

    private func applyDisplayMode() {
        let external = NSScreen.screens.contains { !$0.hasNotch }
        guard let settings = appState?.settings else { return }
        quotaHUD?.setActive(!external && settings.showNotchBar)
        menuBarItem?.setActive(external && settings.showMenuBarItem)
    }
}
