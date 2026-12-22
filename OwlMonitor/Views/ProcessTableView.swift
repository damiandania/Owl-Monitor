import SwiftUI

/// Activity-Monitor-style table of the heaviest system processes: a native `Table` with sortable,
/// resizable Process / CPU / Memory columns. Until a column header is clicked the rows keep the
/// sampler's own ranking — supervised servers, workers and builds first, then external dev servers
/// and Claude shells, then everything else by impact. Stopping or killing a process is in each row's
/// context menu, and in a ✕ that appears after the name on hover.
struct ProcessTableView: View {
    @Environment(AppState.self) private var app
    let sampler: SystemSampler
    @Binding var percentOfMachine: Bool

    @State private var selection: Set<ProcessRow.ID> = []
    /// Empty = the sampler's ranking (see above); a header click sorts by that column.
    @State private var sortOrder: [KeyPathComparator<ProcessRow>] = []

    var body: some View {
        let rows = sortOrder.isEmpty ? sampler.processes : sampler.processes.sorted(using: sortOrder)
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Process", value: \.name) { row in
                // Compared on what it draws (see `==`): a tick re-renders only the cells whose
                // figures changed, not the whole column.
                ProcessNameCell(row: row, onKill: { app.killProcessRow(row) })
                    .equatable()
            }
            TableColumn("CPU", value: \.cpuPerCore) { row in
                Text(cpuText(row.cpuPerCore))
                    .monospacedDigit()
                    .foregroundStyle(cpuColor(row.cpuPerCore))
            }
            .width(min: 44, ideal: 60, max: 100)
            .alignment(.trailing)
            TableColumn("Memory", value: \.memBytes) { row in
                Text(memText(row.memBytes))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .width(min: 60, ideal: 82, max: 130)
            .alignment(.trailing)
        }
        .tableStyle(.inset)
        // Sits on the Activity card's fill instead of painting its own white sheet.
        .scrollContentBackground(.hidden)
        .scrollIndicators(.never)
        .contextMenu(forSelectionType: ProcessRow.ID.self) { ids in
            let targets = rows.filter { ids.contains($0.id) && ProcessNameCell.isKillable($0) }
            ForEach(targets) { row in
                Button(ProcessNameCell.killTitle(row), role: ProcessNameCell.isSupervised(row) ? nil : .destructive) {
                    app.killProcessRow(row)
                }
            }
        }
    }

    private func cpuText(_ perCore: Double) -> String {
        if percentOfMachine {
            return String(format: "%.1f%%", perCore / Double(sampler.coreCount))
        }
        return String(format: "%.0f%%", perCore)
    }

    private func memText(_ bytes: Double) -> String {
        if percentOfMachine, sampler.totalMem > 0 {
            return String(format: "%.1f%%", bytes / sampler.totalMem * 100)
        }
        if bytes >= 1_073_741_824 {
            return String(format: "%.1f GB", bytes / 1_073_741_824)
        }
        return "\(Int(bytes / 1_048_576)) MB"
    }

    private func cpuColor(_ perCore: Double) -> Color {
        let normalized = perCore / Double(sampler.coreCount)
        if normalized > 50 || perCore > 90 { return .red }
        if normalized > 15 || perCore > 40 { return .orange }
        return .primary
    }
}

/// The Process cell: icon + name, plus the stop/kill ✕ on hover. Supervised servers, workers,
/// external dev servers and builds get a coloured, semibold name (and their own glyph) so they stand
/// out; a Claude shell's name is red.
private struct ProcessNameCell: View, Equatable {
    let row: ProcessRow
    let onKill: () -> Void

