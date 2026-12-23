import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct RootSplitView: View {
    @Environment(AppState.self) private var app
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The "Add Project" open panel — one per window, shared by the sidebar's + and the empty state.
    @State private var importing = false

    var body: some View {
        NavigationSplitView {
            ProjectSidebar(importing: $importing)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } detail: {
            detailTop
                // Toolbar lives on the detail content (not the split-view root) so ToolbarSpacer
                // splits the trailing items into separate Liquid Glass groups — three, the HIG's
                // ceiling: 1) Keep Awake · 2) Open · 3) Doctor + History. Settings isn't here: it lives
                // in the app menu (⌘,), where macOS users look for it.
                .toolbar {
                    ToolbarSpacer(.flexible)
                    ToolbarItem {
                        KeepAwakeMenu()
                    }
                    // The cup draws its own round glass; the toolbar's would be an oval around it.
                    .sharedBackgroundVisibility(.hidden)
                    ToolbarSpacer(.fixed)
                    // Build/worker/dev controls live in the dashboard card (see RunControlButton).
                    ToolbarItem {
                        ProjectOpenGroup()
                    }
                    ToolbarSpacer(.fixed)
                    ToolbarItemGroup {
                        Button { openWindow(id: "doctor") } label: {
                            Label("Doctor", systemImage: "stethoscope")
                        }
                        .help("Have Claude look at processes, memory or a failed project")
                        Button { openWindow(id: "history") } label: {
                            Label("History", systemImage: "clock.arrow.circlepath")
                        }
                        .help("Crashes, restarts, builds and memory pressure")
                    }
                }
        }
        // The window title names what's in it — the selected project — with its live state as the
        // subtitle; the app's own name only when there's nothing selected.
        .navigationTitle(app.selectedProject?.name ?? "Owl Monitor")
        .navigationSubtitle(app.selectedProject.map(subtitle(for:)) ?? "")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.folder],
                      allowsMultipleSelection: true) { app.importProjectFolders($0) }
        // A launch is likely soon after either of these: warm the login-shell PATH in the background
        // now, so pressing Start (or ⌘R) never freezes the window resolving it — see ShellEnvironment.
        .onChange(of: app.selectedProjectID) { ShellEnvironment.prefetch() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            ShellEnvironment.prefetch()
        }
    }

    /// Short live state for the window subtitle: the dev server's state (with its port), else a
    /// serving preview, else a running build; empty when nothing is happening.
    private func subtitle(for project: Project) -> String {
        if let state = app.sessions[project.id]?.state {
            if state.isActive { return state.label }
            // The failure's own message can run to paragraphs — it's in the dashboard's popover.
            if case .failed = state { return String(localized: "Server failed") }
        }
        if let preview = app.previews[project.id]?.state, preview.isActive {
            return String(localized: "Preview · \(preview.label)")
        }
        if app.builds[project.id]?.isRunning == true { return String(localized: "Building…") }
        return ""
    }

    /// The detail stack: the selected project's header card (or the empty state), the GLOBAL
    /// Activity card, and — while something is running — the GLOBAL terminal as another card below,
    /// filling the remaining height. No background of its own: the window's shows through, so the
    /// toolbar's scroll-edge effect separates it from the content.
    @ViewBuilder private var detailTop: some View {
        let showsTerminal = !app.sessions.isEmpty || !app.builds.isEmpty || !app.workers.isEmpty
            || !app.previews.isEmpty || app.systemUnderPressure
            // `hasClaudeShells`, not `processes`: reading `processes` here re-evaluated this whole
            // detail stack on every 2 s sampler tick; the derived flag changes only when a Claude
            // shell actually appears or exits.
            || app.systemSampler.hasClaudeShells
        VStack(spacing: 14) {
            // A ZStack, not a bare `if` in the VStack: while switching projects the outgoing and
            // incoming dashboards briefly coexist, and stacked vertically they'd shove the Activity
            // card down for a frame. Layered, the new one simply fades up over the old.
            ZStack(alignment: .top) {
                if let project = app.selectedProject {
                    // Keyed by project, so switching (sidebar or ⌘1…⌘9) swaps in a fresh card with the
                    // house entrance — otherwise near-identical cards change in place and the switch
                    // is easy to miss.
                    DashboardView(project: project)
                        .id(project.id)
                        .transition(.rise(reduceMotion: reduceMotion))
                } else {
                    noProjectSelected
                        .transition(.rise(reduceMotion: reduceMotion))
                }
            }
            .animation(Motion.state(reduceMotion), value: app.selectedProjectID)
            ActivityView()
            if showsTerminal {
                // The terminal arrives with the first process and leaves with the last.
                GlobalTerminalView()
                    .transition(.rise(reduceMotion: reduceMotion))
            }
        }
        .animation(Motion.region(reduceMotion), value: showsTerminal)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// Empty state for the project slot. With no projects at all the obvious next step is adding
    /// one, so it's offered right here; otherwise the sidebar is where to pick.
    private var noProjectSelected: some View {
        ContentUnavailableView {
            Label("No Project Selected", systemImage: "square.dashed")
        } description: {
            Text(app.projects.isEmpty ? "Add a project folder to start monitoring it."
                                      : "Pick a project in the sidebar.")
        } actions: {
            if app.projects.isEmpty {
                Button("Add Project…") { importing = true }
            }
        }
        // Its natural height, not the whole column: the Activity card stays where it always is.
        .fixedSize(horizontal: false, vertical: true)
        .dmCard()
    }
}

