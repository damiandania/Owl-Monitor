import Foundation

/// Parsed result of a `owl-monitor` subcommand's arguments.
struct DMArgs {
    var positionals: [String] = []
    var gb: Int?
    var flags: Set<String> = []
    /// Integer-valued flags given (`-n 20`, `-n=20`), keyed by the flag as written in `intFlags`.
    var ints: [String: Int] = [:]
    /// First parse error (unknown flag, malformed `--gb` value, …). When non-nil the caller fails.
    var error: String?
}

/// A small, deterministic argument parser shared by the CLI (kept pure so it can be unit-tested).
enum DMParse {
    /// Parse the tokens that follow a subcommand.
    /// - `boolFlags`: the value-less flags this command accepts (e.g. `--all`, `-f`).
    /// - `allowGB`: enables the `--gb <int>` / `--gb=<int>` value flag, which consumes its value in
    ///   any position and must be a positive integer.
    ///
    /// - `intFlags`: flags that take a non-negative integer (`-n 20` / `-n=20`), stored in `ints`.
    ///
    /// Anything not recognised — an unknown flag, a missing/invalid `--gb` value — is reported via
    /// `error` rather than being silently ignored, so bad input fails loudly.
    static func parse(_ tokens: [String], boolFlags: Set<String>, allowGB: Bool,
                      intFlags: Set<String> = []) -> DMArgs {
        var out = DMArgs()
        var i = 0
        while i < tokens.count {
            let t = tokens[i]
            let name = t.split(separator: "=", maxSplits: 1).first.map(String.init) ?? t
            if intFlags.contains(name) {
                let inline = t.contains("=")
                guard inline || i + 1 < tokens.count else { out.error = "\(name) requires a value"; return out }
                let v = inline ? String(t.dropFirst(name.count + 1)) : tokens[i + 1]
                guard let n = Int(v), n >= 0 else {
                    out.error = "\(name) requires a non-negative integer (got '\(v)')"; return out
                }
                out.ints[name] = n; i += inline ? 1 : 2; continue
            }
            if t == "--gb" {
                guard allowGB else { out.error = "unknown option '--gb'"; return out }
                guard i + 1 < tokens.count else { out.error = "--gb requires a value"; return out }
                guard let n = Int(tokens[i + 1]), n > 0 else {
                    out.error = "--gb requires a positive integer (got '\(tokens[i + 1])')"; return out
                }
                out.gb = n; i += 2; continue
            }
            if t.hasPrefix("--gb=") {
                guard allowGB else { out.error = "unknown option '--gb'"; return out }
                let v = String(t.dropFirst("--gb=".count))
                guard let n = Int(v), n > 0 else {
                    out.error = "--gb requires a positive integer (got '\(v)')"; return out
                }
                out.gb = n; i += 1; continue
            }
            if t.hasPrefix("-") {
                guard boolFlags.contains(t) else { out.error = "unknown option '\(t)'"; return out }
                out.flags.insert(t); i += 1; continue
            }
            out.positionals.append(t); i += 1
        }
        return out
    }

    /// The global `--no-launch` flag, accepted anywhere on the command line: removes it and says whether it was
    /// there. With it, a command that finds the app closed fails (exit 3) instead of opening the app, so a client
    /// that polls (the Stream Dock) doesn't reopen an app the user just quit.
    static func extractNoLaunch(_ args: [String]) -> (args: [String], noLaunch: Bool) {
        let kept = args.filter { $0 != "--no-launch" }
        return (kept, kept.count != args.count)
    }

    /// Resolve a user-supplied path to an absolute, tilde-expanded, normalized path (relative paths
    /// resolve against the current working directory).
    static func absolutePath(_ p: String, cwd: String = FileManager.default.currentDirectoryPath) -> String {
        let expanded = (p as NSString).expandingTildeInPath
        let abs = expanded.hasPrefix("/") ? expanded : (cwd as NSString).appendingPathComponent(expanded)
        return (abs as NSString).standardizingPath
    }
}
