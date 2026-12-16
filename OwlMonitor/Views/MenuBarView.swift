import SwiftUI
import AppKit

/// The controls panel opened from the menu-bar item (and from hovering the notch bar). Laid out like
/// the system's own menu-bar panels: rows with a rounded icon tile, a bold title, a secondary
/// subtitle and a round button on the right. One collapsible row per project (expand to start/stop its
/// dev / worker / build / preview) and external dev servers, then a footer of Control Center-style
/// modules: keep-awake, CPU/RAM, which quota the menu bar shows, and the window / quit actions.
struct MenuBarView: View {
    @Environment(AppState.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Projects the user expanded in this opening of the panel; every project starts collapsed.
    @State private var expandedOverride: [Project.ID: Bool] = [:]
    /// Mirrors `app.shownQuotaSource`, which is not observed, so the picker moves on tap.
    @State private var shownQuota: QuotaSource = .claude
    @State private var serversHeight: CGFloat = 0
    /// Keep Awake's durations are showing under its module.
    @State private var awakeChoicesShown = false
    @Namespace private var quotaSelection

    private static let width: CGFloat = 340
    private static let maxServersHeight: CGFloat = 460

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("Servers")
            ScrollView {
                serversSection
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { serversHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.never)
            .frame(height: min(max(serversHeight, 1), Self.maxServersHeight))

            Divider().padding(.vertical, 4)
            footer
        }
        .padding(12)
        .frame(width: Self.width)
        .onAppear { shownQuota = app.shownQuotaSource }
    }

    // MARK: - Quota

    private func quotaSubtitle(_ source: QuotaSource) -> String {
        func left(_ used: Int) -> String { "\(max(0, min(100, 100 - used)))%" }
        switch source {
        case .claude:
            guard let q = app.claudeQuota else { return "—" }
            guard q.status == .ok else { return statusText(q.status) }
            var parts: [String] = []
            if let five = q.fiveHour { parts.append("5h " + left(five)) }
            if let seven = q.sevenDay { parts.append("7d " + left(seven)) }
            return parts.isEmpty ? "Waiting for a reading" : parts.joined(separator: " · ") + " left"
        case .gpt:
            guard let q = app.codexQuota else { return "—" }
            guard q.status == .ok else { return statusText(q.status) }
            guard let w = q.primary ?? q.secondary else { return "Select to start reading" }
            return left(w.usedPercent) + " left"
        }
    }

    private func statusText(_ status: QuotaStatus) -> String {
        switch status {
        case .ok: ""
        case .notInstalled: "CLI not installed"
        case .signedOut: "Signed out — sign in again"
        case .unavailable: "No data — retrying"
        }
    }

    // MARK: - Servers

    @ViewBuilder private var serversSection: some View {
        let external = app.systemSampler.processes.filter { $0.isExternalDev }
        // Live projects first, then by name, so what's running sits under the menu bar.
        let projects = app.projects.sorted { a, b in
            let la = app.runControls(for: a).contains { $0.isLive }
            let lb = app.runControls(for: b).contains { $0.isLive }
            return la != lb ? la : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }

        TimelineView(.periodic(from: Date(), by: 1)) { _ in
            VStack(alignment: .leading, spacing: 0) {
                if projects.isEmpty {
                    Text("No projects yet — add one in the window.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                }
                ForEach(Array(projects.enumerated()), id: \.element.id) { index, project in
                    if index > 0 { rowDivider }
                    projectRow(project)
                }
                ForEach(external) { row in
                    rowDivider
                    MenuRow {
                        IconTile(background: Color.indigo.opacity(0.2)) {
                            Image(systemName: "xserve").foregroundStyle(.indigo)
                        }
                    } title: { Text(row.name) } subtitle: { Text("External · not supervised") } trailing: { EmptyView() }
                }
            }
        }
    }

    @ViewBuilder private func projectRow(_ project: Project) -> some View {
        let controls = app.runControls(for: project)
        let isOpen = expandedOverride[project.id] ?? false
        let agg = aggregate(controls)
        let primary = controls.first { $0.kind == "dev" } ?? controls.first

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                Button {
                    expandedOverride[project.id] = !isOpen
                } label: {
                    MenuRow {
                        IconTile(background: Color.primary.opacity(0.08)) {
                            ProjectIconView(project: project, size: 22)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                        }
                    } title: {
                        Text(project.name)
                    } subtitle: {
                        HStack(spacing: 4) {
                            Circle().fill(agg.color).frame(width: 6, height: 6)
                            Text(LocalizedStringKey(agg.label))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8, weight: .bold))
                                .rotationEffect(.degrees(isOpen ? 90 : 0))
                        }
                    } trailing: { EmptyView() }
                }
                .buttonStyle(.plain)

                if let primary {
                    RoundActionButton(running: primary.status.showsStop,
                                      help: (primary.status.showsStop ? "Stop " : "Start ") + project.name,
                                      action: primary.onToggle)
                }
            }

