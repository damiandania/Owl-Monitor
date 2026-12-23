import SwiftUI
import AppKit

/// The "Doctor" window. Sidebar = the analyses; detail = a list of processes to close (Heavy /
/// Memory) or a text report (Project / Live Scan). The window's one prominent toolbar item is
/// Analyze, which flips to a red Stop while running. Nothing runs until you press it.
struct DoctorSheet: View {
    @Environment(AppState.self) private var app
    @State private var section: Section = .heavy
    /// Which project the "Project" tab diagnoses. nil = follow the sidebar selection; set by the
    /// in-tab picker so the Doctor window can target any project on its own.
    @State private var projectID: Project.ID?

    enum Section: String, CaseIterable, Identifiable {
        case heavy, project, liveScan, memory
        var id: String { rawValue }
        var title: String {
            switch self {
            case .heavy: return String(localized: "Heavy Processes")
            case .project: return String(localized: "Project")
            case .liveScan: return String(localized: "Live Scan")
            case .memory: return String(localized: "Memory")
            }
        }
        var icon: String {
            switch self {
            case .heavy: return "gauge.with.dots.needle.67percent"
            case .project: return "ladybug.fill"
            case .liveScan: return "waveform.path.ecg"
            case .memory: return "memorychip.fill"
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                ForEach(Section.allCases) { s in
                    SectionRow(section: s, busy: busy(s), hasResult: hasResult(s),
                               stop: { stop(s) }, analyze: { start(s) })
                        .tag(s)
                }
            }
            .navigationTitle("Doctor")
            .navigationSplitViewColumnWidth(min: 210, ideal: 230)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            detail.navigationTitle(section.title)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                let b = busy(section), r = hasResult(section)
                // The window's one prominent item: system glass, tinted red while it means Stop. A
                // Label, so VoiceOver reads the action; the toolbar shows its symbol.
                Button { b ? stop(section) : start(section) } label: {
                    Label(b ? "Stop" : (r ? "Re-analyze" : "Analyze"),
                          systemImage: b ? "stop.fill" : (r ? "arrow.clockwise" : "play.fill"))
                }
                .buttonStyle(.glassProminent)
                .tint(b ? .red : .accentColor)
                .help(b ? "Stop analysis" : (r ? "Re-analyze" : "Analyze"))
            }
        }
        .frame(minWidth: 820, minHeight: 580)
    }

    @ViewBuilder private var detail: some View {
        switch section {
        case .heavy:
            AdviceList(advice: app.advice, busy: app.isAdvising, section: .heavy,
                       idle: String(localized: "Claude reviews the heaviest processes on this Mac and says what's safe to close."),
                       freeAllTitle: nil, analyze: { start(.heavy) })
        case .project:
            ProjectDiagnosisDetail(projectID: $projectID, analyze: { start(.project) })
        case .liveScan:
            LiveScanDetail()
        case .memory:
            AdviceList(advice: app.memoryAdvice, busy: app.isGeneratingMemory, section: .memory,
                       idle: String(localized: "Claude finds what uses the most memory and what to close to free it."),
                       freeAllTitle: String(localized: "Free Memory…"), analyze: { start(.memory) })
        }
    }

    // Per-section analyze state/actions (so the sidebar shows each tab's progress, not just the
    // selected one).
    private func busy(_ s: Section) -> Bool {
        switch s {
        case .heavy: return app.isAdvising
        case .project: return app.isDiagnosingProject
        case .liveScan: return app.isLiveScanning
        case .memory: return app.isGeneratingMemory
        }
    }
    private func hasResult(_ s: Section) -> Bool {
        switch s {
        case .heavy: return app.advice != nil
        case .project: return app.projectDiagnosis != nil
        case .liveScan: return app.liveScanReport != nil
        case .memory: return app.memoryAdvice != nil
        }
    }
    private func start(_ s: Section) {
        switch s {
        case .heavy: app.generateAdvice()
        case .project: app.diagnoseProject(projectID: projectID ?? app.selectedProjectID)
        case .liveScan: app.startLiveScan()
        case .memory: app.generateMemory()
        }
    }
    private func stop(_ s: Section) {
        switch s {
        case .heavy: app.stopAdvice()
        case .project: app.stopProjectDiagnosis()
        case .liveScan: app.stopLiveScan()
        case .memory: app.stopMemory()
        }
    }
    static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(text)
    }
}

