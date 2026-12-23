import Foundation
import Observation
import Darwin

/// Runs the project's build script as a tracked one-shot process, separate from the
/// dev server. Streams its log and reports success/failure.
@MainActor
@Observable
final class BuildRunner {
    let project: Project
    private(set) var isRunning = false
    private(set) var logLines: [String] = []
    private(set) var result: Int32?   // nil while running; 0 = success, else failure

    private(set) var pid: pid_t = 0
    /// When the build process started — drives the elapsed-time counter in the terminal pane.
    private(set) var startedAt: Date?
    /// Wall-clock duration of the finished build (nil while running) — used as the ETA for the next.
    private(set) var duration: TimeInterval?
    private var process: SpawnedProcess?
    private var consumeTask: Task<Void, Never>?
    private var lineBuffer = LineBuffer()
    private let maxLogLines = 4000
    /// Full build output mirrored to disk (ANSI-stripped), fresh per build. `logLines` is capped and
    /// the CLI only surfaces a tail, so this file is the one place the WHOLE error survives.
    private var logFile: FileHandle?
    /// Set when `stop()` is called so the signal-killed exit isn't reported as a build *failure*
    /// (the dashboard shows "Stopped", not "Failed").
    private(set) var wasStopped = false

    var onEvent: (@MainActor (SupervisionEvent) -> Void)?
    /// Fired once when the build process exits. `success` is true on exit code 0.
    /// Used by the orchestrator to relaunch a server that was stopped for the build.
    var onFinish: (@MainActor (Bool) -> Void)?

    init(project: Project) { self.project = project }

    var buildCommand: String {
        project.buildCommand ?? "\(project.packageManager.runScriptPrefix) build"
    }

    /// Why the running build was stopped, for its last log line.
    private var stopCause: String?

    /// `cause` — why it runs ("owl-monitor build — Claude Code in ~/Dev/X"), for the activity log.
    func start(memoryGB: Int, cause: String? = nil) {
        guard !isRunning else { return }
        // Resolve the user's login+interactive PATH into our env BEFORE spawning, so the build finds
        // node/npm. Without it, a build run right after a GUI launch — before any dev server resolved
        // the PATH in this process — inherits the bare launchd PATH and dies with `node: not found`
        // (exit 127). DevSession/WorkerRunner do the same; a build must too, since it can be the very
        // first thing spawned. See ShellEnvironment.
        if ShellEnvironment.applyResolvedPATH() == nil {
            AppLog.shared.warning("Could not resolve the login shell's PATH for the build — using the inherited one", project: project)
        }
        // Inject the same heap as the dev server (--max-old-space-size) so a large build doesn't OOM
        // where a bare `npm run build` would. NOTE: only NODE_OPTIONS-allowlisted flags work here —
        // V8 flags like --optimize-for-size are REJECTED ("not allowed in NODE_OPTIONS") and make
        // node exit immediately (code 9), failing every build. Keep it to --max-old-space-size.
        let nodeOpts = ProcessSupport.nodeHeapFlag(memoryGB: memoryGB)
        let userEnv = ProcessSupport.envAssignments(project.env)
        let launch = "\(ProcessSupport.ownershipTag(projectID: project.id, kind: "build"))NODE_OPTIONS='\(nodeOpts)' FORCE_COLOR=0 exec \(buildCommand)"
        let command = "\(userEnv)\(launch)"
        let header = ProcessSupport.displayCommand(env: project.env, rest: launch, cwd: project.path)
        logLines = [header]
        lineBuffer.reset()
        openLogFile(header: "===== \(project.name) — build · \(ActivityLog.stamp(Date()))"
                    + (cause.map { " · \($0)" } ?? "") + " =====\n" + header)
        AppLog.shared.event("Build started (\(memoryGB) GB heap)", project: project, cause: cause)
        stopCause = nil
        result = nil
        duration = nil
        startedAt = Date()
        wasStopped = false
        isRunning = true

        guard let proc = SpawnedProcess.spawn(command: command, cwd: project.path, wantsStdin: false) else {
            isRunning = false
            result = -1
            logLines.append("build: failed to spawn")
            AppLog.shared.error("Could not start the build: spawn failed — \(launch)", project: project, cause: cause)
            return
        }
        pid = proc.pid
        process = proc

        let stream = proc.chunks   // captured by the consume task; does NOT retain `proc`
        consumeTask = Task { @MainActor [weak self, weak proc] in
            for await chunk in stream {
                guard let self else { continue }
                switch chunk {
                case .data(let data): self.ingest(data)
                // This stream's own process, never `self.process` — see DevSession.start.
                case .eof: proc?.cancelReader()
                case .exit(let code): self.finish(code: code)
                }
            }
        }
    }

