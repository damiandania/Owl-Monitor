# Using Owl Monitor from the terminal

While the Owl Monitor app is running it hosts a local hub (Unix socket at
`~/Library/Application Support/OwlMonitor/dm.sock`). Any terminal — or a Claude Code instance —
can drive it with the `owl-monitor` CLI instead of running the dev server directly.

## Commands

| Command | What it does |
|---------|--------------|
| `owl-monitor up [path] [--gb N] [--wait]` | Start + supervise a project (default: cwd). **Idempotent** — a no-op that reports the port if already running. Auto-detects pnpm/npm + framework. `--gb N` overrides the heap (and pins it). `--wait` blocks until the server is HTTP-ready and prints its URL (or exits non-zero with the failure cause). (`run` is an alias.) |
| `owl-monitor build [path]` | Build the project. Stops its dev server or preview while building — and, when RAM is short, pauses the other projects' dev servers — then **starts again everything it stopped** once the build ends (passed or failed). **Synchronous** — waits for the build, prints the tail of its output + a `✅`/`❌` verdict, and exits non-zero on failure. On failure it also prints `↳ full build log: <path>`; read the **whole** error with `owl-monitor logs [path] --build`. In auto mode the build heap autoscales **4 → 6 → 8** on OOM (independent from the dev server; learned level persisted). See `docs/HEAP-AND-BUILD.md`. |
| `owl-monitor status [--json]` | List **every known** project (idle or running) with state + port. `--json` adds a machine-readable array with `ready`, `url`, `pid`, `exitCode`, `lastError`, `logPath`, `buildLogPath` — everything an agent needs to operate and diagnose. |
| `owl-monitor stop [path] [--all]` | Stop one project's server (default: cwd), or `--all` of them. |
| `owl-monitor restart [path]` | Relaunch the project's server. Works from **any** state — including `Failed`/`Idle` (relaunches), not just a live server. |
| `owl-monitor remove [path]` | Stop the server and **forget** the project (removes it from `projects.json`). Aliases: `rm`, `forget`. |
| `owl-monitor logs [path] [-f]` | Print, or follow with `-f`, **that project's own** dev-server log (default: cwd). One log file per project. |
| `owl-monitor logs [path] --build` | Print the **whole** output of the last build for that project — the full error, not the tail `owl-monitor build` shows. |
| `owl-monitor activity [path] [-n N] [--json] [-f]` | **What Owl Monitor did and why**, newest last: every server start / stop / restart with its **cause** (a build that paused it for RAM, idle auto-stop, hung → restarted, a crash auto-restart, a notification, or which CLI caller — "owl-monitor up — Claude Code in ~/Dev/X"), builds and their result, memory decisions, orphans it closed, errors. A path keeps that project's records. `-n` how many (default 50, `0` = all kept), `--json` machine-readable, `-f` keep printing new ones. Reads the files directly, so it works with the app closed. Alias: `events`. |
| `owl-monitor errors [path] [-n N] [--json] [-f]` | Only the errors: crashes it gave up on, failed builds (with the log path), spawn failures, unreadable files. Kept in a file of their own so routine activity never pushes them out. |
| `owl-monitor version` | Print the version (aliases: `-v`, `--version`). |
| `owl-monitor docs` | Print help (aliases: `--help`, `-h`). |

Paths default to the current directory and are resolved to **absolute**. Invalid input fails loudly:
a path that isn't a project folder (no `package.json` / Deno config) is rejected; unknown flags and a
malformed `--gb` (non-positive / non-integer) error with a clear message and a non-zero exit. The Dev
Monitor app hosts the hub; if it isn't running the CLI **starts it automatically** (via LaunchServices)
and waits for the hub before issuing the command.

## Readiness — don't poll the port yourself

A dev server often prints `Local: http://localhost:PORT` long before it actually accepts HTTP (e.g.
~25s of Vite/Nuxt compilation). Owl Monitor stays `Launching…` during warm-up and only flips to
`Running` after the **first successful HTTP probe** — it never recycles during warm-up. So:

