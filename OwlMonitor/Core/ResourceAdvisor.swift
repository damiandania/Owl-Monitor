import Foundation

/// P9 — asks the logged-in `claude` (READ-ONLY) what to do about the machine's heavy processes,
/// then hands back ranked recommendations. Execution policy is enforced by the caller:
/// managed dev-server processes may be stopped automatically; any *foreign* process (editors,
/// browsers, daemons) is only ever closed after an explicit user confirmation — never auto-killed.
enum ResourceAdvisor {
    enum Action: String, Sendable {
        case keep, investigate
        case stopDevServer = "stop_dev_server"
        case closeProcess = "close_process"
    }

    enum Severity: String, Sendable, Comparable {
        case low, medium, high
        private var rank: Int { self == .high ? 2 : (self == .medium ? 1 : 0) }
        static func < (l: Severity, r: Severity) -> Bool { l.rank < r.rank }
    }

    struct Recommendation: Sendable, Identifiable {
        let id: Int32          // pid; -1 = the aggregated managed dev-server tree
        let name: String
        let action: Action
        let severity: Severity
        let reason: String
        /// Managed dev process (our session tree) → safe to stop automatically.
        /// Foreign process → must be confirmed by the user before closing.
        var managed: Bool { action == .stopDevServer || id == -1 }
    }

    struct Advice: Sendable {
        var summary: String
        var recommendations: [Recommendation]
        var isError: Bool
        var costUSD: Double?
    }

    /// One process as fed to the model. `managedDev` flags the supervised dev-server tree.
    struct Proc: Sendable {
        let pid: Int32
        let name: String
        let cpuPerCore: Double
        let memMB: Double
        let managedDev: Bool
    }

    /// Human/model-readable snapshot of the current pressure + heavy processes.
    static func snapshotText(systemCPU: Double, systemMemPercent: Double,
                             coreCount: Int, procs: [Proc]) -> String {
        var lines = [
            "System CPU: \(Int(systemCPU))% of \(coreCount) cores",
            "System memory: \(Int(systemMemPercent))% used",
            "",
            "Heavy processes (cpu is per-core %, can exceed 100):",
        ]
        if procs.isEmpty {
            lines.append("  (none above the impact threshold)")
        }
        for p in procs {
            let tag = p.managedDev ? "[DEV SERVER — managed by Owl Monitor]" : "[foreign]"
            let pidStr = "pid \(p.pid)"   // managed dev servers have negative (synthetic) pids
            lines.append(String(format: "  %@  %@  cpu %.0f%%  mem %.0f MB  %@",
                                pidStr, p.name, p.cpuPerCore, p.memMB, tag))
        }
        return lines.joined(separator: "\n")
    }

    static func advise(systemCPU: Double, systemMemPercent: Double,
                       coreCount: Int, procs: [Proc], model: String? = nil) async -> Advice {
        let snapshot = snapshotText(systemCPU: systemCPU, systemMemPercent: systemMemPercent,
                                    coreCount: coreCount, procs: procs)
        let prompt = """
        You are the resource advisor inside **Owl Monitor** on a Mac with \(coreCount) CPU cores.
        Below is a live snapshot of system pressure and the heaviest processes. Decide what the user
        should do to keep the machine responsive.

        Rules:
        - A process tagged [DEV SERVER — managed by Owl Monitor] can be stopped safely → action
          "stop_dev_server" (the app will do it automatically).
        - A [foreign] process (code editors, browsers, language servers, system daemons) must NEVER
          be killed automatically. Only recommend "close_process" when it is clearly a runaway, and
          know the user will be asked to confirm before anything is closed.
        - Otherwise use "keep" (fine as-is) or "investigate" (worth a look, no action).
        - Be conservative: prefer "keep"/"investigate" over closing things.

        Reply with ONLY a JSON object, no prose:
        {
          "summary": "one sentence on overall machine health",
          "recommendations": [
            {"pid": <int — the exact pid shown for that process (dev servers have negative pids)>,
             "action": "keep|investigate|stop_dev_server|close_process",
             "severity": "low|medium|high", "reason": "short, specific"}
          ]
        }

        --- snapshot ---
        \(snapshot)
        """

        let report = await ClaudeRunner.run(prompt: prompt, cwd: NSHomeDirectory(), model: model)
        let names = Dictionary(procs.map { ($0.pid, $0.name) }, uniquingKeysWith: { a, _ in a })
        let parsed = parse(report.text, names: names)
        return Advice(summary: parsed.summary, recommendations: parsed.recs,
                      isError: report.isError, costUSD: report.costUSD)
    }

    /// Never suggest killing these (the editor, the window server, core daemons, ourselves).
    static let protectedNames = [
        "WindowServer", "loginwindow", "kernel_task", "launchd", "Finder", "Dock",
        "SystemUIServer", "coreaudiod", "WindowManager", "Spotlight", "mds", "mds_stores",
        "Owl Monitor", "Visual Studio Code", "Cursor", "Terminal", "iTerm",
    ]

