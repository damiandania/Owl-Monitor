import Foundation

// Headless tests for ResourceAdvisor's pure logic: snapshot rendering + tolerant JSON parsing.

var fail = 0
func check(_ cond: Bool, _ msg: String) {
    if cond { print("PASS \(msg)") } else { print("FAIL \(msg)"); fail = 1 }
}

// --- snapshotText ---
let procs = [
    ResourceAdvisor.Proc(pid: -1, name: "MiddleSpace :3000", cpuPerCore: 140, memMB: 900, managedDev: true),
    ResourceAdvisor.Proc(pid: 4242, name: "Code Helper", cpuPerCore: 88, memMB: 1200, managedDev: false),
]
let snap = ResourceAdvisor.snapshotText(systemCPU: 75, systemMemPercent: 80, coreCount: 8, procs: procs)
check(snap.contains("System CPU: 75% of 8 cores"), "snapshot: system cpu line")
check(snap.contains("[DEV SERVER — managed by Owl Monitor]"), "snapshot: managed tag")
check(snap.contains("[foreign]"), "snapshot: foreign tag")
check(snap.contains("pid 4242"), "snapshot: foreign pid")

// --- parse: clean JSON ---
let names: [Int32: String] = [-1: "Dev server", 4242: "Code Helper"]
let clean = """
{"summary":"machine is busy","recommendations":[
  {"pid":-1,"action":"stop_dev_server","severity":"medium","reason":"idle server"},
  {"pid":4242,"action":"close_process","severity":"high","reason":"runaway helper"},
  {"pid":99,"action":"keep","severity":"low","reason":"fine"}
]}
"""
let r1 = ResourceAdvisor.parse(clean, names: names)
check(r1.summary == "machine is busy", "parse: summary")
check(r1.recs.count == 3, "parse: 3 recs")
// sorted by severity desc → high first
check(r1.recs.first?.action == .closeProcess, "parse: high severity first")
check(r1.recs.first?.severity == .high, "parse: severity high")
check(r1.recs.first?.name == "Code Helper", "parse: pid→name mapping")
let devRec = r1.recs.first { $0.id == -1 }
check(devRec?.action == .stopDevServer, "parse: stop_dev_server action")
check(devRec?.managed == true, "parse: dev rec is managed")
let foreign = r1.recs.first { $0.id == 4242 }
check(foreign?.managed == false, "parse: foreign rec not managed")

// --- parse: JSON wrapped in prose + code fence (tolerant extraction) ---
let messy = """
Here is my analysis:
```json
{"summary":"ok","recommendations":[{"pid":7,"action":"investigate","severity":"low","reason":"meh"}]}
```
Hope that helps!
"""
let r2 = ResourceAdvisor.parse(messy, names: [7: "node"])
check(r2.summary == "ok", "parse: extracts JSON from prose")
check(r2.recs.count == 1 && r2.recs.first?.action == .investigate, "parse: investigate action")
check(r2.recs.first?.name == "node", "parse: name fallback from map")

// --- parse: garbage → empty, no crash ---
let r3 = ResourceAdvisor.parse("totally not json", names: [:])
check(r3.recs.isEmpty, "parse: garbage yields no recs")

