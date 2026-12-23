import SwiftUI

/// Global terminal panel: one tab per live run-control across ALL projects (dev, worker, build,
/// preview, … — straight from `AppState.runControls`, so a new process type appears automatically),
/// plus a yellow "System Pressure" tab when the machine is stuck. Each tab is "icon + project name +
/// status dot / ✕ on hover".
struct GlobalTerminalView: View {
    @Environment(AppState.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Identity of each tab's glass, so tabs arriving and leaving morph in and out of their
    /// neighbours instead of popping.
    @Namespace private var tabGlass
    /// The Claude shell waiting for a yes before it's stopped: Owl Monitor didn't start it.
    @State private var pendingKill: ProcessRow?

    private enum Tab: Identifiable {
        case control(RunControl)
        case claude(ProcessRow)
        case pressure
        var id: String {
            switch self {
            case .control(let c): c.tabID
            case .claude(let r): "claude:\(r.id)"
            case .pressure: "pressure"
            }
        }
    }

    private var tabs: [Tab] {
        var controls = app.projects.flatMap { app.runControls(for: $0) }.filter(\.isLive)
        controls.sort { ($0.projectName, $0.rank) < ($1.projectName, $1.rank) }
        var result: [Tab] = controls.map { .control($0) }
        // Claude Code's own shells/monitors get their own tabs (rightmost), each closeable — like a
        // terminal tab, but the "log" is the command/script it's running (its stdout isn't ours to
        // tap). `claudeShells` (not `processes`) so the tab strip re-evaluates only when a shell
        // appears/exits, not on every 2 s metrics tick.
        result += app.systemSampler.claudeShells.map { .claude($0) }
        // The pressure tab is an alert — always first (leftmost).
        if app.systemUnderPressure { result.insert(.pressure, at: 0) }
        return result
    }

    var body: some View {
        let tabs = tabs
        // Falls back to the first tab when the stored selection is gone (e.g. closed).
        let sel = tabs.first { $0.id == app.selectedTerminalID }?.id ?? tabs.first?.id
        VStack(spacing: 10) {
            // The tabs are navigation controls, so they — and only they in this card — are Liquid
            // Glass: one container, so neighbouring capsules blend and morph as tabs come and go.
            ScrollView(.horizontal) {
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(tabs) { tab in
                            tabButton(for: tab, selected: tab.id == sel)
                                .glassEffectID(tab.id, in: tabGlass)
                                .glassEffectTransition(reduceMotion ? .materialize : .matchedGeometry)
                        }
                    }
                    .padding(.horizontal, 2).padding(.vertical, 1)
                }
                // Tabs morph in and out as servers start and stop; the selection's tint moves with a
                // state change.
                .animation(Motion.state(reduceMotion), value: tabs.map(\.id))
                .animation(Motion.state(reduceMotion), value: sel)
            }
            // `.never`, not `.hidden`: with a mouse connected macOS shows legacy scrollers unless the
            // stronger preference is given, and the strip grew a fat bar whenever many tabs were open.
            .scrollIndicators(.never)

            if let sel, let tab = tabs.first(where: { $0.id == sel }) {
                pane(for: tab)
            }
        }
        .dmCard()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .killConfirmation($pendingKill)
    }

    @ViewBuilder private func tabButton(for tab: Tab, selected: Bool) -> some View {
        switch tab {
        case .control(let c):
            TerminalTab(icon: c.icon, name: c.projectName, help: "\(c.title) · \(c.projectName)",
                        isPressure: false, selected: selected, status: c.status.color,
                        onSelect: { app.selectedTerminalID = c.tabID },
                        // Double-click a project's tab to jump to that project's page in Owl Monitor
                        // (its dashboard in the sidebar selection), not just to its terminal.
                        onOpen: { app.selectedProjectID = c.projectID },
                        closeTitle: String(localized: "Close \(c.title) of \(c.projectName)"), onClose: c.onClose)
        case .claude(let row):
            TerminalTab(icon: "terminal", assetIcon: "ClaudeLogo", name: row.name,
                        help: "\(row.name) — PID \(row.id)",
                        isPressure: false, selected: selected, status: .green,
                        onSelect: { app.selectedTerminalID = "claude:\(row.id)" },
                        closeTitle: String(localized: "Stop Claude Shell (PID \(String(row.id)))…"),
                        onClose: { pendingKill = row })
        case .pressure:
            TerminalTab(icon: "exclamationmark.triangle.fill", name: String(localized: "System Pressure"),
                        help: String(localized: "System under pressure — suggested processes to free up"),
                        isPressure: true, selected: selected, status: .yellow,
                        onSelect: { app.selectedTerminalID = "pressure" },
                        closeTitle: String(localized: "Dismiss Pressure Suggestions"),
                        onClose: { app.dismissPressure() })
        }
    }

    @ViewBuilder private func pane(for tab: Tab) -> some View {
        switch tab {
        case .pressure:
            ScrollView { PressureSuggestionsView().frame(maxWidth: .infinity, alignment: .leading) }
        case .control(let c):
            ControlPane(control: c)
        case .claude(let row):
            ClaudeShellPane(shell: row, onStop: { pendingKill = row })
        }
    }

    /// A run-control's log. Its own view, so a line of output redraws the pane and not the tab strip.
    private struct ControlPane: View {
        @Environment(AppState.self) private var app
        let control: RunControl

        var body: some View {
            LogPaneView(lines: control.logLines(),
                        footer: control.timerMode.map { AnyView(RunTimerBar(mode: $0)) },
                        terminalTheme: app.settings.terminalTheme)
        }
    }

    /// One terminal tab: a real Button (icon + project name) on a glass capsule, tinted when selected
    /// — the accent, or yellow for the pressure tab. Its trailing slot shows the run's status dot,
    /// which turns into a close button on hover (VoiceOver gets the same close as a named action).
    private struct TerminalTab: View {
        let icon: String
        /// Asset-catalog image name; when set it's rendered instead of the SF Symbol `icon` (e.g. the
        /// Claude mark on a Claude shell tab). Tints with the tab's foreground, like a symbol.
        var assetIcon: String? = nil
        let name: String
        let help: String
        let isPressure: Bool
        let selected: Bool
        /// The status dot's colour (the run-control's status).
        let status: Color
        let onSelect: () -> Void
        /// Double-click action; nil for tabs that have no project page to go to.
        var onOpen: (() -> Void)? = nil
        let closeTitle: String
        let onClose: () -> Void
        @State private var hovering = false

        var body: some View {
            HStack(spacing: 6) {
                Button(action: onSelect) {
                    Label { Text(name).lineLimit(1) } icon: { iconView }
                        .font(.callout.weight(selected ? .semibold : .regular))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // The first click of a double-click still selects the tab, which is what you want
                // anyway; the second also opens the project.
                .simultaneousGesture(TapGesture(count: 2).onEnded { onOpen?() })
                .help(onOpen == nil ? help : help + String(localized: " — double-click to open the project"))
                .accessibilityAddTraits(selected ? .isSelected : [])
                // The ✕ only shows on hover, so VoiceOver gets it as a named action on the tab.
                .accessibilityAction(named: Text(closeTitle), onClose)

                trailing.frame(width: 14, height: 14)   // fixed slot so dot↔✕ never shifts layout
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .glassEffect(glass, in: .capsule)
            .onHover { hovering = $0 }
            .animation(Motion.feedback, value: hovering)
            // The ✕ only shows on hover; this is its other route.
            .contextMenu {
                if let onOpen { Button("Show Project", action: onOpen) }
                Button(closeTitle, action: onClose)
            }
        }

        private var glass: Glass {
            if isPressure { return .regular.tint(.yellow.opacity(selected ? 0.9 : 0.3)).interactive() }
            return selected ? .regular.tint(.accentColor).interactive() : .regular.interactive()
        }

        @ViewBuilder private var iconView: some View {
            if let assetIcon {
                Image(assetIcon).renderingMode(.template).resizable().scaledToFit()
                    .frame(width: 11, height: 11)
            } else if isPressure && !selected {
                // The warning keeps its system yellow/black colours on the pale capsule.
                Image(systemName: icon).symbolRenderingMode(.multicolor).font(.caption2.weight(.semibold))
            } else {
                Image(systemName: icon).font(.caption2.weight(.semibold))
            }
        }

        private var foreground: Color {
            if isPressure { return selected ? .black : .primary }
            return selected ? .white : .primary
        }

        @ViewBuilder private var trailing: some View {
            if hovering {
                Button(role: .close, action: onClose) {
                    Label(closeTitle, systemImage: "xmark")
                        .labelStyle(.iconOnly)
                        .font(.caption2.weight(.bold))
                        .opacity(0.7)
                }
                .buttonStyle(.plain)
                .help(closeTitle)
            } else {
                StatusDot(color: status)
            }
        }
    }

    /// The pane for a Claude shell/monitor tab: its command/script (the "what it does") + a Stop
    /// button. Owl Monitor didn't spawn these, so their live stdout can't be captured — the command
    /// is the closest thing to a log. Metrics/command refresh from the sampler's live row.
    private struct ClaudeShellPane: View {
        @Environment(AppState.self) private var app
        let shell: ProcessRow
        let onStop: () -> Void
        @State private var command = ""

        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image("ClaudeLogo").renderingMode(.template).resizable().scaledToFit()
                        .frame(width: 13, height: 13).foregroundStyle(.primary)
                    Text(shell.name).fontWeight(.semibold)
                    Text("PID \(String(shell.id))").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(metrics).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Button(role: .destructive, action: onStop) {
                        Label("Stop…", systemImage: "stop.fill")
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                    .help("Stop this shell")
                }
                ScrollView {
                    Text(command.isEmpty ? "Reading the command…" : command)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .background(.fill.quaternary, in: .cardInset)
                .frame(maxHeight: .infinity)
                Text(shell.name.localizedCaseInsensitiveContains("monitor")
                     ? "A background monitor — a polling loop Claude left running. Its live output isn't captured (Owl Monitor didn't start it)."
                     : "Live output isn't captured — Owl Monitor didn't start this shell, so it can't tap its stdout.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .task(id: shell.id) { command = Self.command(fromArgv: AppState.argv(of: shell.id)) }
        }

        private var metrics: String {
            // The tab's `shell` row comes from the membership-gated `claudeShells` list, whose
            // CPU/mem snapshot is frozen at the last membership change — read the LIVE row here, so
            // only this small pane (not the tab strip) re-renders on each metrics tick.
            let live = app.systemSampler.processes.first { $0.id == shell.id } ?? shell
            return "\(ValueText.percent(live.cpuPerCore)) · \(ValueText.memory(live.memBytes))"
        }

        /// The real command a Claude shell runs — everything after the `source <snapshot> … && `
        /// preamble its Bash tool prepends; falls back to the raw argv (minus a leading `-c`).
        static func command(fromArgv argv: String) -> String {
            if let snap = argv.range(of: "shell-snapshots/snapshot-"),
               let amp = argv.range(of: "&& ", range: snap.upperBound..<argv.endIndex) {
                let cmd = argv[amp.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                if !cmd.isEmpty { return cmd }
            }
            if let r = argv.range(of: "-c ") { return String(argv[r.upperBound...]) }
            return argv.isEmpty ? "(no command captured)" : argv
        }
    }
}
