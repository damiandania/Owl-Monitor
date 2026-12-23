import SwiftUI
import AppKit
import Combine

/// The git branch in the project header, as a native pull-down: it shows the current branch and lets
/// you switch branch, jump between the repo's worktrees — each worktree is its own monitored
/// project, keyed by path — or spin up a new one. The current branch and worktree carry the menu's
/// own checkmarks (inline pickers). Branch display and worktree listing both understand linked
/// worktrees (`.git` as a file). Nothing is shown when the folder isn't a git repo.
struct BranchWorktreeMenu: View {
    @Environment(AppState.self) private var app
    let project: Project

    @State private var worktrees: [GitInfo.Worktree] = []
    @State private var branches: [String] = []
    @State private var showNewSheet = false
    /// The switch that failed: the branch asked for and git's own message.
    @State private var failedSwitch: (branch: String, message: String)?
    @State private var refreshToken = 0   // bumped to force a re-read of the on-disk branch
    @State private var lastListReload = Date.distantPast   // throttles the on-open list refresh

    /// Poll the branch a few times a minute so a `git switch`/`checkout` done OUTSIDE the app (e.g. in
    /// a terminal) is picked up. The read is a cheap `.git/HEAD` file read; the worktree/branch LISTS
    /// reload on project change, an in-app action, and each time the menu is opened (see
    /// `refreshListsOnOpen`) so a branch deleted outside the app drops off next time you look.
    private let poll = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        let _ = refreshToken
        if let branch = GitInfo.branch(for: project.path) {
            Menu {
                let _ = refreshListsOnOpen()   // the content closure runs when the menu opens
                branchSection(current: branch)
                worktreeSection()
                Divider()
                Button("New Worktree…") { showNewSheet = true }
            } label: {
                Label(branch, systemImage: "arrow.triangle.branch")
                    .lineLimit(1)
            }
            .menuStyle(.button)
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .fixedSize()
            .help("Branch: \(branch) — switch branch / worktree, or create one")
            .task(id: project.path) { await reload() }
            .onReceive(poll) { _ in refreshToken &+= 1 }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                refreshToken &+= 1              // instant catch-up when tabbing back from the terminal
                Task { await reload() }
            }
            .sheet(isPresented: $showNewSheet) {
                NewWorktreeSheet(repoPath: project.path, fromBranch: branch) { createdPath in
                    if let createdPath { app.addProject(path: createdPath) }
                    Task { await reload() }
                }
            }
            .alert("Couldn't switch to \(failedSwitch?.branch ?? "")", isPresented: errorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failedSwitch?.message ?? "")
            }
        }
    }

    /// Local branches as `git switch` targets, as an inline picker: the current branch carries the
    /// menu's checkmark, and choosing another switches to it. A branch checked out in another
    /// worktree is dimmed — git refuses to check out a branch that's live elsewhere.
    @ViewBuilder private func branchSection(current: String) -> some View {
        if !branches.isEmpty {
            let elsewhere = Set(worktrees.filter { !$0.isCurrent }.compactMap(\.branch))
            Section("Branch") {
                Picker("Branch", selection: Binding(
                    get: { current },
                    set: { picked in if picked != current { switchBranch(to: picked) } })
                ) {
                    ForEach(visibleBranches(current: current), id: \.self) { b in
                        let inUse = elsewhere.contains(b)
                        Text(inUse ? "\(b) — in another worktree" : b)
                            .tag(b)
                            .disabled(inUse)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
        }
    }

    /// The 10 most-recently-committed branches (already sorted recent-first), so a repo with a long
    /// tail of stale branches doesn't flood the menu. The current branch is always kept on top.
    private func visibleBranches(current: String, limit: Int = 10) -> [String] {
        var shown = Array(branches.prefix(limit))
        if branches.contains(current), !shown.contains(current) { shown.insert(current, at: 0) }
        return shown
    }

    /// The repo's worktrees, as an inline picker: the one this project is carries the checkmark;
    /// choosing another selects that worktree's project (adding it first if needed).
    @ViewBuilder private func worktreeSection() -> some View {
        if !worktrees.isEmpty {
            Section("Worktrees") {
                Picker("Worktree", selection: Binding(
                    get: { worktrees.first(where: \.isCurrent)?.path ?? project.path },
                    set: { path in
                        if let wt = worktrees.first(where: { $0.path == path }), !wt.isCurrent { jump(to: wt) }
                    })
                ) {
                    ForEach(worktrees) { wt in
                        Text(rowTitle(wt)).tag(wt.path)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { failedSwitch != nil }, set: { if !$0 { failedSwitch = nil } })
    }

    /// `git switch` in place. On failure (dirty tree, branch live elsewhere) surface git's message;
    /// on success bump the refresh token so the menu and lists re-read.
    private func switchBranch(to branch: String) {
        let repo = project.path
        Task {
            let err = await Task.detached { GitInfo.switchBranch(repoPath: repo, to: branch) }.value
            if let err { failedSwitch = (branch, err) } else { refreshToken += 1; await reload() }
        }
    }

    private func rowTitle(_ wt: GitInfo.Worktree) -> String {
        let branch = wt.branch.map { " — \($0)" } ?? ""
        return "\(wt.name)\(branch)"
    }

    /// Worktrees are distinct projects keyed by path: select it (adding it first if it's a launchable
    /// folder we don't track yet). A worktree without a package.json simply can't be monitored, so
    /// `addProject` no-ops there.
    private func jump(to wt: GitInfo.Worktree) {
        app.addProject(path: wt.path)
    }

    private func reload() async {
        let path = project.path
        async let wt = Task.detached { GitInfo.worktrees(for: path) }.value
        async let br = Task.detached { GitInfo.localBranches(for: path) }.value
        worktrees = await wt
        branches = await br
    }

    /// Refresh the worktree/branch lists when the menu opens so branches deleted outside the app stop
    /// showing. Deferred to the next runloop tick (never mutate state during a view update) and
    /// throttled HARD: on macOS the Menu's content closure is evaluated eagerly on every body
    /// re-evaluation (every poll tick), not just when the menu actually opens — with the old 1 s
    /// guard that spawned `git worktree list` + `git branch` every poll, forever. 30 s keeps a real
    /// re-open reasonably fresh (project switch, in-app actions and app re-activation still reload
    /// immediately) without turning the poll into a git-spawn loop.
    private func refreshListsOnOpen() {
        Task { @MainActor in
            // Not while another app is in front: nobody is opening the menu, and coming back reloads.
            guard NSApp.isActive, Date().timeIntervalSince(lastListReload) > 30 else { return }
            lastListReload = Date()
            await reload()
        }
    }
}

/// The uncommitted diff size shown just right of the branch menu: `+added` in green, `-removed` in
/// red, no chrome (no capsule) — just the numbers. Reads `git diff HEAD --numstat` off the main
/// thread, refreshing on a gentle poll and when the app reactivates (tabbing back from an editor).
/// Renders nothing when the tree is clean or the folder isn't a git repo.
///
/// 30 s, not seconds: every poll SPAWNS a `git diff HEAD --numstat` (a full working-tree diff on
/// the child side), and edits land through an editor — so the didBecomeActive catch-up is what
/// makes the numbers feel live; the poll only covers edits made while Owl Monitor itself is
/// frontmost, where a slow drift is fine.
struct UncommittedDiffStat: View {
    let project: Project
    @State private var stat: GitInfo.DiffStat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let poll = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if let stat, !stat.isEmpty {
                HStack(spacing: 6) {
                    if stat.added > 0 {
                        Text("+\(stat.added.formatted())").foregroundStyle(.green)
                            .contentTransition(digits(stat.added))
                    }
                    if stat.removed > 0 {
                        Text("-\(stat.removed.formatted())").foregroundStyle(.red)
                            .contentTransition(digits(stat.removed))
                    }
                }
                .font(.caption.weight(.semibold).monospacedDigit())
                .help("Uncommitted vs HEAD: +\(stat.added) / -\(stat.removed) lines")
                .fixedSize()
                // Arrives when the tree goes dirty, leaves when you commit.
                .transition(.pop(reduceMotion: reduceMotion))
            }
        }
        .animation(Motion.state(reduceMotion), value: stat)
        .task(id: project.path) { await reload() }
        .onReceive(poll) { _ in
            guard NSApp.isActive else { return }   // coming back to the app catches up (below)
            Task { await reload() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await reload() }
        }
    }

    private func reload() async {
        let path = project.path
        stat = await Task.detached { GitInfo.diffStat(for: path) }.value
    }

    /// Digits roll toward the new count (the direction reads at a glance: more or fewer changes);
    /// under Reduce Motion they cross-fade instead of travelling.
    private func digits(_ value: Int) -> ContentTransition {
        reduceMotion ? .opacity : .numericText(value: Double(value))
    }
}

/// Sheet for `git worktree add`: a branch (existing, or new from the current HEAD) and a target
/// folder that defaults to a sibling `<repo>-<branch>`. On success the caller adds the new worktree
/// as a project; on failure git's message is shown inline.
struct NewWorktreeSheet: View {
    let repoPath: String
    let fromBranch: String
    /// Called with the created worktree path on success, or `nil` on cancel.
    var onDone: (String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var branch = ""
    @State private var createBranch = true
    @State private var path = ""
    @State private var busy = false
    @State private var error: String?

    private var repoName: String { URL(fileURLWithPath: repoPath).lastPathComponent }

    var body: some View {
        Form {
            Section {
                TextField("Branch", text: $branch, prompt: Text("feature/login"))
                    .onChange(of: branch) { _, v in path = defaultPath(for: v) }
                Toggle("Create new branch from \(fromBranch)", isOn: $createBranch)
                TextField("Folder", text: $path)
                    .font(.body.monospaced())
            } header: {
                Text("New Worktree")
            } footer: {
                Text("Creates a linked worktree of **\(repoName)** and adds it as a project.")
            }
            if let error {
                Section {
                    Label {
                        Text(error).lineLimit(4).textSelection(.enabled)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    }
                    .font(.callout)
                }
            }
        }
        .formStyle(.grouped)
        .toolbar {
            // A sheet pairs its confirm button with Cancel; Return creates, Esc cancels.
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", role: .cancel) { onDone(nil); dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(busy ? "Creating…" : "Create", role: .confirm) { create() }
                    .disabled(busy || branch.trimmed.isEmpty || path.trimmed.isEmpty)
            }
        }
        .frame(width: 460)
    }

    private func defaultPath(for branch: String) -> String {
        let slug = branch.replacingOccurrences(of: "/", with: "-").trimmed
        guard !slug.isEmpty else { return "" }
        let parent = URL(fileURLWithPath: repoPath).deletingLastPathComponent().path
        return "\(parent)/\(repoName)-\(slug)"
    }

    private func create() {
        let b = branch.trimmed, p = path.trimmed, create = createBranch
        busy = true; error = nil
        Task {
            let err = await Task.detached {
                GitInfo.addWorktree(repoPath: repoPath, at: p, branch: b, createBranch: create)
            }.value
            busy = false
            if let err { error = err } else { onDone(p); dismiss() }
        }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