    /// Clear the on-screen log (⌘K). In-memory only: the full build log stays on disk, and it's
    /// that file — not this buffer — that a failed `owl-monitor build` points the caller to.
    func clearLog() { logLines.removeAll() }

    /// `cause` — why it is cancelled ("the dev server of this project started", "its tab was closed").
    func stop(cause: String? = nil) {
        guard pid > 0 else { return }
        wasStopped = true
        stopCause = cause
        AppLog.shared.event("Build cancelled", project: project, cause: cause)
        ProcessSupport.gracefulKillTree(pid)
    }

    private func ingest(_ data: Data) {
        // One observable mutation per chunk (not per line) — `logLines` is observed, so per-line
        // appends re-render every observing view once per line. Trim with slack, in chunks:
        // a per-line removeFirst is O(count) each time once the cap is reached.
        let fresh = lineBuffer.ingest(data).filter { !LogNoise.isShellNoise($0) }
        guard !fresh.isEmpty else { return }
        logLines.append(contentsOf: fresh)
        if logLines.count > maxLogLines + 200 {
            logLines.removeFirst(logLines.count - maxLogLines)
        }
        // Mirror the FULL output to disk (unlike the capped in-memory buffer) so the whole error is
        // recoverable — that's the point of the file.
        if let data = fresh.map({ $0.strippedANSI + "\n" }).joined().data(using: .utf8) {
            logFile?.write(data)
        }
    }

    private func finish(code: Int32) {
        process?.release()
        // Sweep whatever outlived the build's leader: bundler workers and services (esbuild,
        // Turbopack, a Next.js build worker) can linger after the leader exits — worse if it was
        // killed — and a leftover one holds RAM the dev server relaunched next needs. See
        // DevSession.handleExit, which does the same.
        if pid > 0 { ProcessSupport.gracefulKillTree(pid) }
        pid = 0
        isRunning = false
        result = code
        if let s = startedAt { duration = Date().timeIntervalSince(s) }
        // A user-initiated stop() kills the process with a signal (non-zero exit); don't post a
        // "Build failed" banner for a build the user deliberately cancelled. The feed/onFinish still
        // fire so the orchestrator can relaunch the paused dev server.
        let seconds = duration.map { " in \(Int($0.rounded())) s" } ?? ""
        if wasStopped {
            logLines.append("build stopped")
        } else {
            logLines.append("build finished (code \(code))")
            onEvent?(.buildFinished(project: project.name, success: code == 0))
            if code == 0 {
                AppLog.shared.event("Build succeeded\(seconds)", project: project)
            } else {
                AppLog.shared.error("Build failed (exit \(code))\(seconds) — full log: \(project.buildLogFileURL.path)",
                                    project: project)
            }
        }
        let tail = "[\(ActivityLog.clock(Date()))] "
            + (wasStopped ? "build stopped" + (stopCause.map { " — \($0)" } ?? "") : "build finished (code \(code))\(seconds)") + "\n"
        logFile?.write(Data(tail.utf8))
        try? logFile?.close()
        logFile = nil
        onFinish?(code == 0)
    }

    /// Open the build log fresh (truncated) for this run — one build's output at a time, so the file
    /// is never a confusing mix of past builds. Mirrors `DevSession.openLogFile`'s directory handling.
    private func openLogFile(header: String) {
        let fm = FileManager.default
        try? fm.createDirectory(at: Project.logsDirectory, withIntermediateDirectories: true)
        let url = project.buildLogFileURL
        fm.createFile(atPath: url.path, contents: Data())   // truncate: a build log is per-run
        logFile = try? FileHandle(forWritingTo: url)
        if logFile == nil {
            AppLog.shared.error("Could not open the build log at \(url.path)", project: project)
            return
        }
        logFile?.write(Data((header + "\n").utf8))
    }
}
