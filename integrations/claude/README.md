# Claude Code integration — route dev servers through Owl Monitor

A **PreToolUse hook** that makes every Claude Code session on this machine route dev servers and
JS/framework builds through the Owl Monitor app instead of running them directly. It hard-blocks
raw commands and tells Claude to use the `owl-monitor` CLI.

## Why

Owl Monitor is the single authority that supervises **one dev server per project**. Starting a
server (or a build) directly fights it:

- two servers on the same project collide on the build dir (e.g. Nuxt's `.nuxt` → `component-meta`
  errors) and on the port;
- Nuxt's agent-only **dev-lock** (`Another Nuxt dev server is already running`) trips inside any
  Claude Code terminal, because `std-env` sees `CLAUDECODE` / `AI_AGENT` and enables locking;
- the pressure auto-killer may treat the stray server as an orphan and kill it.

Routing through the app avoids all of this — and because the app is launched by LaunchServices (no
agent env vars), Nuxt's dev-lock never fires for app-spawned servers.

## What it intercepts

| Raw command (blocked) | Use instead |
|---|---|
| `npm/pnpm/yarn/bun run dev`, `nuxt/next/astro/vinxi dev`, `vite`, `ng serve`, `webpack serve`, … | `owl-monitor up "<dir>" --wait` (blocks until ready, prints the URL) |
| `npm/pnpm/yarn/bun run build`, `nuxt/next/astro/vite build`, … | `owl-monitor build "<dir>"` (synchronous; ✅/❌ verdict) |

The block message also points to `owl-monitor status --json` (per-project `ready`/`url`/`pid`/
`exitCode`/`lastError`) and `owl-monitor --help` for the full surface, so an agent can operate and
self-diagnose without curling the port or reading internal files.

**Capturing a failing build's error.** `owl-monitor build` prints only the *tail* of the build
output — enough for most errors, but a big tool dump (e.g. a Rollup `watchFiles` object) can push the
real message off the top. So on failure it also prints `↳ full build log: <path>`, and the whole
build output is always readable with:

```bash
owl-monitor logs "<dir>" --build      # the ENTIRE last build — the real error header, not the tail
```

This is the reliable way for an agent to read a build error in full instead of guessing from a
truncated tail.

It deliberately does **not** touch `xcodebuild`, `go build`, `cargo build`, `docker build`,
`make`, `npm install`, `npm test`, `npm run dev:<variant>`, or any command that already calls
`owl-monitor`. There is **no inline escape hatch**: dev/build/preview launches always route through
the app. To run one unsupervised, uninstall the hook (Settings → AI Tools → Owl Monitor → Claude Code).

## Install

**Easiest — from the app:** Owl Monitor → **Settings → AI Tools → Owl Monitor → Claude Code** → **Install**
(and **Uninstall hook** to remove it). It writes the script to `~/.claude/hooks/` and adds the
PreToolUse entry to `~/.claude/settings.json`, preserving your other settings. Restart Claude Code
afterwards (hooks load at session start).

### Manual (user-global)

1. Copy the hook somewhere stable and make it executable:

   ```bash
   mkdir -p ~/.claude/hooks
   cp integrations/claude/route-dev-through-owlmonitor.sh ~/.claude/hooks/
   chmod +x ~/.claude/hooks/route-dev-through-owlmonitor.sh
   ```

2. Merge this into `~/.claude/settings.json` (see `settings.snippet.json`):

   ```json
   {
     "hooks": {
       "PreToolUse": [
         {
           "matcher": "Bash",
           "hooks": [
             { "type": "command",
               "command": "bash /Users/<you>/.claude/hooks/route-dev-through-owlmonitor.sh" }
           ]
         }
       ]
     }
   }
   ```

3. Restart Claude Code (hooks load at session start).

## How it works

Claude Code runs the hook before every Bash tool call, passing the call as JSON on stdin. The
script extracts `.tool_input.command` with `plutil` (ships with macOS — no `jq` needed), matches it
against the dev/build patterns, and on a match writes guidance to **stderr** and exits **2**, which
makes Claude Code block the call and feed that guidance back to the model. Anything else exits 0
(allowed). Requires only the Owl Monitor `owl-monitor` CLI on `PATH` (`~/.local/bin`).
