# Decisions

Dated, append-only log of technical decisions: the pattern chosen, the workaround, the constraint —
and why. Never rewrite an entry; supersede it with a new one. Started 2026-10-13 (PR #5) and backfilled
with the decisions of PRs #3–#5.

## Supervision

- **2026-10-13 — Ownership by environment tag, not by command line.** Every launch carries
  `OWL_MONITOR_PROJECT=<project id>:<kind>`; descendants inherit it. A process wearing it is certainly ours,
  so zombie cleanup can't hit a server the user started by hand. Command-line matching was the alternative
  and was rejected: it misfires on editors and language servers that merely mention a framework.
- **2026-10-13 — Orphans are looked for among launchd's direct children only.** The root of every orphaned
  tree ends up there; a live tree hangs off Owl Monitor, so a server launching right now can't be mistaken for
  an orphan.
- **2026-10-13 — Roots with a hidden environment are identified by session.** macOS hides the environment
  of Apple platform binaries (`sh`, `make`) with SIP on (`dm_proc_env_value` → `-2`). Every tree we spawn
  has its own session (`setsid`) and membership is only inherited, so a tagged member proves the root is ours.
- **2026-10-13 — Only verdicts from a root's own environment are cached** (by pid + start time). A verdict
  derived from the session can change when a tagged process joins later, so it is recomputed. A pid alone is
  never a key: pids are reused.
- **2026-10-13 — A dead leader's tree is swept on every exit** (dev, preview, build, worker). SIGKILL on a
  leader never reaches its children; `ProcessTree.sessionMembers` falls back to the leader's pid as the
  session id when the leader is gone.
- **2026-10-13 — Each output stream cancels only its own process's reader.** A stale EOF from the previous
  process, landing after a fast relaunch, closed the new server's pipe (SIGPIPE, exit 13). It was hidden by a
  fixed pre-relaunch delay until that delay was removed.
- **2026-10-13 — Ports are reserved when a launch starts, and "in use" is a loopback connect probe** over IPv4
  and IPv6. Reserving from the *bound* port left a window in which two projects launched together both took
  :3000; an fd-table walk couldn't see other users' processes or IPv6-only listeners.
- **2026-10-13 — `purge` and `--optimize-for-size` were removed.** `purge` needs root (a silent no-op for an
  app); V8 flags other than `--max-old-space-size` are rejected in `NODE_OPTIONS` and make Node exit at once.
- **2026-12-16 — What a quit or a build stops comes back.** Quitting reaps every tree (nothing may outlive the
  app holding a port), which also took down the servers you were using: an update, a reinstall or a plain
  quit left them Idle. Now `shutdown` saves the live dev servers, previews and workers to
  `running-servers.json` and the next launch starts them again (after the orphan sweep, so a crash's
  recovery and this never start one twice); a build is never re-run. Likewise a build used to leave its own
  project's dev server or preview Stopped; it now starts again, with the servers it paused for RAM, once
  the build ends, passed or failed. A dev server or preview is skipped if its project already runs
  something by then: starting it would stop what you started by hand. Each comes back on the port it had:
  the port is saved with it, held out of other launches' reach while it's stopped (`portsHeldForRestore`,
  part of `reservedPorts`), and tried first (`DevSession.prefer(port:)`) — used only if it's still free.
  A plain stop/start keeps its port the same way; before, a new session forgot it and took the first free
  port from 3000, so servers swapped ports after every quit.

## Memory

- **2026-10-13 — Shared-RAM heap budget.** Auto-mode launches get `round((RAM − reserve) / (others + 1))`,
  reserve = `max(3 GB, RAM / 4)`, never above the learned level and never below the proven floor
  (`Project.heapFloorGB`, set by OOM escalation). `--max-old-space-size` is a ceiling V8 grows into lazily, so
  ceilings summing past RAM are what push the machine into swap. Builds are not budgeted (other servers are
  paused for them).
- **2026-10-13 — Idle means no connection from outside and no output.** Connections are counted per process
  *tree* and exclude the tree's own loopback traffic (node ↔ workerd) and Owl Monitor's keep-alive health
  probe; the access-log line a server prints for that probe doesn't count as output (`MemoryGuard
  .probeEchoPattern`). Without both exclusions a server never went idle. Off by default.
- **2026-10-13 — Memory pressure is the kernel's level, not `used %`.** `kern.memorystatus_vm_pressure_level`
  == critical trips the stuck state and anything below clears it. `used ≥ 90 % && swap ≥ 50 %` was true most of
  the day on an 8 GB Mac (the compressor counts as used, and swap stays full after a peak). The percentages
  survive only as a fallback when the level can't be read.
- **2026-10-13 — The pressure alert follows live state.** `systemUnderPressure` = stuck, or (during a build)
  suggestions exist. An in-flight Claude evaluation or leftover suggestions no longer count; the refinement has
  a 90 s timeout and its answer is dropped if no longer wanted.
- **2026-12-23 — A design guide, from Apple's HIG.** `docs/DESIGN.md` turns the current Human Interface
  Guidelines (read on developer.apple.com, summarised in our own words with links) into rules per
  component and a review checklist; AGENTS.md makes every UI change follow it. Its **Open:** lines are
  the known gaps in today's views. AI Tools is the reference list: selection, context menu,
  double-click, Delete, `+`/`−` below, Trash instead of a confirmation, nothing in the Settings toolbar.
- **2026-12-23 — The app's own log is saved, capped at 1000 records, with causes.** Diagnosing the build
  that restarted every server took reading the code: the "paused N servers" line existed only in
  memory, the server logs had no times, and nothing said who stopped what. `AppLog` now writes every
  record to `activity.jsonl` and errors also to `errors.jsonl`, so routine records can't push an error
  out. Each file keeps its newest 1000 (`ActivityLog.limit`); past that it is rewritten atomically, so
  the CLI never reads half a file. Every start and stop takes a `cause`, and the CLI sends its caller
  (`CLAUDECODE` → "Claude Code", else the first ancestor that isn't a shell, plus the folder). Routine
  chatter (the volume engine pausing for silence, a build's free-RAM note) stays in memory only
  (`AppLog.trace`), so it doesn't spend the 1000. Only the app bundle writes: the test binaries that
  compile `AppLog` keep records in memory. No usage statistics, no per-request logging.
- **2026-12-22 — On a roomy Mac a build pauses the other servers only at critical pressure.** On a 24 GB Mac
  with four servers, the free-RAM estimate (total − active − wired − compressed below the build's heap + 2 GB)
  held on every build: macOS keeps RAM in use and a heap is a ceiling, not what the build takes. Each build
  then stopped and restarted every other project's server, dropping their tabs (seen 4 times in 6 minutes
  while two projects were building). `MemoryGuard.shouldPauseServersForBuild` now pauses under 16 GB, or at
  `kern.memorystatus_vm_pressure_level` 4 (critical), when the kernel would kill something itself. Warning
  (2) no longer counts. Supersedes the 2026-12-10 rule below.
- **2026-12-10 — A build pauses the other servers only when RAM is short.** Pausing every dev server for a build,
  and holding every other launch back while any build ran, was right on the 8 GB Mac. There, a build next to a
  multi-GB server was SIGKILLed by the kernel before V8 raised a clean OOM. On a 24 GB M6 it just interrupted work.
  `MemoryGuard.shouldPauseServersForBuild` keeps the old rule under 16 GB. Above that it pauses only on kernel
  pressure (level ≥ warning) or when free RAM (total − active − wired − compressed; file cache is reclaimable)
  is below the build's heap + 2 GB. Only builds that paused the servers make other projects' launches wait.

## Security

- **2026-10-13 — Env var keys are validated, values are redacted in logs.** Keys can't be shell-quoted, so only
  POSIX names are emitted; the logged launch line prints values as `•••` because the logs are read by agents.
- **2026-10-13 — The Claude model id is a positional parameter (`"$1"`)**, never interpolated; its stderr is
  discarded, not piped unread (a chatty run filled the pipe and hung the Doctor).
- **2026-10-13 — The IPC hub bounds its input.** 64 KB per request line; 5 s read/write timeouts per accepted
  socket.

## UI and performance

- **2026-10-13 — Only events animate, never resampling values.** One motion vocabulary (`Motion.swift`);
  animating meters / CPU % / uptime cost ~17 % of a core while idle.
- **2026-10-13 — A card's shadow belongs to its background shape**, not the card: derived from the content's
  alpha it re-rasterized and re-blurred the whole card on every content change (~18 % CPU idle).
- **2026-10-13 — Publish observed state only when it changes at display precision.** `@Observable` notifies on
  every reassignment, equal or not; the process list now follows the same rule as the meters.
- **2026-10-13 — Rows are `Equatable` on what they draw**; a stored closure is never equal to another, which
  re-rendered every row on every tick.
- **2026-10-13 — The notch menu is built on open and dropped on close.** A hosting controller keeps its
  SwiftUI graph live while the popover is closed.
- **2026-12-22 — Native components, by Apple's 2026 HIG.** Glass only on the functional layer (toolbar,
  terminal tabs, the floating panels and HUDs), never on content: the dashboard cards are a flat
  `.fill.quaternary` shape with no shadow. Settings is the `Settings` scene (⌘, in the App menu, last pane
  remembered), not a toolbar gear. Every toolbar item has a menu command (File ▸ Add Project…, Server ▸ Keep
  Awake, Window ▸ Doctor…/History…). The window title is the selected project, the subtitle its state.
  Meters are `Gauge`, the process list a sortable `Table`, empty states `ContentUnavailableView`, timers
  `Text(timerInterval:)` / `ProgressView(timerInterval:)` instead of 0.5–1 s `TimelineView`s, and fonts
  are text styles. Keep Awake went back to the round cup with the orange countdown ring and no menu arrow on
  2026-12-23: Damián's choice, since the native pull-down's filled cup didn't show that it was on.
  The menu-bar panel keeps inline buttons, never a `Menu` (see 2026-12-16 below).
- **2026-10-13 — The tab strip's scrollers are forced off through KVO on the `NSScrollView`.** Superseded
  2026-12-22: `.scrollIndicators(.never)` hides them, even with a mouse connected.
  `.scrollIndicators(.hidden)` is ignored on macOS with a mouse attached, and SwiftUI re-applies its own
  scroller settings after a one-time fix.
- **2026-10-13 — Panel overshoots the screen top by 2 pt.** With the shape's top edge exactly on the screen
  edge, the top physical pixel row stayed uncovered (a hairline of wallpaper over the notch bar).
- **2026-10-13 — On a display without a notch, the bar is centered at the top**, not pinned to the corner where
  the system's status items are.
- **2026-10-13 — Bare runtimes are named from argv + working directory** (`SystemSampler.runtimeName`, pure):
  `claude` and `node` rewrite their title, so argv alone says nothing. A generic folder name ("app") takes its
  parent; with nothing else it falls back to the owning app.
- **2026-10-13 — The quota readout lets numbers win over error text.** `claude -p '/usage'` also runs the
  user's hooks, whose failures print into the same output; a missing CLI is `command not found: claude` /
  `claude: command not found` or exit 127 — never another program's.
- **2026-10-13 — Saved Claude model ids migrate to the same tier** (`AppSettings.currentModel`), so a retired
  id can't leave the picker blank or make every call fail.
- **2026-11-27 — With an external display, the notch bar becomes one menu-bar item.** The notch bar
  sat over the built-in notch. The item has no background of its own. Logos and quota are drawn black or
  white from the button's `effectiveAppearance`, like the system's icons, and only the status rings and
  warnings are in colour. That is why it isn't a template image: a template loses every colour. A
  hand-drawn copy of macOS 27's privacy pill was tried and dropped, since no public API draws that pill.
  Its panel opens through
  `NSStatusItemExpandedInterfaceDelegate` (macOS 27) rather than target/action, so the menu bar tracks it like
  its own panels; macOS 26 keeps target/action. Details and measurements: `docs/MENU-BAR.md`.

## CLI for other programs

- **2026-10-14 — `awake add` extends rather than resets.** Adding to a running keep-awake pushes its deadline out
  without releasing the IOKit assertions (a release-and-retake could let the Mac sleep in between); on an
  indefinite one there is nothing to add. The reply is the state AFTER the action.
- **2026-10-14 — `quota` hides numbers when a provider is unusable**, as the notch does, and says why in `error`.
  Windows are classified by length (<= 1 day session, 6-8 days weekly) and anything else goes to `other` instead of
  being mislabelled — Codex's free plan reports a 30-day window. The Codex monitor starts on the first `quota` call
  (once, then self-refreshing) because it otherwise only runs when the notch is switched to GPT.
- **2026-10-14 — The notch's provider lives in `AppState`.** `shownQuotaSource` is the one source of truth for clicking the
  notch and `quota show|toggle`; the notch controller only redraws on `quotaSourceDidChange`. It was a private field of the
  controller, so nothing outside the view could read or set it. Still session-only (not persisted), as before.
- **2026-10-14 — The launch ETA is the median of the last 5 launches, and progress is split at the URL line.** One slow launch (first
  after a reboot, machine busy) would skew a last-value ETA; the median ignores it. `LaunchTiming.progress` runs elapsed/ETA but, when the
  moment the server prints its URL is known (stored per launch, median of 5), splits the bar there — a long compile followed by a quick
  finish no longer crawls then jumps. Capped at 0.95 so a long launch never shows 100 % before `ready`. CPU activity was rejected as a
  signal: noisy, and the URL line says more. The computed value is exposed (`launchProgress`) so clients don't reimplement it.
- **2026-10-14 — Port detection ignores command-echo lines** (`> …` from npm/pnpm, `$ …` from yarn). A URL inside a script (a `wait-on`
  target, a proxy) was taken for the port the server bound — and, found while timing launches, for the "URL printed" milestone.
- **2026-10-14 — A launch is timed to the first HTTP probe that answers, and only then.** A launch that crashes, is stopped, or
  is merely "assumed up" by the warm-up fallback records nothing, so a failed launch can't poison the ETA. Dev and preview are
  stored separately (`lastLaunchSeconds`, `lastPreviewLaunchSeconds`). `launchElapsed` exists only while *Launching…*: during a
  *Recycling…* back-off no launch is under way yet.
- **2026-10-14 — Force-close reaps by ownership tag only.** `stop --force` drops the project's runners (so it reads
  Idle and leaves the notch) and reaps tagged leftovers of that project; it never goes by folder or command line, so
  editors, terminals and Claude sessions there are safe. It is not `remove`.
- **2026-10-14 — `iconPath` shares the app's resolver.** `ProjectIconView.faviconPath` is what the window uses to pick
  a favicon, so the CLI and the app can't disagree.

## Volume

- **2026-10-15 — The software volume never starts without the System Audio Recording permission.** With it denied, a process tap
  still "succeeds" but delivers silence, while `mutedWhenTapped` silences the original — it would switch the Mac's audio off. The
  status comes from the TCC framework (`TCCAccessPreflight`, private — there is no public API, which is how macOS's own tools and
  open-source audio-capture apps read it); if it ever can't be read, the volume refuses to engage rather than guessing.
- **2026-10-15 — The engine counts as running only after its callback has been heard** (a 2 s heartbeat check), and a watchdog restarts
  it if the callback stalls. A device that starts but never calls back would leave the output muted with nothing playing.
- **2026-10-15 — The DSP is in C and runs on Core Audio's real-time thread** (no dispatch queue). The first spike used a
  user-interactive queue, which a busy 8 GB Mac can starve; the C side allocates nothing and takes no locks.
- **2026-10-15 — Gain is ramped (20 ms), starts from silence, and the level is persisted.** A gain jump clicks; an engine restart must
  never come back at full scale. Square-law curve: 50 % is a quarter of the amplitude, because loudness is heard logarithmically.
- **2026-10-15 — Hardware volume wins.** If the default output has a settable volume the commands drive it and nothing is intercepted;
  the tap exists only for outputs that have none. The tap excludes this process so our own output is never captured again.
- **2026-10-15 — Software volume is opt-in, and a volume command is the opt-in.** It reads all system audio and needs a permission, so it
  is off until asked; but answering `up` with `disabled` on a monitor that has no volume looked like a bug. The first up/down/set/mute on
  an output with none switches it on (and requests the permission). While the permission is pending, commands keep the requested level.
- **2026-10-15 — The feedback is macOS's own volume overlay, not a notch badge.** A badge in the notch was built first; the native
  overlay (private `OSDManager.showImage:…filledChiclets:totalChiclets:`, 16 blocks, on the display under the pointer) looks like the
  keyboard keys' and reads better, so the badge was removed. Core Audio changes never show the overlay by themselves.
- **2026-10-15 — eqMac was inspected before building this.** It installs an Audio Server plug-in (a virtual device with its own volume and
  mute controls, root required), so the system's keys and overlay work natively and the app only forwards the level to the real output.
  That needs a driver install; a tap does not, at the price of the keys not reaching an output that has no volume control.
- **2026-12-11 — On macOS 27 the software volume draws its own banner.** Control Center now draws the volume overlay (a banner
  top right, under the menu bar) and drops `OSDManager` volume requests from other apps: its log says
  `Ignore OSD request for: standardDiscreteVolume` (debug level, visible only with `log stream --level debug`). Every image code
  1–30 was tried; none produced a banner. So in software mode `VolumeBanner` draws a look-alike in the same place: Liquid Glass,
  the output's name, a speaker and a level bar, on the display under the pointer, fading 1.5 s after the last change. Hardware
  mode still calls `NativeVolumeHUD` (harmless when ignored). volumeHUD, MuteHUD and Halo took the same route.
- **2026-12-11 — A volume command asks for the permission when it was never asked.** Settings carried over to a new Mac kept the
  software volume on, but the privacy database had no answer, so every dial turn answered `permissionNeeded` and nothing showed
  macOS's prompt. A command now asks, at most once a minute.
- **2026-10-21 — A start is retried with a growing delay, never in a tight loop.** Each attempt builds a tap that mutes the original output;
  retrying instantly after a failure (and reacting to every device-list change, including the ones creating our own aggregate causes) once
  churned the audio server until the sound was unusable. Failures retry after 2, 4, 8, 15, 30, 30 s and then wait for the audio setup to change
  (signature of output UIDs + default, not the raw device list) or for `volume on` / `volume restart`.
- **2026-10-21 — The device is probed before anything is tapped.** `AudioOutput.deviceIsPlaying` opens a plain I/O callback on the real
  output and waits for it to fire. A wedged sink (an HDMI monitor after rapid switching) never calls back; the start then fails as
  `deviceNotPlaying` with nothing muted, and since that check is free it is repeated every 5, 10, 20, then 30 s for as long as it takes, so the
  volume engages on its own when the output plays again. A Core Audio call that never returns is reported as `audioServiceUnresponsive` after
  12 s and no further work is queued behind it.
- **2026-11-29 — The engine pauses while nothing plays, and two watchdogs guard it.** A running engine is an I/O client of
  the output. On an HDMI monitor, coreaudiod held `PreventUserIdleSystemSleep` and `PreventUserIdleDisplaySleep` on its behalf
  indefinitely (1 h 37 min and 3 h 42 min in `pmset -g log`), even in silence, so the Mac never slept. After 30 s with no other
  process running output on that device (`kAudioProcessPropertyIsRunningOutput` / `kAudioProcessPropertyDevices`), the engine pauses
  its I/O. It pauses at once if the screen is locked and nothing plays. The tap stays and is now `.muted` rather than `.mutedWhenTapped`, so the
  next sound can't come out at full volume before a process listener resumes the I/O (milliseconds).
  - **Watchdog ticks** (2 s, `VolumeEngineGuard.decide`) rebuild the engine in four cases: it is wired to a device id that is no
    longer the default (HDMI devices are re-created with the same UID), its heartbeat stops, the real device isn't running while apps
    play, or the tap delivers only digital silence for 20 s while apps play (once per stretch). After three rebuilds in 5 min the
    engine is stopped, so the original audio plays unmuted.
  - **Default-output change.** It stops a mis-wired engine at once instead of after the refresh debounce.
  - **Sleep watchdog** (1 min, `IOPMCopyAssertionsByProcess`). It pauses or stops the engine if coreaudiod has held an idle-sleep
    assertion *on Owl Monitor's behalf* (`AssertionOnBehalfOfPID`) for 5 min with nothing else playing.
  - **Screen lock.** It doesn't stop a playing engine: music playing while locked would otherwise jump to full volume.
    For display sleep, see the HDMI entry below.
  - **Silent probes of a dead output.** Each one opens I/O and earns a sleep assertion for ~10 s, so they are suspended while the
    display is asleep or locked.
- **2026-11-29 — "Nothing plays on the HDMI monitor" was the Mac's display audio driver, not the engine.** With Owl Monitor's
  volume off and coreaudiod restarted, a plain I/O callback on the MAG274Q still failed. The kernel's `DCPAVAudioDriver` (HDMI/DP
  audio through the display coprocessor) started its DMA with `_hostTime=0`, and coreaudiod logged `StartIOThread … Error 'stop'`
  for every client. Replugging the cable, restarting coreaudiod and sleeping the display didn't clear it. Owl Monitor can't repair
  that; it reports `deviceNotPlaying`, mutes nothing, and stops probing while the display sleeps.
- **2026-11-29 — No audio I/O on an HDMI / DisplayPort output while its link is down or settling.** The trigger was Owl Monitor.
  At 1 % battery the Mac hibernated with the engine still running, because the NSWorkspace sleep notice doesn't wait for the
  asynchronous teardown. At the wake (14:52:55), the log shows Owl Monitor's I/O contexts paused and resumed 1.3 s in, while the
  USB-C → DisplayPort → HDMI link was still re-training. Then come `DCPAVAudioInterface::handleOpen failed to create event source`
  ×9, and the driver stayed wedged until a reboot. Owl Monitor also rebuilt 2 s after any wake, and on launch and replug opened the
  device at once. Now:
  - **System sleep.** The engine is stopped synchronously from `IORegisterForSystemPower` (sleep waits for
    `IOAllowPowerChange`, bounded at 4 s), not from `NSWorkspace.willSleepNotification`.
  - **Display asleep.** The engine pauses its I/O even if music plays: a sleeping monitor can't play it, and the link is down.
  - **Settle before opening.** An `hdmi` / `dprt` output is opened (probe, start, resume, rebuild) only once the display has been
    awake 6 s and the device object has existed 5 s (`VolumeEngineGuard.settleRemaining`). With the display asleep the volume reports
    `waitingForDisplay` and touches nothing.
  - **Screen lock** still pauses only when nothing plays.
  - **Not covered.** Another app's own I/O across a forced sleep (closing the lid while music plays) is outside Owl Monitor's reach.
  - **The battery cost.** On 11-28 the Mac rebooted at 15:26. With the default output on the HDMI monitor, a coreaudiod audio
    context held `PreventUserIdleDisplaySleep` for 18 h 57 min, across the whole clamshell sleep. In 19 h of sleep the battery went
    80 % → 1 %, against 0–1 % on the previous nights' 10–12 h sleeps. The Mac then hibernated, and that hibernation is the wake
    above. Every system sleep now writes "system going to sleep — …" to the `app.owlmonitor.volume` log, so the next one can be checked.
- **2026-10-21 — Volume commands never wait on a start.** They answer within a few seconds (`reason: "starting"` while one is under way),
  because a `volume status` that hung for 40 s made the clients that poll it hang too.
- **2026-11-30 — Correction: the HDMI wedge comes from waking from hibernation, not from Owl Monitor.** It happened again,
  with Owl Monitor's audio closed. Its last line before the night's sleep was "system going to sleep — no audio engine open",
  and it opened nothing after the wake. At 17:05:06 the Mac woke from the hibernation the empty battery forced (SafeSleep Wake),
  and 2 s later `DCPAVAudioInterface::handleOpen failed` ×9 hit with no client involved; `_hostTime=0` followed for good. Ordinary
  display wakes and sleeps produce the same burst (17:53, 18:33, 19:01, 20:12, 22:12, 22:36, 23:04 the day before) and the
  driver recovers; only a hibernation wake leaves it wedged. The 11-29 entry above blamed Owl Monitor's I/O contexts
  open at that wake. They were there, but they weren't the cause. The settle and sleep guards stay: they are cheap and
  avoid I/O during link changes.
  - **Why it hibernated.** The battery drained with idle sleep working: the Mac slept at 00:16 and stayed asleep. The monitor
    comes through one USB-C cable (`Port-USB-C@1`, DisplayPort with a DP→HDMI converter, plus 52 W of USB-C PD). When the Mac
    sleeps, the DisplayPort transport goes inactive (00:16:06) and the power source switches to battery (00:16:30) for the rest
    of the night: 100 % → 1 % by 14:40, about 7 %/h while asleep. That is the setup's power path, not software. Power the Mac
    from its own charger, not through the display's cable.
- **2026-11-30 — Aggregate devices are left out of the outputs signature.** The engine's private aggregate is visible to Owl
  Monitor itself, so each start or teardown changed `AudioOutput.outputsSignature()`. `audioSetupChanged` then reset the retry
  back-off and retried 1 s later: a start that failed right after a display wake was retried every ~5 s, 62 times in 5 minutes,
  and each try muted and unmuted the output.

## Icons

- **2026-10-20 — A project's icon can come from its running server.** Frameworks like Next.js generate the favicon when serving (`app/icon.tsx`), so no
  file exists for the folder lookup to find. When a server becomes ready and the project has no icon FILE, `FaviconFetcher` reads the page's
  `<link rel="icon">` and downloads it into `Application Support/OwlMonitor/icons/`, so the icon survives with the server stopped. A file in the
  project always wins; the largest declared size (or a scalable icon) is chosen; only `localhost` is contacted — an icon hosted elsewhere is
  skipped, never fetched; the bytes must decode as an image and stay under 2 MB. Removing the project deletes its cached icon.

## Tests

- **2026-10-13 — Suites poll with a bound instead of sleeping fixed times.** The orphan and session suites
  flaked at load average ~16; reparenting to launchd and log streaming take as long as the machine allows.
- **2026-10-13 — Platform-binary env visibility is checked, not assumed.** CI runners run with SIP off, where
  `/bin/sleep`'s environment is readable.