/// Toolbar control for `AppState.sleepGuard`: a round cup whose menu asks how long to keep the Mac from
/// sleeping or dimming its display, so a long build/dev session isn't interrupted. Session-only — always
/// starts off on launch, exactly like `caffeinate`. While it's on, the cup fills in orange and an orange
/// ring around it drains with the time left (a full ring with no deadline). Damián's choice over the
/// native pull-down with its arrow: the ring says at a glance that it's on and for how long.
struct KeepAwakeMenu: View {
    @Environment(AppState.self) private var app

    private static let durations: [(label: LocalizedStringKey, seconds: TimeInterval?)] = [
        ("15 Minutes", 15 * 60),
        ("30 Minutes", 30 * 60),
        ("1 Hour", 60 * 60),
        ("2 Hours", 2 * 60 * 60),
        ("Indefinitely", nil),
    ]

    private static let diameter: CGFloat = 34   // the height of the sibling toolbar buttons

    var body: some View {
        let guardian = app.sleepGuard
        let active = guardian.isActive
        Menu {
            if active {
                Section(Self.statusLine(until: guardian.activeUntil)) {
                    Button("Turn Off") { guardian.disable() }
                }
            }
            Section("Keep Awake For") {
                ForEach(Self.durations.indices, id: \.self) { i in
                    let option = Self.durations[i]
                    Button(option.label) { guardian.enable(for: option.seconds) }
                }
            }
        } label: {
            ZStack {
                if active { ring(activeUntil: guardian.activeUntil, totalDuration: guardian.totalDuration) }
                Image(systemName: active ? "cup.and.saucer.fill" : "cup.and.saucer")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(active ? Color.orange : Color.primary)
            }
            .frame(width: Self.diameter, height: Self.diameter)
            .contentShape(.circle)
            .glassEffect(.regular.interactive(), in: .circle)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)   // the glass circle is the background; the toolbar's own is hidden
        .accessibilityLabel("Keep Awake")
        .accessibilityValue(active ? Self.shortStatus(until: guardian.activeUntil) : String(localized: "Off"))
        .help(active ? Self.statusLine(until: guardian.activeUntil)
                     : String(localized: "Keep the Mac from sleeping or dimming its display"))
    }

    /// The countdown ring: a faint track with the time left over it, draining clockwise from 12 o'clock;
    /// one full ring with no deadline.
    private func ring(activeUntil: Date?, totalDuration: TimeInterval?) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let fraction = SleepGuard.remainingFraction(
                activeUntil: activeUntil, totalDuration: totalDuration, now: context.date)
            ZStack {
                Circle().stroke(Color.orange.opacity(0.25), lineWidth: 2)
                Circle().trim(from: 0, to: fraction ?? 1)
                    .stroke(Color.orange, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .scaleEffect(x: -1, y: 1)
            }
            .padding(1.5)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// "14:30", or "On" with no deadline.
    static func shortStatus(until: Date?) -> String {
        until?.formatted(date: .omitted, time: .shortened) ?? String(localized: "On")
    }

    /// "Keep Awake is on until 14:30", or "… is on until turned off". The deadline rather than a
    /// countdown: it never needs a timer to stay true.
    static func statusLine(until: Date?) -> String {
        guard let until else { return String(localized: "Keep Awake is on until turned off") }
        return String(localized: "Keep Awake is on until \(until.formatted(date: .omitted, time: .shortened))")
    }
}
