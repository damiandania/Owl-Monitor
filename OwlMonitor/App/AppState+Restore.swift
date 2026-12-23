import Foundation

/// A server to start again later: once a build is done, or on the next launch after Owl Monitor quit —
/// on the port it had (`nil` for a worker, or a server whose port was never known).
struct RestorableServer: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case dev, preview, worker }
    let projectID: UUID
    let kind: Kind
    var port: Int? = nil
}

/// Bringing servers back: the ones a build stopped, once it finishes, and the ones that were running
/// when Owl Monitor quit, on the next launch. Builds are never re-run.
extension AppState {

    /// Every dev server, preview and worker live right now, in project order.
    var liveServers: [RestorableServer] {
        projects.flatMap { p -> [RestorableServer] in
            var out: [RestorableServer] = []
            if let s = sessions[p.id], s.state.isActive { out.append(.init(projectID: p.id, kind: .dev, port: s.effectivePort)) }
            if let s = previews[p.id], s.state.isActive { out.append(.init(projectID: p.id, kind: .preview, port: s.effectivePort)) }
            if workers[p.id]?.isRunning == true { out.append(.init(projectID: p.id, kind: .worker)) }
            return out
        }
    }

    /// Keep the ports of `servers` free until they start again (see `portsHeldForRestore`).
    func holdPorts(for servers: [RestorableServer]) {
        for s in servers where s.kind != .worker { if let port = s.port { portsHeldForRestore[s.projectID] = port } }
    }

    /// Start `servers` again after `delay`, one at a time, each on the port it had. A dev server or
    /// preview is skipped when its project already runs something (started by hand meanwhile):
    /// launching it would stop that. Returns the names of what was started.
    @discardableResult
    func relaunch(_ servers: [RestorableServer], after delay: Duration, cause: String) async -> [String] {
        holdPorts(for: servers)
        try? await Task.sleep(for: delay)
        var started: [String] = []
        for server in servers {
            // From here this server's own port is either taken by it or no longer needed.
            defer { if server.kind != .worker { portsHeldForRestore[server.projectID] = nil } }
            guard let project = projects.first(where: { $0.id == server.projectID }) else { continue }
            switch server.kind {
            case .dev, .preview:
                let busy = sessions[project.id]?.state.isActive == true
                    || previews[project.id]?.state.isActive == true
                    || builds[project.id]?.isRunning == true
                guard !busy else { continue }
                let at = server.port.map { " :\($0)" } ?? ""
                if server.kind == .dev { launch(project, port: server.port, cause: cause); started.append(project.name + at) }
                else { startPreview(project, port: server.port, cause: cause); started.append("\(project.name) (preview)" + at) }
            case .worker:
                guard workers[project.id]?.isRunning != true else { continue }
                startWorker(project, cause: cause)
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
        return started
    }

    /// On quit (`shutdown`): remember what was running — plus what a build in progress stopped and
    /// meant to start again — for the next launch.
    func saveServersForNextLaunch() {
        var seen = Set<String>()
        let servers = (liveServers + serversAwaitingBuild).filter { seen.insert("\($0.projectID)|\($0.kind)").inserted }
        runningServersStore.save(servers)
        if !servers.isEmpty { AppLog.shared.event("Quit: \(servers.count) server(s) to reopen on next launch") }
    }

    /// On launch: start again what was running when Owl Monitor last quit. Waits for the launch-time
    /// orphan sweep (which brings back what a crash left running, ~2.5 s) so nothing starts twice.
    func restoreServersFromLastQuit() {
        guard case .loaded(let saved) = runningServersStore.load(), !saved.isEmpty else { return }
        runningServersStore.save([])
        Task { @MainActor [weak self] in
            guard let self else { return }
            let started = await self.relaunch(saved, after: .seconds(3),
                                              cause: "reopened: it was running when Owl Monitor last quit")
            guard !started.isEmpty else { return }
            AppLog.shared.event("Reopened \(started.count) server(s) from the last session: \(started.joined(separator: ", "))")
            self.route(NotificationItem(
                title: String(localized: "Reopened \(started.count) servers"),
                body: String(localized: "Running when Owl Monitor quit: \(started.joined(separator: ", "))."),
                category: .recovery, severity: .passive, projectID: nil, action: .none))
        }
    }

    /// Once a build is done (passed or failed), start again what it stopped.
    func resumeAfterBuild(_ servers: [RestorableServer], buildName: String) {
        guard !servers.isEmpty else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            // A short settle so the relaunch doesn't race the stopped runners' state transitions.
            // Each one it starts is logged with this cause, so no summary line.
            _ = await self.relaunch(servers, after: .milliseconds(500), cause: "back after the build of \(buildName)")
            self.serversAwaitingBuild.removeAll { servers.contains($0) }
        }
    }
}