// --- heuristicKills: excludes protected + managed, ranks by impact, caps at 4 ---
let pool = [
    ResourceAdvisor.Proc(pid: -1, name: "MiddleSpace :3000", cpuPerCore: 200, memMB: 900, managedDev: true),
    ResourceAdvisor.Proc(pid: 10, name: "WindowServer", cpuPerCore: 150, memMB: 500, managedDev: false),
    ResourceAdvisor.Proc(pid: 11, name: "Visual Studio Code Helper", cpuPerCore: 120, memMB: 800, managedDev: false),
    ResourceAdvisor.Proc(pid: 12, name: "Google Chrome Helper", cpuPerCore: 90, memMB: 2000, managedDev: false),
    ResourceAdvisor.Proc(pid: 13, name: "node (orphan)", cpuPerCore: 60, memMB: 1500, managedDev: false),
    ResourceAdvisor.Proc(pid: 14, name: "some-daemon", cpuPerCore: 40, memMB: 300, managedDev: false),
    ResourceAdvisor.Proc(pid: 15, name: "another", cpuPerCore: 30, memMB: 200, managedDev: false),
]
let kills = ResourceAdvisor.heuristicKills(procs: pool)
let killIDs = Set(kills.map { $0.id })
check(!killIDs.contains(-1), "heuristic: excludes managed dev tree")
check(!killIDs.contains(10), "heuristic: excludes WindowServer")
check(!killIDs.contains(11), "heuristic: excludes editor (VS Code)")
check(kills.count <= 4, "heuristic: caps at 4")
check(kills.first?.id == 12, "heuristic: heaviest first (Chrome)")
check(kills.allSatisfy { $0.action == .closeProcess }, "heuristic: all close_process")

// --- looksLikeDevServer: orphan dev-server detection (for auto-close) ---
check(ResourceAdvisor.looksLikeDevServer(argv: "node /Users/d/proj/node_modules/.bin/nuxt dev"),
      "orphan: matches a real nuxt dev server")
check(ResourceAdvisor.looksLikeDevServer(argv: "node /x/node_modules/vite/bin/vite.js"),
      "orphan: matches a vite dev server")
check(ResourceAdvisor.looksLikeDevServer(argv: "node /x/node_modules/.bin/next dev -p 3001"),
      "orphan: matches a next dev server")
check(!ResourceAdvisor.looksLikeDevServer(argv: "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper (Plugin).app … extensions/vue.volar/server.js"),
      "orphan: does NOT match an editor language server")
check(!ResourceAdvisor.looksLikeDevServer(argv: "/Applications/Google Chrome.app/… Google Chrome Helper --type=renderer"),
      "orphan: does NOT match a Chrome renderer")
check(!ResourceAdvisor.looksLikeDevServer(argv: "yes"), "orphan: does NOT match a bare command")
// A test runner whose name only starts like a framework binary is not a server (`.bin/vite` ⊂ `.bin/vitest`).
check(!ResourceAdvisor.looksLikeDevServer(argv: "/bin/sh /Users/d/proj/node_modules/.bin/vitest run"),
      "orphan: does NOT match pnpm's vitest shim (vitest ≠ vite)")
check(!ResourceAdvisor.looksLikeDevServer(argv: "node /Users/d/proj/node_modules/.bin/vitest"),
      "orphan: does NOT match vitest in watch mode")
check(!ResourceAdvisor.looksLikeDevServer(argv: "node /x/node_modules/.bin/next-sitemap"),
      "orphan: does NOT match a next-* tool")
check(ResourceAdvisor.looksLikeDevServer(argv: "node /x/node_modules/.bin/vite --port 5173"),
      "orphan: still matches a bare vite dev server")
check(ResourceAdvisor.looksLikeDevServer(argv: "node /x/node_modules/.bin/astro"),
      "orphan: still matches a binary at the end of argv")

// A build/prepare/lint invocation matches a framework's bare binary-path pattern too (e.g.
// `.bin/nuxt`), but it's a one-shot step, not a server — must NOT be mislabeled as one (it would
// otherwise show as a fake "server" row in the Activity table, offered a kill button, etc).
check(!ResourceAdvisor.looksLikeDevServer(argv: "node /Users/d/proj/node_modules/.bin/nuxt build"),
      "orphan: does NOT match a nuxt BUILD (bare binary path + build)")
check(!ResourceAdvisor.looksLikeDevServer(argv: "node /Users/d/proj/node_modules/nuxt/bin/nuxt.mjs build"),
      "orphan: does NOT match a nuxt BUILD via the resolved .mjs binary path")
check(!ResourceAdvisor.looksLikeDevServer(argv: "node /Users/d/proj/node_modules/.bin/nuxt prepare"),
      "orphan: does NOT match nuxt prepare")
