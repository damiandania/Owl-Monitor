# Changelog

Notable changes to Owl Monitor. Loosely follows [Keep a Changelog](https://keepachangelog.com/);
versions use [SemVer](https://semver.org/).

## [Unreleased]

### Added
- **Owl Monitor keeps its own activity log, and an error log.** What the app did and why is saved in
  `activity.jsonl`, errors also in `errors.jsonl`, the newest 1000 records each. Every start, stop and
  restart of a dev server, preview, worker or build records its cause: a build that paused it for RAM,
  idle auto-stop, hung and restarted, a crash auto-restart, a notification, the Server menu, or the CLI
  command and who ran it ("owl-monitor up — Claude Code in ~/Dev/Portfolio"). Failed builds, crashes it
  gave up on, spawn failures and unreadable files are errors. Before, this log lived in memory only and
  was lost on quit.
- **`owl-monitor activity [path]` and `owl-monitor errors [path]`** print those logs (`-n`, `--json`,
  `-f`), straight from the files, so they work with the app closed. `status --json` adds `lastChange`:
  when and why each server last started or stopped. The CLI sends who runs each command.
- **Times in the server logs.** Start, stop, exit, crash and health lines carry the time, and each run's
  header its date and cause, so they can be matched against the activity log.
- **History pages, and at most 1000 events.** The History window shows ten events per page, newest
  first. Its file keeps the newest 1000 events and drops the oldest, like the activity log. Before, it
  rolled over at 2 MB into a second file and held about 11,000. The old second file is folded in once
  and removed.

- **Undo for Remove Project** (⌘Z): it comes back in its place, with its settings, and its server is
  started again if it was running.
- **View ▸ Show/Hide Processes and Charts**, and both states are remembered.
- **Settings ▸ General ▸ Menu bar**: switches for the bar beside the notch and for the menu-bar item.
- **Keep Awake shows beside the notch and in the menu-bar item** while it's on, and the activity log
  records when it goes on and off.
- **Spanish and French** for about 200 texts that were English only, with correct plurals.

### Fixed
- **Stopping one server could stop them all.** Doctor's Stop Dev Server, and a pressure suggestion that had
  gone stale, stopped every dev server. They now stop only the one named.
- **Stop on a preview** in the process list did nothing.
- **Removing a project left its preview running.**
- **Choosing a new Keep Awake duration** released the hold on sleep for an instant.
- **A build no longer restarts the other projects' servers on a roomy Mac.** On 16 GB or more, it pauses them
  only at critical kernel memory pressure. The free-RAM estimate (below the build's heap + 2 GB) and the
  kernel's warning level held on every build of a 24 GB Mac with four servers, so each build stopped and
  restarted all of them. A heap share that changes applies at each server's next start, as before.
- **Test runs are no longer taken for dev servers.** `…/.bin/vitest` matched the `/.bin/vite` pattern, so a
  `vitest run` was reported as an unsupervised dev server and auto-closed as an orphan. Patterns now have to
  end where the binary's name ends.

### Changed
- **Simplified the code, with no change in what the app does.** Removed code nothing used (unread
  per-session metrics, terminal input no view offered, two images, 17 strings), and shared what was
  written several times (the capped log files, the runners' output loop, the settings bindings, the kill
  confirmation, the Keep Awake durations, the CLI replies). Less background work: the notch bar's timer
  stops while the bar is hidden, the branch and diff readings pause while another app is in front, and
  `owl-monitor activity -f` only reads the file when it changed.
- **Every window reviewed against the design guide.** Ending a process Owl Monitor didn't start asks first.
  The sidebar shows starting, failing and failed servers by shape as well as colour. Claude's shells are no
  longer red. Doctor marks severity with a symbol, and it and History can be resized. Environment
  variables are a table with + and −. History groups by Today and Yesterday, and its rows have a
  context menu. Numbers follow the Mac's region. Open in Browser is ⇧⌘O, since ⌘O means Open elsewhere.
- **Design guide.** `docs/DESIGN.md` sets the rules every view follows, from Apple's Human Interface
  Guidelines, with a checklist to run before merging a UI change.
- **Settings ▸ AI Tools.** A new **Owl Monitor** tab gathers what agents need: the `owl-monitor` CLI
  (installed, a stale copy, or missing), the Claude Code hook, the commands agents run with **Copy
  Instructions** for a project's AGENTS.md, and the activity / error log counts. These were in
  General. The Skills, Plugins, MCP and CLIs lists use selection, a context menu, double-click and the
  Delete key instead of three small buttons per row. Plugins, MCP servers and CLIs are grouped by
  source, skills show which agents see them, and deleting a skill moves it to the Trash, with no
  confirmation since it can be put back. The scope
  picker shows the scope's name, and nothing is added to the window toolbar, so the sidebar no longer
  jumps down on this pane.
- **`tools/install-local.sh` links the CLI** to the copy inside the installed app, as Settings does,
  instead of copying the binary, so it always matches the app.
- **Native macOS components, following Apple's 2026 Human Interface Guidelines.** The main window's
  title is the selected project and its subtitle the project's state. The toolbar has three groups and
  Keep Awake is a round cup that turns orange, inside a ring that drains with the time left. The dashboard cards are flat content
  surfaces without glass or shadows. Meters are gauges, and the process list is a table you can sort and
  resize, with Stop/Kill in its right-click menu. The sidebar's folders are collapsible sections, and
  double-click or Return starts or stops a project. Settings opens from the App menu (⌘,) and reopens on
  the last pane. File ▸ Add Project…, Server ▸ Keep Awake, and Window ▸ Doctor… / History… mirror the
  toolbar. The AI Tools, Doctor and History windows use grouped forms, lists, search fields and
  standard empty states. The menu-bar panel keeps its layout with native buttons, gauges and
  self-updating timers, and every font is a system text style.

### Added
- **Servers come back after a quit or a build.** Quitting Owl Monitor (an update, a reinstall, a
  restart of the Mac) used to leave every server Idle on the next launch. Now the dev servers,
  previews and workers that were running when it quit start again on launch. A build used to leave its
  project's dev server stopped; now it starts again when the build ends, along with any servers the
  build paused for RAM. Each comes back on the port it had, and a stopped and restarted server keeps
  its port too, instead of taking the first free one from 3000.
- **`--no-launch` for any CLI command.** If the app isn't running, the command exits 3 ("Owl Monitor isn't
  running") instead of starting it. Clients that poll (the Stream Dock plugin's status, keep-awake and quota
  polls) pass it, so quitting the app keeps it quit. Before, the next poll reopened it within 3 s.
- **Menu-bar item for an external display.** The notch bar sat over the built-in display's notch whenever
  an external monitor was connected. Now, while any screen has no notch, the same information is one item
  in the menu bar. It shows a status ring per project in its state colour, then the quota, all in the
  system's black or white ink with no background of its own. A click drops down a Liquid Glass panel
  through macOS 27's `NSStatusItemExpandedInterfaceDelegate`. The panel has one collapsed row per
  project with a round start/stop button and the external servers, then a footer of Control Center-style
  modules: Keep Awake, CPU/RAM, the menu-bar quota choice (Claude or GPT, with their readings), and
  Open Owl Monitor / Quit. See `docs/MENU-BAR.md`.
- **`engine` in `owl-monitor volume --json`:** `playing` or `idle` (paused because nothing plays) in
  software mode. The volume log is the `app.owlmonitor.volume` subsystem
  (`/usr/bin/log show --predicate 'subsystem == "app.owlmonitor.volume"' --info`).
- **Background workers.** A project with a `worker` script (`worker`, `worker:dev`, …) gets a
  supervised long-running worker — its own run-control, terminal tab and process-table row.
- **Production-build preview.** A project with a `preview` (or Next's `start`) script gets a Preview
  control that serves the built output through the same server supervision as the dev server (port,
  health, logs), with its own terminal tab.
- **Unified run-controls.** Dev, worker, build and preview are now one row of play/stop pills on the
  dashboard, each showing a short live status; a failed control's status is an underlined link that
  opens a popover with the terminal error (copyable). Launching/building blinks. They all come from
  one source (`AppState.runControls`), so the menu bar, terminal tabs and the menu-bar health glyph
  pick up a new process type automatically.
- **Terminal run timers.** The terminal pane shows a live uptime for a running server/worker, and for
  a build the elapsed time + a progress bar against the last build's duration as the ETA.
- **Persistent event history.** Crashes, recycles, OOM retries, builds and pressure events are written
  to a JSONL log (rotated by size) and shown in a new **History** window — a timeline grouped by day —
  so the record survives an app restart (the sidebar feed only keeps the last few).
- **Log search, copy-all + multi-line selection.** The terminal pane has a filter field
  (case-insensitive, ANSI-stripped) and a one-click **Copy** button — with a copied-✓ confirmation —
  that puts the whole (filtered) log on the clipboard. The log now renders in an AppKit text view, so a
  click-drag selects **across many lines** (a stack of SwiftUI `Text`s couldn't) and `⌘C` works
  natively (`Core/LogFilter`, `Views/LogPaneView`).
- **Localization (Spanish + French) + in-app language picker.** Settings → Appearance → Language
  switches the UI **live**, no relaunch (strings live in a `Localizable.xcstrings` catalog, applied
  via a `\.locale` environment override). VoiceOver labels added across the interactive UI
  (run-controls, activity meters, process rows, menu bar).
- **Collapsible menu-bar sections.** The menu bar lists *every* project as a collapsible section
  (status dot + name). A play/stop button — revealed on hover, with stop always shown — launches or
  stops the dev server without expanding; expanding reveals all of the project's controls.
- **Per-project health-probe path.** An API-only server whose `/` route hangs can point the liveness
  check at a real route (per-project server config). Any HTTP response counts as alive.
- **Distribution scaffolding** (opt-in, no effect on the default unsigned build): Developer ID signing
  + notarization in `tools/package-release.sh`, hardened runtime, a Sparkle auto-update hook, a
  Homebrew cask template, and a tag-triggered release workflow. See `docs/DISTRIBUTION.md`.
- **Full build log + `owl-monitor logs --build`.** Each build now mirrors its **complete** output to
  its own file (`<name>-<id>.build.log`, fresh per build); `status --json` carries the `buildLogPath`,
  and a failed `owl-monitor build` prints `↳ full build log: <path>`. The in-app pane and the CLI's
  printed failure tail (bumped 40 → 200 lines) still only show a slice, so a big error dump (e.g. a
  Rollup `watchFiles` object that buries the real message) no longer hides it — the whole error is one
  command away (`BuildRunner`, `IPCServer`, `Model/Project.buildLogFileURL`).
- **One-click CLI install.** The `owl-monitor` CLI now ships **inside the app bundle**
  (`Contents/MacOS/owl-monitor`, embedded via `project.yml`); **Settings → Claude Code → Install CLI**
  symlinks it into `~/.local/bin` so the CLI always matches the running app — they share
  `IPCProtocol`, and a stale copy would mis-decode `status` (`Core/CLIInstaller`). The block message
  the hook shows agents now also points at `owl-monitor logs --build` for a failing build's full error.

### Changed
- **Builds only pause the other servers when RAM is short.** The rule came from an 8 GB Mac. Now it holds
  always under 16 GB, and on a bigger Mac only when the kernel reports memory pressure or the free RAM can't
  hold the build's heap plus 2 GB. Otherwise the build runs beside them, and other projects' `up` / `preview`
  no longer wait for it: only a build that paused the servers holds launches back (`buildHoldsRAM` in
  `status --json`). The heap ladder, the RAM reserve and the shared budget already followed the Mac's RAM.
- **The software volume pauses while nothing plays.** After 30 s with no other process playing to the output,
  or at once when the screen is locked and nothing plays, the engine stops its I/O. The tap stays and now
  mutes outright (`.muted`), so the first new sound can't blast out before the engine resumes, which a
  process listener does within milliseconds.
- **Menu-bar status glyph** now turns red when *any* supervised process (dev, worker, build, preview)
  is stopped or failed — not just a failed dev server.
- **`owl-monitor build` is now synchronous.** It waits for the build to finish, then prints the tail
  of the build output and a success/failure verdict — exiting non-zero on failure — instead of
  returning immediately with "building …". A caller (or an agent) gets the real result, not a
  fire-and-forget acknowledgement. Hub-side only: the existing CLI already reads the socket to EOF,
  so no CLI reinstall is needed.
- **Heap autoscaling now climbs in fixed steps and is remembered per project.** In auto mode the
  heap starts at 4 GB and, on an out-of-memory, climbs **4 → 6 → 8 → 12 → 16 → 24**, clamped to the
  machine's physical RAM — so a big-RAM Mac keeps climbing instead of giving up at 8 (on an 8 GB Mac
  the effective ladder is still 4 → 6 → 8). The learned level is persisted to `projects.json`, so the
  next launch starts there instead of replaying the OOMs. Policy in `Core/HeapScaling.swift`.
- **Corruption-safe storage.** `projects.json` / `settings.json` are versioned and, if unreadable,
  backed up to `*.corrupt-<timestamp>` and surfaced via a notification — instead of silently resetting
  to empty/defaults (shared `Core/JSONFileStore`).
- **No orphaned processes left behind.** Stop / recycle / quit now kill the *full* tree — session
  members plus `setsid()` descendants that escape `killpg` — and quit also closes + unlinks the IPC
  socket. Leftover-reaping matches a project path on a boundary, so `/p/foo` never reaps `/p/foobar`.
- **IPC hub is owner-only.** The socket is `chmod 0600` and rejects connections from another UID
  (`LOCAL_PEERCRED`), without breaking the accept loop.
- **Deno projects resolve their tasks.** The detector reads `deno.json(c)` `tasks`, so `deno task
  <name>` is correct instead of always falling back to `deno task dev`.
- **Internal refactor — no behavior change.** The dev-server/build process plumbing is shared in
  `SpawnedProcess` + `ProcessSupport`/`LineBuffer`/`LogNoise`; the `AppState` god object (712 → ~300
  lines) is split into focused extensions (`+Projects`/`+Builds`/`+Doctor`) with `PressureManager`
  and a reusable `AsyncJob` extracted; views gain reusable pieces (`StatusDot`, `.pulsing()`, status
  colour extensions). All 14 test suites stay green. See `docs/ARCHITECTURE.md`.

### Fixed
- **Keep Awake could not be turned on from the notch panel.** Its durations were a pop-up menu: inside
  the notch's popover the first click only woke the menu, and a choice closed the popover before it was
  applied. The durations are now buttons that open under the module (15m, 30m, 1h, 2h, ∞, and Off while
  it is on), in the notch panel and the menu-bar panel alike.
- **No volume banner on screen with the software volume.** macOS 27's Control Center ignores volume
  overlay requests from other apps, so dial turns on an HDMI monitor showed nothing. Owl Monitor now
  draws its own banner, like the system's: top right under the menu bar, Liquid Glass, the output's name
  and a level bar, on the display under the pointer.
- **The volume dial did nothing on a new Mac.** With the software volume already on (settings carried over)
  but the System Audio Recording permission never asked, `volume up/down/set/mute` only stored the level
  and answered `permissionNeeded`; nothing brought up macOS's prompt. Now such a command asks (at most once
  a minute), so the first turn of the dial shows the prompt.
- **The launch reply no longer reports a cap that didn't happen.** In auto heap mode `up` compared the heap
  against the framework's default (8 GB for Nuxt and Next) instead of the learned level, and said "capped from
  8 GB to fit 24 GB RAM" for an ordinary 4 GB start.
- **The Mac never went to sleep with the output on an HDMI monitor, and drained its battery overnight.**
  The software-volume engine kept audio I/O running in total silence, so coreaudiod held idle-sleep and
  display-sleep assertions on its behalf for hours. The engine wasn't torn down before a lid-close sleep
  either, and one night lost 80 % → 1 % in 19 h of "sleep". The engine now pauses when idle, and a sleep
  watchdog pauses it if coreaudiod still holds an assertion for Owl Monitor after 5 min of silence.
  Before a system sleep it is stopped synchronously (`IORegisterForSystemPower`, which waits).
- **HDMI audio dead until a reboot.** Audio I/O open on the HDMI output while the display link went down
  and came back (a wake from hibernation) wedged the Mac's display-audio driver (`DCPAVAudioDriver`), and
  every app's audio start then failed. Owl Monitor now opens no I/O on an HDMI / DisplayPort output while
  its display sleeps, or until the display has been awake 6 s and the device has existed 5 s. That holds
  for wakes, replugs and launch. With the display asleep the reason is `waitingForDisplay`.
- **Silence after switching outputs.** A watchdog rebuilds the engine in four cases: it still points at a
  re-created device (same UID, new id), its callback stops, the real device isn't running while apps
  play, or the tap delivers only silence for 20 s. After three rebuilds in 5 min it stops, which unmutes
  the original audio. A default-output change stops a mis-wired engine at once.
- **OOM auto-scaling has fewer false positives.** A clean exit (code 0) is never treated as
  out-of-memory however the log reads, and a generic "allocation failed" only counts as OOM alongside
  a fatal-error marker — so a non-OOM crash isn't pointlessly retried with a bigger heap.
- **Astro 7 dev servers no longer loop-relaunch.** From v7, `astro dev` auto-daemonizes when it
  detects an AI coding agent — the spawned process detaches and exits 0 immediately, which the
  supervisor read as a crash, relaunching forever. Astro projects now spawn with
  `ASTRO_DEV_BACKGROUND=0`, keeping the server in the foreground where Owl Monitor supervises it
  (the framework-specific env lives in `DevSession.frameworkEnv`, alongside Nuxt's `NUXT_IGNORE_LOCK`).
- **Build failures now show a banner.** A failed build was delivered to Notification Center silently
  (a `.passive` interruption level); it's now urgent/time-sensitive so it breaks through as a banner,
  while a successful build stays silent.
- **Cancelling a build no longer reports it as "failed".** Stopping a running build used to fire a
  "Build failed" notification because the process is signal-killed; a user-initiated stop is now
  suppressed (the paused dev server still relaunches).
- **Builds no longer OOM (exit 6) on memory-heavy projects.** `owl-monitor build` (and the Build
  button) now inject the same `NODE_OPTIONS=--max-old-space-size` heap as the dev server, instead of
  running a bare `npm run build` with Node's small default heap.
- **Dev servers managed by fnm/nvm no longer fail with `command not found` (exit 127).** The spawn
  shell (`zsh -lc`) is login but non-interactive, so it never sourced `~/.zshrc` where Node version
  managers put their shims — a GUI launch from launchd then had no `node`/`npm` on `PATH`. A new
  `ShellEnvironment` resolves the user's login+interactive `PATH` and exports it before each launch
  (re-resolved per launch, because fnm's per-shell dir is ephemeral).
- **`owl-monitor build` no longer dies with `node: not found` (exit 127) right after an app launch.**
  `BuildRunner` didn't resolve the shell `PATH` — it worked only because a prior dev-server launch had
  already resolved it in the process. A build that ran first (fresh app, no server started yet) got the
  bare launchd `PATH`. It now calls `ShellEnvironment.applyResolvedPATH()` before spawning, like
  `DevSession`/`WorkerRunner`.
- **The hub no longer dies when a `owl-monitor` client disconnects.** It now ignores `SIGPIPE`
  (as the CLI already did), so writing a reply to a client that has already exited can't terminate
  the whole app right after handling an `up`/`status`.
- **A second instance can no longer steal the IPC socket** from a running hub — the listener probes
  for a live owner before reclaiming a stale socket, instead of unlinking it unconditionally.
- **Claude hook regex** no longer blocks read-only commands that merely *mention* a dev server
  (e.g. `pgrep 'nuxt dev'`), and no longer misses path-qualified launches
  (`./node_modules/.bin/nuxt dev`). The embedded and on-disk copies of the script are back in sync.

### Added
- **Independent build heap, with its own autoscaler and a "Build memory" setting.** The build now
  has a heap **separate** from the dev server (a production build is usually heavier), with the same
  4 → 6 → 8 OOM autoscaler and a learned level remembered per project. A new **"Build memory"** row
  sits next to "Memory" in each project's settings. See `docs/HEAP-AND-BUILD.md`.
- **The build now pauses all active dev servers while it runs** (relaunching them after). On a
  RAM-starved Mac, building alongside a multi-GB dev server got the build SIGKILLed by the kernel
  before V8 could OOM — failing the build and bypassing the autoscaler. Pausing the servers frees the
  RAM, so the build completes (or surfaces a clean V8 OOM the autoscaler can act on).
- **Aggressive RAM relief around builds** (this app targets 8 GB Macs, where a heavy build's final
  Nitro prerender gets jetsam-SIGKILLed once swap fills). The build now: `purge`s inactive/cached
  system memory before starting (and again mid-build under pressure); surfaces the resource advisor
  to close heavy non-essential apps (user-confirmed); watches `systemMemPercent` during the build to
  act **before** the kernel jetsam; and injects `--optimize-for-size` into Node so V8 favours
  footprint over speed. See `docs/HEAP-AND-BUILD.md`.
- **More frameworks detected** — SvelteKit, Remix, SolidStart, Angular and Qwik, in addition to
  Nuxt, Next, Astro, Vite and Express, each with a tuned default heap. (Any project with a `dev`
  script already launched; this just names/sizes them properly.)

### Changed
- `NUXT_IGNORE_LOCK=1` is now injected **only for Nuxt projects**, instead of into every spawned
  server's environment.

## [0.1.0] — 2026-06-18

First public release — a native macOS app that launches, supervises, and auto-recycles JS/TS dev
servers, with a `owl-monitor` CLI every terminal can route through.

### Added
- **Detect & launch** dev servers (npm · pnpm · yarn · bun · deno; Nuxt · Next · Astro · Vite ·
  Express) with a **deterministic heap** (`--max-old-space-size`) and live logs.
- **Live activity** — system CPU/Memory/Swap, an Activity-Monitor-style table with each supervised
  server as its own identified row, and external dev servers identified (not supervised).
- **Health, recovery & resilience** — hang detection + auto-recycle; **crash auto-revive** (bounded
  backoff, port pinned); **OOM recovery** (retry once with a bigger heap); **crash-proof
  supervision** (a managed crash — or the notification subsystem — can't take the app down).
- **Pressure response** — detects a stuck machine and auto-closes orphaned dev processes; surfaces
  other heavy processes as suggestions.
- **Build runner**, **global terminal**, **menu-bar item**, and app/terminal **theming**.
- **CLI + hub** — `up [--gb N] [--wait]` · `build` · `status [--json]` · `stop` · `restart` ·
  `remove` · `logs [path]` · `version`. Structured `status --json` (`ready` · `url` · `pid` ·
  `exitCode` · `lastError`) so agents operate and diagnose without curling the port or reading
  internal files. Robust arg parsing; path validation; per-project logs.
- **Claude integration** — a `PreToolUse` hook that routes raw `npm run dev`/builds through the app;
  read-only Diagnose and Resource Advisor.

### Notes
- Distributed **unsigned** (ad-hoc) — the first launch needs **right-click → Open** (see the README).
- **Requires macOS 26 or later** (the UI uses SwiftUI / Liquid Glass).

[0.1.0]: https://github.com/damiandania/Owl-Monitor/releases/tag/v0.1.0
