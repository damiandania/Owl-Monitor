import Foundation

// Tests the CLI argument parser (DMParse) — the regressions behind the broken `--gb` handling,
// silently-ignored unknown flags, and unresolved relative paths.

var fail = 0
func chk(_ c: Bool, _ l: String, _ d: String = "") {
    print((c ? "PASS " : "FAIL ") + l + (d.isEmpty ? "" : " — " + d)); if !c { fail += 1 }
}

// --gb consumes its value in ANY position and validates a positive integer.
let g1 = DMParse.parse(["--gb", "8", "/proj"], boolFlags: [], allowGB: true)
chk(g1.error == nil && g1.gb == 8 && g1.positionals == ["/proj"], "gb before path", g1.error ?? "")
let g2 = DMParse.parse(["/proj", "--gb", "8"], boolFlags: [], allowGB: true)
chk(g2.error == nil && g2.gb == 8 && g2.positionals == ["/proj"], "gb after path")
let g3 = DMParse.parse(["--gb=4"], boolFlags: [], allowGB: true)
chk(g3.error == nil && g3.gb == 4, "gb= form")

// Malformed --gb fails loudly (was: treated 'abc' as a path, '0' as a project name).
chk(DMParse.parse(["--gb", "abc"], boolFlags: [], allowGB: true).error != nil, "gb abc rejected")
chk(DMParse.parse(["--gb", "0"], boolFlags: [], allowGB: true).error != nil, "gb 0 rejected")
chk(DMParse.parse(["--gb", "-5"], boolFlags: [], allowGB: true).error != nil, "gb -5 rejected")
chk(DMParse.parse(["--gb"], boolFlags: [], allowGB: true).error != nil, "gb missing value rejected")

// A bare positional that isn't a --gb value is preserved.
let p1 = DMParse.parse(["abc"], boolFlags: [], allowGB: true)
chk(p1.error == nil && p1.positionals == ["abc"], "bare positional kept")

// Unknown flags are rejected, not silently ignored.
chk(DMParse.parse(["--bogus"], boolFlags: ["--json"], allowGB: false).error != nil, "unknown flag rejected")
let u2 = DMParse.parse(["--json"], boolFlags: ["--json"], allowGB: false)
chk(u2.error == nil && u2.flags.contains("--json"), "known bool flag accepted")
let w = DMParse.parse(["/proj", "--gb", "8", "--wait"], boolFlags: ["--wait"], allowGB: true)
chk(w.error == nil && w.gb == 8 && w.flags.contains("--wait") && w.positionals == ["/proj"], "up --gb N --wait together")
chk(DMParse.parse(["--gb", "8"], boolFlags: [], allowGB: false).error != nil, "gb rejected when command disallows it")

// Path resolution: relative resolves against cwd, normalizes, leaves absolute alone.
chk(DMParse.absolutePath("/a/b") == "/a/b", "abs stays abs")
chk(DMParse.absolutePath("foo", cwd: "/work") == "/work/foo", "relative resolves against cwd")
chk(DMParse.absolutePath("../x", cwd: "/work/sub") == "/work/x", "normalizes ..")

// --no-launch: global, anywhere, removed before the subcommand parses its own flags.
let n1 = DMParse.extractNoLaunch(["status", "--json", "--no-launch"])
chk(n1.noLaunch && n1.args == ["status", "--json"], "--no-launch after the flags is taken out")
let n2 = DMParse.extractNoLaunch(["--no-launch", "quota", "--json"])
chk(n2.noLaunch && n2.args == ["quota", "--json"], "--no-launch before the command is taken out")
let n3 = DMParse.extractNoLaunch(["awake", "status"])
chk(!n3.noLaunch && n3.args == ["awake", "status"], "without it nothing changes")
chk(DMParse.parse(Array(n1.args.dropFirst()), boolFlags: ["--json"], allowGB: false).error == nil,
    "the command's own parser never sees --no-launch")

// Integer flags (`activity -n 20`): either form, any position; a bad value fails loudly.
let i1 = DMParse.parse(["-n", "20", "/p", "--json"], boolFlags: ["--json"], allowGB: false, intFlags: ["-n"])
chk(i1.error == nil && i1.ints["-n"] == 20 && i1.positionals == ["/p"] && i1.flags == ["--json"], "-n 20 is read with its value")
let i2 = DMParse.parse(["-n=5"], boolFlags: [], allowGB: false, intFlags: ["-n"])
chk(i2.error == nil && i2.ints["-n"] == 5, "-n=5 is read inline")
chk(DMParse.parse(["-n", "x"], boolFlags: [], allowGB: false, intFlags: ["-n"]).error != nil, "-n x is an error")
chk(DMParse.parse(["-n"], boolFlags: [], allowGB: false, intFlags: ["-n"]).error != nil, "-n without a value is an error")
chk(DMParse.parse(["-n", "3"], boolFlags: [], allowGB: false).error != nil, "-n where the command takes none is an error")

print(fail == 0 ? "ALL ARGPARSE TESTS PASSED" : "\(fail) ARGPARSE TEST(S) FAILED")
exit(Int32(fail))