            if isOpen && !controls.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(controls) { ControlRowView(control: $0) }
                }
                .padding(.vertical, 7)
                .padding(.horizontal, 10)
                .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                .padding(.leading, 48)
                .padding(.bottom, 6)
                .transition(.rise(reduceMotion: reduceMotion))
            }
        }
        .animation(Motion.state(reduceMotion), value: isOpen)
    }

    /// Aggregate status across a project's controls: failed (red) ▸ starting (orange) ▸ running
    /// (green) ▸ idle (gray).
    private func aggregate(_ controls: [RunControl]) -> (color: Color, label: String) {
        if controls.contains(where: { $0.status.error != nil }) { return (.red, "Failed") }
        if controls.contains(where: { $0.status.isInProgress }) { return (.orange, "Starting") }
        if controls.contains(where: { $0.status.showsStop })    { return (.green, "Running") }
        return (.secondary, "Idle")
    }

    // MARK: - Footer

    /// Control Center-style modules: keep-awake and the machine side by side, the menu-bar quota as two
    /// choices, then open / quit.
    private var footer: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                KeepAwakeTile(choicesShown: $awakeChoicesShown)
                machineTile
            }
            if awakeChoicesShown {
                KeepAwakeChoices { withAnimation(.snappy(duration: 0.22)) { awakeChoicesShown = false } }
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            quotaChoice
            actionBar
        }
    }

    private var machineTile: some View {
        let s = app.systemSampler
        let gb = 1_073_741_824.0
        return VStack(alignment: .leading, spacing: 9) {
            usageBar("CPU", percent: s.systemCPU)
            usageBar("RAM", percent: s.systemMemPercent)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .background(PanelTile.shape.fill(PanelTile.fill))
        .help(String(format: "CPU %.0f%% · Memory %.1f of %.0f GB in use",
                     s.systemCPU, s.systemMemUsed / gb, s.totalMem / gb))
    }

    /// A labelled usage bar; it turns orange from 75 % and red from 90 %.
    private func usageBar(_ title: String, percent: Double) -> some View {
        let value = min(max(percent, 0), 100)
        let tint: Color = value >= 90 ? .red : value >= 75 ? .orange : .primary
        return HStack(spacing: 7) {
            Text(verbatim: title)
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: 24, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.12))
                    Capsule().fill(tint.opacity(0.85)).frame(width: max(4, geo.size.width * value / 100))
                }
            }
            .frame(height: 5)
            Text(verbatim: String(format: "%.0f%%", value))
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .frame(width: 30, alignment: .trailing)
        }
    }

    /// Which quota the menu-bar item shows: two side-by-side choices with their reading; the chosen one
    /// is lit and outlined in the accent colour.
    private var quotaChoice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Quota in the Menu Bar")
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.leading, 6)
            HStack(spacing: 4) {
                quotaOption(.claude)
                quotaOption(.gpt)
            }
        }
        .padding(.top, 8)
        .padding([.horizontal, .bottom], 4)
        .background(PanelTile.shape.fill(PanelTile.fill))
    }

    private func quotaOption(_ source: QuotaSource) -> some View {
        let selected = shownQuota == source
        return Button {
            withAnimation(.snappy(duration: 0.22)) { shownQuota = source }
            app.showQuota(source)
        } label: {
            HStack(spacing: 8) {
                quotaLogo(source)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: source == .claude ? "Claude" : "GPT")
                        .font(.system(size: 12, weight: .semibold))
                    Text(quotaSubtitle(source))
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 42)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.14))
                        .strokeBorder(Color.accentColor, lineWidth: 1.5)
                        .matchedGeometryEffect(id: "selection", in: quotaSelection)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(source == .claude ? "Show Claude quota in the menu bar" : "Show GPT quota in the menu bar")
    }

    @ViewBuilder private func quotaLogo(_ source: QuotaSource) -> some View {
        switch source {
        case .claude:
            Image("ClaudeLogo").renderingMode(.template).resizable().scaledToFit()
                .frame(width: 14, height: 14).foregroundStyle(Color.claudeCoral)
                .frame(width: 24, height: 24)
                .background(Color.claudeCoral.opacity(0.18), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        case .gpt:
            Image(nsImage: ChatGPTBrand.menuBarGlyph).renderingMode(.template)
                .resizable().interpolation(.high).scaledToFit()
                .frame(width: 14, height: 14).foregroundStyle(.black)
                .frame(width: 24, height: 24)
                .background(.white, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }

    private var actionBar: some View {
        HStack(spacing: 8) {
            Button { app.bringMainWindowToFront() } label: {
                Label("Open Owl Monitor", systemImage: "macwindow")
                    .font(.system(size: 12, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(PanelButtonStyle(shape: Capsule()))
            Button { NSApp.terminate(nil) } label: {
                Image(systemName: "power")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(PanelButtonStyle(shape: Circle()))
            .help("Quit Owl Monitor")
        }
        .padding(.top, 2)
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
    }

    private var rowDivider: some View { Divider().padding(.horizontal, 4) }

    fileprivate static func uptime(since date: Date) -> String {
        let s = Int(Date().timeIntervalSince(date))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        return "\(s / 3600)h \((s % 3600) / 60)m"
    }
}

/// The footer's module fill and shape, shared by every module.
private enum PanelTile {
    static let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    static let fill = Color.primary.opacity(0.08)
}

/// A filled button that brightens on hover and press.
private struct PanelButtonStyle<S: Shape>: ButtonStyle {
    let shape: S
    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, shape: shape)
    }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let shape: S
        @State private var hovering = false

        var body: some View {
            configuration.label
                .foregroundStyle(.primary)
                .background(shape.fill(Color.primary.opacity(configuration.isPressed ? 0.22 : hovering ? 0.15 : 0.08)))
                .contentShape(shape)
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

/// The keep-awake module (the same `SleepGuard` as the window's toolbar cup and `owl-monitor awake`):
/// a click shows the durations under it (`KeepAwakeChoices`); while on, the cup fills orange and the
/// time left counts down.
private struct KeepAwakeTile: View {
    @Environment(AppState.self) private var app
    @Binding var choicesShown: Bool
    @State private var hovering = false

    var body: some View {
        let guardian = app.sleepGuard
        let active = guardian.isActive
        Button {
            withAnimation(.snappy(duration: 0.22)) { choicesShown.toggle() }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: active ? "cup.and.saucer.fill" : "cup.and.saucer")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(active ? Color.white : Color.primary)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(active ? Color.orange : Color.primary.opacity(0.12)))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Keep Awake").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    if active {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(verbatim: Self.status(until: guardian.activeUntil, now: context.date))
                                .font(.system(size: 11).monospacedDigit()).foregroundStyle(.orange)
                        }
                    } else {
                        Text("Off").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
            .background(PanelTile.shape.fill(Color.primary.opacity(hovering || choicesShown ? 0.13 : 0.08)))
            .contentShape(PanelTile.shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help(active ? "Keep Awake is ON — the Mac won't sleep or dim its display"
                     : "Keep the Mac from sleeping or dimming its display")
    }

    /// "1h 20m left", "12m left", "45s left", or "Until turned off".
    static func status(until: Date?, now: Date) -> String {
        guard let until else { return String(localized: "Until turned off") }
        let s = max(0, Int(until.timeIntervalSince(now)))
        let m = (s + 59) / 60       // rounded up: 15 minutes reads "15m" until a minute has passed
        let time = m >= 60 ? "\(m / 60)h \(m % 60)m" : s >= 60 ? "\(m)m" : "\(s)s"
        return String(localized: "\(time) left")
    }
}

/// Keep Awake's durations, laid out under its module. Buttons in the panel itself, not a pop-up menu:
/// inside the notch's popover a menu's own window swallowed the first click and lost the choice (the
/// popover closed while the menu was open).
private struct KeepAwakeChoices: View {
    @Environment(AppState.self) private var app
    let done: () -> Void

    private static let durations: [(label: String, help: LocalizedStringKey, seconds: TimeInterval?)] = [
        ("15m", "15 minutes", 15 * 60), ("30m", "30 minutes", 30 * 60), ("1h", "1 hour", 60 * 60),
        ("2h", "2 hours", 2 * 60 * 60), ("∞", "Until turned off", nil),
    ]

    var body: some View {
        let guardian = app.sleepGuard
        HStack(spacing: 4) {
            ForEach(Self.durations.indices, id: \.self) { i in
                let option = Self.durations[i]
                Button {
                    guardian.enable(for: option.seconds)
                    done()
                } label: {
                    Text(verbatim: option.label)
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(PanelButtonStyle(shape: Capsule()))
                .help(option.help)
            }
            if guardian.isActive {
                Button {
                    guardian.disable()
                    done()
                } label: {
                    Text("Off")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(.red)
                        .frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(PanelButtonStyle(shape: Capsule()))
                .help("Let the Mac sleep again")
            }
        }
        .padding(4)
        .background(PanelTile.shape.fill(PanelTile.fill))
    }
}

/// One row in the system menu-bar panel style: icon tile · title over subtitle · trailing control.
private struct MenuRow<Icon: View, Title: View, Subtitle: View, Trailing: View>: View {
    @ViewBuilder var icon: Icon
    @ViewBuilder var title: Title
    @ViewBuilder var subtitle: Subtitle
    @ViewBuilder var trailing: Trailing

    var body: some View {
        // Proportions taken from the system's menu-bar panels (docs/MENU-BAR.md): 54 pt rows,
        // ~30 pt icon, 14 pt title over a 12 pt secondary subtitle, 32 pt round button.
        HStack(spacing: 14) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                title.font(.system(size: 14, weight: .medium)).lineLimit(1)
                subtitle.font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 4)
        .frame(minHeight: 54)
        .contentShape(Rectangle())
    }
}

/// The rounded-square icon tile at the start of each row.
private struct IconTile<Content: View>: View {
    var background: Color
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(width: 32, height: 32)
            .background(background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// The round button on the right of a project row: start (play) or stop.
private struct RoundActionButton: View {
    let running: Bool
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: running ? "stop.fill" : "play.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(running ? Color.red : Color.primary)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color.primary.opacity(0.1)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .padding(.trailing, 4)
    }
}

/// One run-control inside an expanded project: icon · title · status · uptime · port · play/stop.
/// The PLAY button is revealed on hover; a STOP button is always visible.
private struct ControlRowView: View {
    let control: RunControl
    @State private var hovering = false

    var body: some View {
        let showsStop = control.status.showsStop
        HStack(spacing: 6) {
            Image(systemName: control.icon).font(.caption2).foregroundStyle(.secondary).frame(width: 14)
            Text(control.title).font(.subheadline).lineLimit(1)
            Text(LocalizedStringKey(control.status.label.isEmpty ? "Idle" : control.status.label))
                .font(.caption.weight(.medium)).foregroundStyle(control.status.color).lineLimit(1)
            if let started = control.startedAt, showsStop {
                Text("· \(MenuBarView.uptime(since: started))").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            if let port = control.port, showsStop {
                Text(verbatim: "· :\(port)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(action: control.onToggle) {
                Image(systemName: showsStop ? "stop.fill" : "play.fill")
            }
            .buttonStyle(.borderless).controlSize(.small)
            .help((showsStop ? "Stop " : "Start ") + control.title.lowercased())
            .opacity(showsStop || hovering ? 1 : 0)
            .allowsHitTesting(showsStop || hovering)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}