check(!ResourceAdvisor.looksLikeDevServer(argv: "node /x/node_modules/.bin/vite build"),
      "orphan: does NOT match a vite BUILD")
check(!ResourceAdvisor.looksLikeDevServer(argv: "node /x/node_modules/.bin/next build"),
      "orphan: does NOT match a next BUILD")
check(!ResourceAdvisor.looksLikeDevServer(argv: "node /x/node_modules/.bin/astro build"),
      "orphan: does NOT match an astro BUILD")
// The explicit "<fw> dev"/"<fw> preview" patterns still work fine on their own (no bare-path
// ambiguity), and a bare-path match with NO build-ish token alongside it still passes.
check(ResourceAdvisor.looksLikeDevServer(argv: "node /Users/d/proj/node_modules/.bin/nuxt preview"),
      "orphan: still matches nuxt preview (bare path, no build token)")
check(ResourceAdvisor.looksLikeDevServer(argv: "node /x/node_modules/.bin/next start"),
      "orphan: still matches next start (bare path, no build token)")

// A preview/production server that skips the framework CLI entirely (runs the built bundle
// directly) must still be identified — this is what an unsupervised `npm run preview`-style
// process looks like in `ps`/argv (e.g. Nuxt/Nitro's `node .output/server/index.mjs`).
check(ResourceAdvisor.looksLikeDevServer(argv: "node --env-file=.env /Users/d/proj/.output/server/index.mjs"),
      "orphan: matches a Nitro (Nuxt) preview bundle")
check(ResourceAdvisor.looksLikeDevServer(argv: "node /Users/d/proj/.next/standalone/server.js"),
      "orphan: matches a Next.js standalone bundle")
check(ResourceAdvisor.looksLikeDevServer(argv: "node /Users/d/proj/.svelte-kit/output/server/index.js"),
      "orphan: matches a SvelteKit adapter-node bundle")
// The framework-CLI preview subcommands already match via the bare binary-path entries (no "dev"
// qualifier), so they don't need a bundle-path pattern of their own.
check(ResourceAdvisor.looksLikeDevServer(argv: "node /Users/d/proj/node_modules/.bin/nuxt preview"),
      "orphan: matches nuxt preview (via the bare binary path)")
check(ResourceAdvisor.looksLikeDevServer(argv: "node /Users/d/proj/node_modules/.bin/next start"),
      "orphan: matches next start (via the bare binary path)")

// --- memorySnapshotText: RAM/swap lines + biggest consumer first ---
let memProcs = [
    ResourceAdvisor.Proc(pid: 1, name: "Small", cpuPerCore: 0, memMB: 100, managedDev: false),
    ResourceAdvisor.Proc(pid: 2, name: "Chrome", cpuPerCore: 0, memMB: 3700, managedDev: false),
    ResourceAdvisor.Proc(pid: 3, name: "Server", cpuPerCore: 0, memMB: 2000, managedDev: true),
]
let memSnap = ResourceAdvisor.memorySnapshotText(totalMemGB: 8, usedPercent: 80,
                                                 swapUsedGB: 9.1, swapTotalGB: 10, procs: memProcs)
check(memSnap.contains("Physical RAM: 8.0 GB, 80% used"), "memory: RAM line")
check(memSnap.contains("Swap: 9.1 / 10.0 GB used"), "memory: swap line")
let chromeIdx = memSnap.range(of: "Chrome").map { memSnap.distance(from: memSnap.startIndex, to: $0.lowerBound) } ?? -1
let smallIdx = memSnap.range(of: "Small").map { memSnap.distance(from: memSnap.startIndex, to: $0.lowerBound) } ?? -1
check(chromeIdx >= 0 && smallIdx >= 0 && chromeIdx < smallIdx, "memory: biggest consumer (Chrome) listed first")
check(memSnap.contains("[dev server — managed]"), "memory: managed dev server tagged")

print(fail == 0 ? "ALL ADVISOR TESTS PASSED" : "SOME ADVISOR TESTS FAILED")
exit(Int32(fail))