- `owl-monitor up --wait` blocks until ready and prints `ready: http://localhost:PORT/` (or the cause on failure).
- `owl-monitor status --json` exposes `ready` (bool) and `url` — read those instead of `curl`-ing the port.

## Diagnosing a failure — without reading internal files

When a server fails, `status --json` carries the cause so you can self-correct:

- `state` — e.g. `Failed: out of memory — relaunch with more heap (e.g. owl-monitor up --gb 8)`
- `exitCode` — the last process exit code
- `lastError` — a human-readable cause with a remedy when known (OOM is detected and the heap fix is suggested)
- `lastChange` — when and why the server last started or stopped, e.g. `stopped 2026-12-23 10:14:05 — the build of Portfolio paused it for RAM`

A server that **stopped or restarted without you asking** has its reason in the activity log:
`owl-monitor activity <path>` (and `owl-monitor errors` for failures only). Don't guess from timing.

For a **build** failure the server fields don't carry the compiler error — the build tail is printed by
`owl-monitor build`, and the complete output (real error header included, not just the tail) is at
`owl-monitor logs [path] --build`.

```jsonc
// owl-monitor status --json
[
  { "name": "MiddleSpace", "path": "…/MiddleSpace", "state": "Running · :3000",
    "ready": true, "url": "http://localhost:3000/", "pid": 12345, "port": 3000,
    "logPath": "…/OwlMonitor/logs/MiddleSpace-CA6AA3C8.log" }
]
```

## Memory (heap)

The heap maps to `NODE_OPTIONS=--max-old-space-size`. It is **deterministic**:

- **Auto** (default): the project's *learned* level — 4 GB to start, climbing on each out-of-memory and
  remembered — never a stale stored value. (This is the fix for the 1 GB → OOM bug.) With several
  servers running it is trimmed to an even share of the RAM left after macOS (**Settings → General →
  Memory → Share RAM between servers**): on an 8 GB Mac, 4 GB alone, 3 GB each for two, 2 GB each for
  three — never below what the project already ran out of memory at.
- **Manual**: `owl-monitor up --gb N` pins an explicit value (and turns auto off).
- Always **floored** at 2 GB and **capped at physical RAM**. If you ask for more than the machine
  has, the launch reports it: `launched X (Nuxt, 8 GB — capped from 99 GB to fit 8 GB RAM)`; when the
  shared-RAM budget trimmed it, it says so too: `launched X (Nuxt, 3 GB — shared: trimmed from 4 GB so
  the servers running fit 8 GB RAM)`.
- **OOM recovery**: a crash that looks like a V8 out-of-memory is retried once with a bigger heap; if
  it still can't fit, the server is left `Failed` with an OOM `lastError` suggesting `--gb`.

## Keep awake, quota, force-close

```bash
owl-monitor awake status --json     # {"active":true,"indefinite":false,"until":"2026-10-14T22:05:28Z","remainingSeconds":3600}
owl-monitor awake add 30            # off → on for 30 min; on → 30 min added to what's left (1–1440; on "indefinitely" nothing changes)
owl-monitor awake off
owl-monitor quota --json            # claude / codex: status, session (5 h) and weekly windows → percentLeft, percentUsed, resetsAt
owl-monitor quota --refresh         # re-read both providers first (a few seconds)
owl-monitor status --json --no-launch   # any command: if the app is closed, exit 3 instead of opening it (for pollers)
owl-monitor quota show codex        # make the notch show Codex (or claude); `quota toggle` flips it. Reply has "shown": "codex"
owl-monitor stop <path> --force     # close everything Owl Monitor runs for the project; it leaves the notch (state "Idle")
```