/// A Doctor sidebar row: title + a status accessory on the right so you can see which tab is
/// working even when it isn't selected — a spinner while analyzing, a check once done. Stop /
/// Analyze / Re-analyze for any row (not just the selected one) are in its context menu.
private struct SectionRow: View {
    let section: DoctorSheet.Section
    let busy: Bool
    let hasResult: Bool
    let stop: () -> Void
    let analyze: () -> Void

    var body: some View {
        HStack {
            Label(section.title, systemImage: section.icon)
            Spacer()
            status
        }
        .contextMenu {
            if busy {
                Button("Stop Analysis", action: stop)
            } else {
                Button(hasResult ? "Re-analyze" : "Analyze", action: analyze)
            }
        }
    }

    @ViewBuilder private var status: some View {
        if busy {
            ProgressView().controlSize(.small)
                .accessibilityLabel("Analyzing")
        } else if hasResult {
            Image(systemName: "checkmark.circle.fill")
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.green)
                .accessibilityLabel("Done")
        }
    }
}

// MARK: - Advice list (Heavy Processes & Memory) — Apple-style grouped rows

private struct AdviceList: View {
    @Environment(AppState.self) private var app
    let advice: ResourceAdvisor.Advice?
    let busy: Bool
    let section: DoctorSheet.Section
    let idle: String
    /// When set, shows a prominent button that closes every recommended process at once.
    let freeAllTitle: String?
    let analyze: () -> Void

    @State private var pendingClose: ResourceAdvisor.Recommendation?
    @State private var confirmAll = false

    private var closeable: [ResourceAdvisor.Recommendation] {
        (advice?.recommendations ?? []).filter { $0.action == .closeProcess || $0.action == .stopDevServer }
    }

