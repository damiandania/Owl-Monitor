import SwiftUI
import AppKit

/// The controls panel opened from the menu-bar item (and from hovering the notch bar). Laid out like
/// the system's own menu-bar panels: rows with a rounded icon tile, a bold title, a secondary
/// subtitle and a round button on the right. Sections: which quota the item shows, one collapsible
/// row per project (expand to start/stop its dev / worker / build / preview), external dev servers,
/// a CPU/memory strip and the window/quit actions.
struct MenuBarView: View {
    @Environment(AppState.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Per-project expand override; absent → defaults to expanded when the project has something live.
    @State private var expandedOverride: [Project.ID: Bool] = [:]
    /// Mirrors `app.shownQuotaSource`, which is not observed, so the checkmark moves on tap.
    @State private var shownQuota: QuotaSource = .claude
    @State private var serversHeight: CGFloat = 0

    private static let width: CGFloat = 340
    private static let maxServersHeight: CGFloat = 460

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("Quota in the Menu Bar")
            quotaRow(.claude)
            rowDivider
            quotaRow(.gpt)

            sectionTitle("Servers").padding(.top, 6)
            ScrollView {
                serversSection
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { serversHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.never)
            .frame(height: min(max(serversHeight, 1), Self.maxServersHeight))

            Divider().padding(.vertical, 4)
            systemStrip
            footer
        }
        .padding(12)
        .frame(width: Self.width)
        .onAppear { shownQuota = app.shownQuotaSource }
    }

    // MARK: - Quota

    private func quotaRow(_ source: QuotaSource) -> some View {
        let selected = shownQuota == source
        return Button {
            shownQuota = source
            app.showQuota(source)
        } label: {
            MenuRow {
                quotaTile(source)
            } title: {
                Text(source == .claude ? "Claude" : "GPT")
            } subtitle: {
                Text(quotaSubtitle(source))
            } trailing: {
                Image(systemName: selected ? "checkmark" : "circle")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(selected ? .white : .secondary.opacity(0.5))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(selected ? Color.accentColor : Color.primary.opacity(0.08)))
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(source == .claude ? "Show Claude quota in the menu bar" : "Show GPT quota in the menu bar")
    }

    @ViewBuilder private func quotaTile(_ source: QuotaSource) -> some View {
        switch source {
        case .claude:
            IconTile(background: Color.claudeCoral.opacity(0.18)) {
                Image("ClaudeLogo").renderingMode(.template).resizable().scaledToFit()
                    .frame(width: 18, height: 18).foregroundStyle(Color.claudeCoral)
            }
        case .gpt:
            IconTile(background: .white) {
                Image(nsImage: ChatGPTBrand.menuBarGlyph).renderingMode(.template)
                    .resizable().interpolation(.high).scaledToFit()
                    .frame(width: 18, height: 18).foregroundStyle(.black)
            }
        }
    }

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
        let live = controls.contains { $0.isLive }
        let isOpen = expandedOverride[project.id] ?? live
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

    // MARK: - System & footer

    private var systemStrip: some View {
        let s = app.systemSampler
        return HStack(spacing: 14) {
            meter("CPU", value: s.systemCPU)
            meter("Memory", value: s.systemMemPercent)
        }
        .padding(.horizontal, 4)
    }

    private func meter(_ title: LocalizedStringKey, value: Double) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            ProgressView(value: min(max(value, 0), 100), total: 100).controlSize(.small)
            Text(String(format: "%.0f%%", value)).font(.caption.monospacedDigit())
        }
    }

    private var footer: some View {
        HStack {
            Button("Open Window") { app.bringMainWindowToFront() }
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }.foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .font(.callout)
        .padding(.horizontal, 4)
        .padding(.top, 4)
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