- `volume` is the system volume and, for an output with none, a software one:

  ```bash
  owl-monitor volume status --json   # {"active":true,"device":"MacBook Air Speakers","enabled":false,"mode":"hardware","muted":false,"percent":69,"permission":"undetermined","reason":null}
  owl-monitor volume up | down       # one step of 1/16 (0 6 13 19 25 31 38 44 50 56 63 69 75 81 88 94 100); `up` also unmutes
  owl-monitor volume set 40 | mute | unmute
  owl-monitor volume on | off        # the SOFTWARE volume, for outputs with no hardware volume (an HDMI monitor). The first
  #                                    up/down/set/mute on such an output turns it on by itself, so `on` is only needed to switch it off/on explicitly.
  ```

  `mode` is `hardware` (the output has a volume; the commands drive the real one), `software` (Owl Monitor applies it), or `off`
  (`active:false`, with `reason`: `disabled`, `permissionNeeded`, `permissionPrompt`, `permissionDenied`, `permissionUnknown`,
  `noOutput`, `sleeping`, `failed: …`). When inactive the commands change nothing (while waiting on the permission they keep the level you
  asked for, and the engine starts at it once macOS allows). Every change shows a volume banner (on the software volume, Owl Monitor's own, top right, because macOS doesn't draw one for an output with no volume). `volume on` — or any command while macOS was never asked —
  brings up macOS's System Audio Recording prompt; if it was refused, allow Owl Monitor under System Settings › Privacy & Security. The software volume follows the
  default output (switching to headphones hands the volume to them), and is square-law (50 % is −12 dB).
  In `software` mode, `engine` is `playing` or `idle`. `idle` means paused: nothing else has played for 30 s, so the audio server
  stops keeping the Mac and the HDMI display awake for it. The first sound resumes it within milliseconds, with the tap still
  muting, so there is no full-volume blast. Diagnose with
  `/usr/bin/log show --predicate 'subsystem == "app.owlmonitor.volume"' --info --last 1h` (the full path: in zsh, `log` is a shell builtin) and `pmset -g assertions`
  (look for coreaudiod held on Owl Monitor's behalf).

- `awake` drives the same switch as the toolbar cup, so what the CLI does is what the app shows.
- `quota` reports what the notch shows. `status` is `ok`, `pending` (no reading yet — Codex starts on the first call), or an error
  (`signedOut`, `notInstalled`, `unavailable`, with `error` set and the numbers hidden). A window that is neither 5 h nor 7 d
  (Codex's free plan has a 30-day one) is listed under `other` with its `windowMinutes`.
- `stop --force` (alias `close`) is **not** `remove`: the project stays. It stops the server, preview, worker and build, drops
  them (so the project is `Idle` and leaves the notch, unlike a plain stop, which leaves it `Stopped`), and reaps leftover process
  trees of THAT project by their ownership tag — never by folder, so an editor or terminal there is untouched. Returns at once.

## Supervision

- **One supervised server per project**, keyed by path — several projects run at once. `up` is
  idempotent per project; `status` lists them all.
- **Hang detection**: a server that stops responding is recycled (kill tree + relaunch).
- **Crash auto-revive**: a server that *was* healthy then dies is auto-restarted with exponential
  backoff (1s, 2s, 4s), bounded to 3 attempts per stable run — and the **port is pinned** across
  restarts so it doesn't drift (3000 → 3001). A server that never became healthy (a config error) is
  left `Failed` rather than looped.
- **No port collisions**: a project with no fixed port gets a concrete free one that no sibling session
  holds or is about to bind, and keeps it across restarts while it's still free.
- **No zombie servers**: every launch is tagged `OWL_MONITOR_PROJECT=<id>:<kind>`. If Owl Monitor quits
  unexpectedly, the next launch finds the trees it left running, stops them and starts them again under
  supervision (a notification says which); a 30 s sweep catches stragglers. A leader that dies first has
  its children swept at once. Untagged processes — a server you started yourself — are never touched.
- **Launch progress**: Owl Monitor times each launch (from *Launching…* to the first successful health probe) and keeps the last 5 per project
  (`launchSeconds`; the production preview has its own). While a server is *Launching…*, `status --json` carries `launchElapsed`, `launchETA` —
  the expected TOTAL (the **median** of those 5, so one slow launch can't skew it) — and `launchProgress`, a ready-made 0–0.95: elapsed / ETA,
  split at the moment the server prints its URL ("Local: http://…") when that is known, so a server that compiles for a long time and then
  finishes quickly is followed instead of crawled through. It stops at 0.95 and `ready` fills the rest. All three are null/absent on a first
  launch and in every other state, including *Recycling…*.
- **Idle servers** (opt-in, **Settings → General → Memory → Stop idle servers**): a dev server or preview
  with no connection from outside and no output for the chosen time is stopped, with a notification.
- A notification subsystem failure can never take the app down — supervision is crash-proof.

## Logs

Each project has its **own** dev-server log file under `~/Library/Application Support/OwlMonitor/logs/`
(`<name>-<id>.log`), retained across runs (a crash log survives the next launch). `owl-monitor logs
[path]` resolves and prints it; `-f` follows it live.

Builds get their **own** file too (`<name>-<id>.build.log`, rewritten fresh each build), holding the
**complete** build output — the in-app terminal pane and the `owl-monitor build` tail only show a
slice, so a big tool dump (e.g. a Rollup `watchFiles` object) can push the real message off the top.
`owl-monitor logs [path] --build` prints the whole thing.

Every start, stop, exit, crash and health line in a server's log carries the time (`[10:14:05] stop:
SIGTERM → kill tree 123 — the build of Portfolio paused it for RAM`), and each run's header its date
and cause, so a log can be matched against the activity log and the other projects' logs.

Owl Monitor's **own** log — what it did and why — is `activity.jsonl` next to them, and its errors
also go to `errors.jsonl`. Each keeps its newest **1000** records (one JSON object per line: `date`,
`level` info / warning / error, `message`, `project`, `path`, `cause`). Read them with `owl-monitor
activity` / `owl-monitor errors`.

## For Claude Code / agents in other terminals

Route dev servers and JS builds through the app instead of running them directly:

```bash
owl-monitor up --wait     # instead of `npm run dev` / `pnpm dev` / `nuxt dev` — blocks, prints the URL
owl-monitor build         # instead of `npm run build` (runs alongside the server); ✅/❌ + non-zero on failure
owl-monitor logs --build  # after a ❌ build: the WHOLE error, not just the printed tail
owl-monitor status --json # ready/url/pid/exitCode/lastError/lastChange per project (parseable)
owl-monitor activity .    # why this project's server stopped / restarted, its builds, its errors
owl-monitor errors        # every recorded failure, all projects
```

so Owl Monitor supervises each one — auto-recycle on hang, auto-revive on crash, live resource
graphs, notifications — and you keep every server under one observable place.

This is enforced machine-wide by a **Claude Code hook** that hard-blocks raw `npm run dev` /
`nuxt dev` / framework builds and points back at `owl-monitor` (with `--help` / `status --json` for the
full surface). See [`integrations/claude/`](../integrations/claude/) to install it. Because the app is
launched by LaunchServices (its environment has no `CLAUDECODE`/`AI_AGENT` vars), routing through it
also sidesteps Nuxt's agent-only dev-lock; servers are additionally spawned with `NUXT_IGNORE_LOCK=1`.

## Notes

- Editing `projects.json` by hand does **not** hot-reload — the app reads it at launch (and prunes
  entries whose folder no longer exists). Use the CLI (`up` / `remove`) instead of editing the file.
- A server you start **outside** the app is still identified in the activity table and menu-bar list
  as *project :port* (in **indigo**, vs blue for supervised ones) — but it isn't supervised: only
  servers started through Owl Monitor are health-probed, recycled and auto-revived.