    static func isProtected(_ name: String) -> Bool {
        protectedNames.contains { name.localizedCaseInsensitiveContains($0) }
    }

    /// Argv fragments that unambiguously identify a JS/TS dev OR preview server (its actual binary,
    /// or — for a preview/production server — its build-output bundle path), used to detect
    /// *orphaned* processes (not in Owl Monitor's managed tree) for safe automatic closing and for
    /// labelling an unsupervised one in the Activity table. Kept specific (the binary path / `<fw>
    /// dev` / a framework's own bundle layout) to avoid false positives like editor language servers
    /// that merely mention a framework. `nuxt preview`/`next start`/`vite preview`/`astro preview`
    /// already match via their bare binary-path entries below (no "dev"-only qualifier); the
    /// `.output/server/`-style entries additionally catch a preview that skips the CLI entirely and
    /// runs the built bundle directly (e.g. Nitro's `node .output/server/index.mjs`).
    static let orphanDevPatterns = [
        "nuxt dev", "/.bin/nuxt", "nuxt/bin/nuxt",
        "next dev", "/.bin/next", "next/dist/bin/next",
        "vite/bin/vite", "/.bin/vite",
        "astro dev", "/.bin/astro",
        "ng serve", "webpack-dev-server", "remix vite:dev",
        ".output/server/",       // Nitro build output (Nuxt, Analog, SolidStart, …)
        ".next/standalone/",     // Next.js standalone build output
        ".svelte-kit/output/",   // SvelteKit adapter-node build output
    ]

    /// Subcommands that never bind a port and exit on their own — a build, prepare or lint step, not
    /// a server. The bare binary-path entries above (`.bin/nuxt`, `vite/bin/vite`, …) match ANY
    /// subcommand of that framework, so without this veto a `nuxt build`/`nuxt prepare` in progress
    /// gets mislabeled as a running dev/preview server (it shows in the Activity table, is offered as
    /// "kill", etc). Checked as a whole argv TOKEN (not a substring) so it can't misfire on part of a
    /// path or flag name.
    private static let nonServerSubcommands: Set<String> = [
        "build", "generate", "prepare", "lint", "typecheck", "test", "format",
    ]

    static func looksLikeDevServer(argv: String) -> Bool {
        let a = argv.lowercased()
        guard orphanDevPatterns.contains(where: { containsWhole($0, in: a) }) else { return false }
        let tokens = a.split(separator: " ")
        return !tokens.contains { nonServerSubcommands.contains(String($0)) }
    }

    /// `pattern` occurs in `argv` without running on into a longer name: `/.bin/vite` matches
    /// `…/.bin/vite dev` and `vite/bin/vite.js`, but not `…/.bin/vitest run` (a test run, which used to
    /// be reported as an unsupervised server and auto-closed) nor `/.bin/next-sitemap`. A pattern that
    /// ends in `/` or a space already ends on a boundary.
    private static func containsWhole(_ pattern: String, in argv: String) -> Bool {
        let endsInName = pattern.last.map { $0.isLetter || $0.isNumber } ?? false
        var from = argv.startIndex
        while let r = argv.range(of: pattern, range: from..<argv.endIndex) {
            guard endsInName, r.upperBound < argv.endIndex else { return true }
            let next = argv[r.upperBound]
            if !(next.isLetter || next.isNumber || next == "-" || next == "_") { return true }
            from = argv.index(after: r.lowerBound)
        }
        return false
    }

    /// Fast (Haiku) evaluation during a stall: which processes are safe to kill right now.
    /// Returns only actionable kills (close a foreign process / stop the dev server).
    static func pressureKills(systemCPU: Double, systemMemPercent: Double, systemSwapPercent: Double,
                              coreCount: Int, procs: [Proc],
                              model: String = "claude-haiku-4-5") async -> [Recommendation] {
        let snapshot = snapshotText(systemCPU: systemCPU, systemMemPercent: systemMemPercent,
                                    coreCount: coreCount, procs: procs)
            + "\nSwap: \(Int(systemSwapPercent))% used"
        let prompt = """
        The Mac is STUCK right now (sustained high load — it is stuttering). Snapshot below.
        List the processes that are safe to kill to relieve it: orphaned or runaway dev-server
        processes first, then heavy NON-essential foreign apps. NEVER suggest killing the user's
        editor (VS Code/Cursor), Terminal, WindowServer, Finder, Dock, or core system daemons, and
        never Owl Monitor itself. A [DEV SERVER — managed by Owl Monitor] entry uses "stop_dev_server".

        Reply with ONLY JSON, no prose:
        {"recommendations":[{"pid":<int — the exact pid shown (dev servers have negative pids)>,
          "action":"close_process|stop_dev_server","severity":"low|medium|high","reason":"short"}]}
        Only include processes that really should be killed; return an empty list if nothing is safe.

        --- snapshot ---
        \(snapshot)
        """
        let report = await ClaudeRunner.run(prompt: prompt, cwd: NSHomeDirectory(), model: model)
        let names = Dictionary(procs.map { ($0.pid, $0.name) }, uniquingKeysWith: { a, _ in a })
        return parse(report.text, names: names).recs
            .filter { $0.action == .closeProcess || $0.action == .stopDevServer }
            .filter { $0.id == -1 || !isProtected($0.name) }
    }