    var body: some View {
        Group {
            if busy {
                Loading(String(localized: "Asking Claude…"))
            } else if let advice {
                VStack(spacing: 0) {
                    List {
                        if !advice.summary.isEmpty {
                            Section { Text(advice.summary).textSelection(.enabled) }
                        }
                        if let freeAllTitle, !closeable.isEmpty {
                            Section {
                                Button { confirmAll = true } label: {
                                    Label(freeAllTitle, systemImage: "sparkles").frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent).controlSize(.large)
                            }
                        }
                        Section {
                            if closeable.isEmpty {
                                Text("Nothing to close. The Mac looks healthy.").foregroundStyle(.secondary)
                            } else {
                                ForEach(closeable, id: \.id) { row($0) }
                            }
                        }
                    }
                    .listStyle(.inset)
                    CostFooter(isError: advice.isError, cost: advice.costUSD)
                }
            } else {
                Idle(section.title, systemImage: section.icon, idle, analyze: analyze)
            }
        }
        .confirmationDialog(
            pendingClose.map { Text("Close “\($0.name)”?") } ?? Text(verbatim: ""),
            isPresented: Binding(get: { pendingClose != nil }, set: { if !$0 { pendingClose = nil } }),
            titleVisibility: .visible
        ) {
            if let rec = pendingClose {
                Button("Close Process", role: .destructive) { app.apply(rec) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let rec = pendingClose { Text(rec.reason) }
        }
        .confirmationDialog(
            "Close \(closeable.count) processes to free memory?",
            isPresented: $confirmAll, titleVisibility: .visible
        ) {
            Button("Free Memory", role: .destructive) { app.applyAll(closeable) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(closeable.map(\.name).joined(separator: ", "))
        }
    }

    private func row(_ rec: ResourceAdvisor.Recommendation) -> some View {
        HStack(spacing: 12) {
            Image(systemName: rec.severity.symbol)
                .imageScale(rec.severity == .low ? .small : .medium)
                .foregroundStyle(rec.severity.tint)
                .frame(width: 18)
                .help(rec.severity.label)
                .accessibilityLabel(rec.severity.label)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(rec.name).fontWeight(.medium).lineLimit(1)
                    if rec.managed {
                        Text("supervised").font(.caption2).foregroundStyle(.secondary)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(.fill.quaternary, in: Capsule())
                    }
                }
                Text(rec.reason).font(.caption).foregroundStyle(.secondary).lineLimit(2).help(rec.reason)
            }
            Spacer(minLength: 8)
            Menu { actions(rec) } label: {
                Label("Actions", systemImage: "ellipsis")
            }
            .labelStyle(.iconOnly)
            .menuStyle(.button)
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Actions")
        }
        .padding(.vertical, 4)
        .contextMenu { actions(rec) }
    }

    /// Stop (our own dev server) or Close… (anything else — confirmed first). Shared by the row's
    /// ellipsis menu and its context menu.
    @ViewBuilder private func actions(_ rec: ResourceAdvisor.Recommendation) -> some View {
        if rec.action == .stopDevServer {
            Button { app.apply(rec) } label: { Label("Stop Dev Server", systemImage: "stop.fill") }
        } else {
            Button(role: .destructive) { pendingClose = rec } label: {
                Label("Close \(rec.name)…", systemImage: "xmark.circle")
            }
        }
    }

}

// MARK: - Project failure diagnosis (text report on the selected project)

private struct ProjectDiagnosisDetail: View {
    @Environment(AppState.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// nil = follow the sidebar selection (the picker shows/overrides it).
    @Binding var projectID: Project.ID?
    let analyze: () -> Void

    private var effectiveID: Project.ID? { projectID ?? app.selectedProjectID }
    private var project: Project? { app.projects.first { $0.id == effectiveID } }

    /// Which screen is up. The cross-fade keys on this — not on the content — so text changing
    /// WITHIN a screen (the idle prompt naming another project) swaps in place instead of fading.
    private var screen: String {
        if app.isDiagnosingProject { return "loading" }
        return app.projectDiagnosis == nil ? "idle" : "report"
    }

    var body: some View {
        ZStack {
            content
                .id(screen)
                .transition(.rise(reduceMotion: reduceMotion))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(Motion.region(reduceMotion), value: screen)
        .toolbar {
            // Pick which project to diagnose — defaults to the sidebar selection, but the Doctor
            // window can target any project on its own. (Analyze runs it.)
            ToolbarItem {
                Picker("Project", selection: Binding(get: { effectiveID }, set: { projectID = $0 })) {
                    ForEach(app.projects) { p in Text(p.name).tag(p.id as Project.ID?) }
                }
                .pickerStyle(.menu)
                .help("The project to diagnose")
            }
        }
    }

    @ViewBuilder private var content: some View {
        let section = DoctorSheet.Section.project
        if app.isDiagnosingProject {
            Loading(String(localized: "Asking Claude…"))
        } else if let report = app.projectDiagnosis {
            ReportPane(report: report)
        } else if let project {
            Idle(section.title, systemImage: section.icon,
                 String(localized: "Claude reads the logs and configuration of \(project.name) and explains why its server or build failed. It changes nothing."),
                 analyze: analyze)
        } else {
            Idle(section.title, systemImage: section.icon,
                 String(localized: "Add a project first. Claude then explains why its server or build failed."))
        }
    }
}

// MARK: - Live Scan (timed observation → copyable report)

/// Watches Owl Monitor + the machine for a chosen window (progress bar), then shows Claude's
/// structured, copyable report. Idle state offers the observation duration; while observing it shows
/// a determinate progress bar; while Claude reasons it shows a spinner.
private struct LiveScanDetail: View {
    @Environment(AppState.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Which of the four screens is up — the cross-fade's key. Keying on the screen (not the
    /// content) keeps the observing view's per-second progress updating in place, not re-fading.
    private var screen: String {
        switch app.liveScan.phase {
        case .observing: "observing"
        case .analyzing: "analyzing"
        case .idle: app.liveScanReport == nil ? "idle" : "result"
        }
    }

    var body: some View {
        ZStack {
            content
                .id(screen)
                .transition(.rise(reduceMotion: reduceMotion))
        }
        .animation(Motion.region(reduceMotion), value: screen)
    }

    @ViewBuilder private var content: some View {
        switch app.liveScan.phase {
        case .observing: observing
        case .analyzing: Loading(String(localized: "Asking Claude…"))
        case .idle:
            if let report = app.liveScanReport { result(report) } else { idle }
        }
    }

    private var observing: some View {
        ContentUnavailableView {
            Label("Observing This Mac", systemImage: "waveform.path.ecg")
                .symbolEffect(.pulse)
        } description: {
            Text("Watching processes, activity and Owl Monitor's own errors.")
        } actions: {
            ProgressView(value: app.liveScan.progress) { EmptyView() } currentValueLabel: {
                Text(verbatim: "\(RunTimerBar.clock(TimeInterval(app.liveScan.elapsed))) / \(RunTimerBar.clock(TimeInterval(app.liveScan.duration)))")
                    .monospacedDigit()
            }
            .frame(width: 320)
            Button("Stop") { app.stopLiveScan() }
        }
    }

    /// Choose how long to observe, then Start (the same as the toolbar's Analyze).
    private var idle: some View {
        ContentUnavailableView {
            Label("Live Scan", systemImage: "waveform.path.ecg")
        } description: {
            Text("Watches this Mac for a few minutes, then Claude reports what every process is, who it belongs to, and any errors. It changes nothing.")
        } actions: {
            VStack(spacing: 12) {
                Picker("Observe for", selection: durationBinding) {
                    Text("1 Minute").tag(60)
                    Text("2 Minutes").tag(120)
                    Text("5 Minutes").tag(300)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Button { app.startLiveScan() } label: {
                    Label("Start", systemImage: "play.fill")
                }
            }
        }
    }

    private var durationBinding: Binding<Int> {
        Binding(get: { app.liveScan.duration }, set: { app.liveScan.duration = $0 })
    }

    private func result(_ report: ClaudeRunner.Report) -> some View {
        ReportPane(report: report)
    }
}

// MARK: - shared

/// A finished Claude report: full-height scrollable markdown + a "Copy report" button + the
/// cost/error footer. Shared by the Doctor's Project and Live Scan tabs so both render — and copy —
/// identically (and neither gets visually clipped at the bottom).
private struct ReportPane: View {
    let report: ClaudeRunner.Report
    @State private var copied = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                Text(DoctorSheet.markdown(report.text))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(report.text, forType: .string)
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy Report",
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.bordered)
                .animation(Motion.state(reduceMotion), value: copied)
                Spacer()
            }
            .padding(.horizontal).padding(.top, 6)
            .onChange(of: report.text) { copied = false }
            CostFooter(isError: report.isError, cost: report.costUSD)
        }
    }
}

/// Nothing analyzed yet: what this tab does, plus an Analyze button when it can run now.
private struct Idle: View {
    let title: String
    let systemImage: String
    let text: String
    let analyze: (() -> Void)?
    init(_ title: String, systemImage: String, _ text: String, analyze: (() -> Void)? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.text = text
        self.analyze = analyze
    }
    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(text)
        } actions: {
            if let analyze {
                Button(action: analyze) { Label("Analyze", systemImage: "play.fill") }
            }
        }
    }
}

/// Waiting on Claude.
private struct Loading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        ContentUnavailableView {
            ProgressView()
        } description: {
            Text(text)
        }
    }
}

private struct CostFooter: View {
    let isError: Bool
    let cost: Double?
    var body: some View {
        if isError || cost != nil {
            HStack {
                if isError {
                    Label { Text("Claude reported an error") } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
                Spacer()
                if let cost { Text("Cost: \(cost.formatted(.currency(code: "USD").precision(.fractionLength(2...4))))").foregroundStyle(.secondary) }
            }
            .font(.caption).padding(.horizontal).padding(.bottom, 8)
        }
    }
}