    /// Equal when it would draw the same. `onKill` is left out: a closure is never equal to another,
    /// which made every row re-render on every sampler tick. It only captures the row's pid, which
    /// `row.id` already compares. CPU/memory aren't drawn here (only in the hover help, which is
    /// refreshed when the name or category changes) — so a metrics tick leaves this cell alone.
    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.row.id == b.row.id && a.row.name == b.row.name
            && a.row.isDevServer == b.row.isDevServer && a.row.isBuild == b.row.isBuild
            && a.row.isWorker == b.row.isWorker && a.row.isExternalDev == b.row.isExternalDev
            && a.row.isExternalBuild == b.row.isExternalBuild && a.row.isExtension == b.row.isExtension
            && a.row.isClaude == b.row.isClaude && a.row.isPreview == b.row.isPreview
            && a.row.isSystem == b.row.isSystem
    }

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let killable = Self.isKillable(row)
        HStack(spacing: 6) {
            Label {
                Text(row.name)
                    .fontWeight(emphasized ? .semibold : .regular)
                    .foregroundStyle(nameColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } icon: {
                icon.frame(width: 16)
            }
            if killable, hovering {
                killButton   // appears right after the name on hover
                    .transition(.pop(reduceMotion: reduceMotion))
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Motion.feedback, value: hovering)
        .help(rowHelp)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityActions {
            if killable { Button(Self.killTitle(row), action: onKill) }
        }
    }

    /// Spoken row label: the process name plus its category (the hover help, first line).
    private var accessibilityLabel: String {
        if row.isPreview { return "\(row.name), supervised preview server" }
        if row.isDevServer { return "\(row.name), supervised dev server" }
        if row.isWorker { return "\(row.name), supervised worker" }
        if row.isExternalDev { return "\(row.name), external dev server" }
        if row.isExternalBuild { return "\(row.name), external build" }
        if row.isClaude { return "\(row.name), Claude Code shell" }
        if row.isBuild { return "\(row.name), build" }
        if row.isExtension { return "\(row.name), editor extension" }
        return row.name
    }

    /// Supervised by Owl Monitor — stopped through its supervisor rather than killed by pid.
    static func isSupervised(_ row: ProcessRow) -> Bool {
        row.isDevServer || row.isBuild || row.isWorker
    }

    /// A managed server / build is stopped through its supervisor; an external dev server or any
    /// other real process is killed by pid. Critical system processes and the editor (anything
    /// `ResourceAdvisor` protects) get no action, so a stray hover-click can't take down the session.
    static func isKillable(_ row: ProcessRow) -> Bool {
        if isSupervised(row) || row.isExternalDev || row.isExternalBuild || row.isClaude { return true }
        return row.id > 0 && !ResourceAdvisor.isProtected(row.name)
    }

    /// The context-menu / VoiceOver action name: a verb first, Title Case.
    static func killTitle(_ row: ProcessRow) -> String {
        if row.isDevServer || row.isWorker { return String(localized: "Stop \(row.name)") }
        if row.isBuild { return String(localized: "Stop Build") }
        if row.isExternalBuild { return String(localized: "Kill Unsupervised Build (pid \(row.id))") }
        if row.isClaude { return String(localized: "Stop Claude Shell (pid \(row.id))") }
        return String(localized: "Kill \(row.name) (pid \(row.id))")
    }

    private var killButton: some View {
        Button(action: onKill) {
            Label(Self.killTitle(row), systemImage: "xmark.circle.fill")
                .labelStyle(.iconOnly)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.red)
        }
        .buttonStyle(.borderless)
        .help(killHelp)
    }

    private var killHelp: String {
        if row.isDevServer { return "Stop \(row.name)" }
        if row.isWorker { return "Stop \(row.name)" }
        if row.isBuild { return "Stop the build" }
        if row.isExternalBuild { return "Kill this unsupervised build (pid \(row.id))" }
        if row.isClaude { return "Stop this Claude shell (pid \(row.id))" }
        return "Kill \(row.name) (pid \(row.id))"
    }

    /// Full process name (it truncates in the middle) plus its category, shown on hover.
    private var rowHelp: String {
        let kind: String
        if row.isPreview { kind = " — supervised preview server" }
        else if row.isDevServer { kind = " — supervised dev server" }
        else if row.isWorker { kind = " — supervised worker" }
        else if row.isExternalDev { kind = " — external dev server (not supervised)" }
        else if row.isExternalBuild { kind = " — external build (not supervised)" }
        else if row.isClaude { kind = " — Claude Code shell (not supervised)" }
        else if row.isBuild { kind = " — build" }
        else if row.isExtension { kind = " — VS Code extension" }
        else { kind = "" }
        return "\(row.name)\(kind)"
    }

    @ViewBuilder private var icon: some View {
        if row.isPreview {
            // Matches the Preview run-control's own icon (RunControl.swift) — an eye instead of the
            // server rack, so a preview row doesn't need " · preview" appended to its name to read
            // as one.
            Image(systemName: "eye.fill").foregroundStyle(.tint)
        } else if row.isDevServer {
            Image(systemName: "xserve").foregroundStyle(.tint)
        } else if row.isExternalDev {
            // Same glyph as a managed server, but indigo = running outside the app.
            Image(systemName: "xserve").foregroundStyle(Color.indigo)
        } else if row.isExternalBuild {
            // The build's hammer, but indigo = running outside the app (like the external server tint).
            Image(systemName: "hammer.fill").foregroundStyle(Color.indigo)
        } else if row.isWorker {
            // A "gears" glyph marks a background worker — distinct from the server's rack and the
            // build's hammer.
            Image(systemName: "gearshape.2.fill").foregroundStyle(.teal)
        } else if row.isBuild {
            Image(systemName: "hammer.fill").foregroundStyle(.orange)
        } else if row.isExtension {
            // A generic "extension" glyph — marks the row as a VS Code/Cursor extension, not the
            // tech's own logo. Distinguishes it from a plain helper's dot.
            Image(systemName: "puzzlepiece.extension.fill").foregroundStyle(.secondary)
        } else if let logo = logoAsset {
            // Every app/brand logo — Claude shells/monitors and known GUI apps (Chrome, Notion,
            // Affinity, VS Code, Xcode, Safari, WhatsApp, Codex, Warp, Antigravity, the Claude desktop
            // app) — renders the SAME way: the monochrome asset in the theme's foreground colour, black
            // on light / white on dark, so it always contrasts.
            Image(logo).renderingMode(.template).resizable().scaledToFit()
                .frame(width: 12, height: 12).foregroundStyle(.primary)
        } else if row.isSystem {
            // A macOS system / Apple background process — a gear so it reads distinctly from an
            // unrecognised user process (the plain dot below).
            Image(systemName: "gearshape.fill").font(.caption2).foregroundStyle(.secondary)
        } else {
            Circle().fill(.tertiary).frame(width: 4, height: 4)
        }
    }

    /// The logo asset for a Claude shell/monitor or a known GUI app, matched on the process name — so
    /// every related process (main app, helpers, renderers, GPU) shares the icon, since helpers are
    /// named after their parent `.app` bundle. `nil` = no logo → a system glyph or the generic dot.
    private var logoAsset: String? {
        if row.isClaude { return "ClaudeLogo" }   // Claude Code's own shells/monitors
        let n = row.name.lowercased()
        if n.contains("owl monitor") || n.contains("owl-monitor") { return "OwlMonitorLogo" }  // us
        if n.contains("xcode") { return "XcodeLogo" }                          // before "code"
        if n.contains("chatgpt") { return "CodexLogo" }
        if n.contains("codex") { return "CodexLogo" }                          // before "code"
        if n.contains("visual studio code") || n == "code" { return "VSCodeLogo" }
        if n.contains("safari") { return "SafariLogo" }
        if n.contains("whatsapp") { return "WhatsAppLogo" }
        if n.contains("antigravity") { return "AntigravityLogo" }
        if n.contains("warp") { return "WarpLogo" }
        if n.contains("chrome") { return "ChromeLogo" }
        if n.contains("notion") { return "NotionLogo" }
        if n.contains("affinity") { return "AffinityLogo" }
        if n.contains("claude") { return "ClaudeLogo" }   // the Claude desktop app / CLI
        return nil
    }

    // Claude rows are deliberately NOT emphasized — a red name, but not semibold (see nameColor).
    private var emphasized: Bool {
        row.isDevServer || row.isWorker || row.isExternalDev || row.isBuild
    }

    private var accent: Color {
        if row.isDevServer { return .accentColor }
        if row.isWorker { return .teal }
        if row.isExternalDev { return .indigo }
        if row.isBuild { return .orange }
        return .primary
    }

    private var nameColor: Color {
        if row.isClaude { return .red }
        return emphasized ? accent : .primary
    }
}