    /// Model-free fallback: heaviest foreign processes (and orphan dev servers), minus protected.
    static func heuristicKills(procs: [Proc]) -> [Recommendation] {
        procs
            .filter { $0.pid > 0 && !$0.managedDev && !isProtected($0.name) }
            .sorted { ($0.cpuPerCore + $0.memMB / 50) > ($1.cpuPerCore + $1.memMB / 50) }
            .prefix(4)
            .map { p in
                Recommendation(id: p.pid, name: p.name, action: .closeProcess, severity: .medium,
                               reason: String(format: "Heavy: %.0f%% CPU · %.0f MB", p.cpuPerCore, p.memMB))
            }
    }

    /// Readable snapshot of memory pressure + the biggest memory consumers (for the RAM doctor).
    static func memorySnapshotText(totalMemGB: Double, usedPercent: Double,
                                   swapUsedGB: Double, swapTotalGB: Double, procs: [Proc]) -> String {
        var lines = [
            String(format: "Physical RAM: %.1f GB, %d%% used", totalMemGB, Int(usedPercent)),
            String(format: "Swap: %.1f / %.1f GB used", swapUsedGB, swapTotalGB),
            "",
            "Biggest memory consumers:",
        ]
        let top = procs.sorted { $0.memMB > $1.memMB }.prefix(12)
        if top.isEmpty { lines.append("  (none notable)") }
        for p in top {
            let pidStr = "pid \(p.pid)"   // managed dev servers have negative (synthetic) pids
            let tag = p.managedDev ? "  [dev server — managed]" : ""
            lines.append(String(format: "  %@  %@  %.0f MB%@", pidStr, p.name, p.memMB, tag))
        }
        return lines.joined(separator: "\n")
    }

    /// Structured AI analysis of which processes to CLOSE to free the most RAM (actionable list).
    static func memoryAdvice(totalMemGB: Double, usedPercent: Double,
                             swapUsedGB: Double, swapTotalGB: Double,
                             procs: [Proc], model: String? = nil) async -> Advice {
        let snapshot = memorySnapshotText(totalMemGB: totalMemGB, usedPercent: usedPercent,
                                          swapUsedGB: swapUsedGB, swapTotalGB: swapTotalGB, procs: procs)
        let prompt = """
        This Mac is tight on memory. Snapshot below (RAM, swap, biggest consumers). Recommend which
        processes to CLOSE to free the most RAM, prioritized by how much they'd reclaim. Use action
        "close_process" for foreign apps (the user confirms), "stop_dev_server" for a managed dev
        server, "keep" for things that should stay. NEVER suggest the editor, WindowServer, Finder,
        system daemons, or Owl Monitor itself. (Note: swap can't be flushed directly — macOS shrinks
        it as pressure drops; only a reboot clears it.)

        Reply with ONLY JSON, no prose:
        {
          "summary": "one line: memory health + roughly how much closing these frees",
          "recommendations": [
            {"pid": <int — the exact pid shown (dev servers have negative pids)>,
             "action": "close_process|stop_dev_server|keep",
             "severity": "low|medium|high", "reason": "e.g. 3.7 GB across many Chrome tabs"}
          ]
        }

        --- memory snapshot ---
        \(snapshot)
        """
        let report = await ClaudeRunner.run(prompt: prompt, cwd: NSHomeDirectory(), model: model)
        let names = Dictionary(procs.map { ($0.pid, $0.name) }, uniquingKeysWith: { a, _ in a })
        let parsed = parse(report.text, names: names)
        return Advice(summary: parsed.summary, recommendations: parsed.recs,
                      isError: report.isError, costUSD: report.costUSD)
    }

    /// Tolerant JSON extraction: claude may wrap the object in prose or code fences.
    static func parse(_ text: String, names: [Int32: String]) -> (summary: String, recs: [Recommendation]) {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"),
              start < end,
              let data = String(text[start...end]).data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return (text.isEmpty ? "No advice." : text, []) }

        let summary = obj["summary"] as? String ?? ""
        let rawRecs = obj["recommendations"] as? [[String: Any]] ?? []
        let recs: [Recommendation] = rawRecs.compactMap { r in
            let pid = Int32((r["pid"] as? Int) ?? -1)
            guard let action = Action(rawValue: (r["action"] as? String) ?? "keep") else { return nil }
            let severity = Severity(rawValue: (r["severity"] as? String) ?? "low") ?? .low
            let reason = r["reason"] as? String ?? ""
            let name = names[pid] ?? (pid == -1 ? "Dev server" : "pid \(pid)")
            return Recommendation(id: pid, name: name, action: action, severity: severity, reason: reason)
        }
        .sorted { $0.severity > $1.severity }
        return (summary, recs)
    }
}
