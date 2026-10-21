import Foundation

/// What `owl-monitor volume` reports: the state of the volume control AFTER an action. Pure, so the JSON
/// contract an external client depends on is unit-tested.
struct VolumeSnapshot: Equatable, Sendable {
    enum Mode: String, Sendable {
        /// Not controlling anything (see `reason`).
        case off
        /// The output has a hardware volume; the commands drive the system's real volume.
        case hardware
        /// The output has none; the commands drive the software volume.
        case software
    }

    /// The control is working: commands change what you hear.
    var active: Bool
    var mode: Mode
    /// The user has switched the software volume on (it only matters on outputs without hardware volume).
    var enabled: Bool
    /// 0…100.
    var percent: Int
    var muted: Bool
    /// The output device the volume applies to.
    var device: String?
    /// Why it isn't active: `disabled`, `noOutput`, `starting`, `permissionNeeded`, `permissionDenied`,
    /// `permissionUnknown`, `permissionPrompt` (the system dialog is up), `deviceNotPlaying` (the output isn't
    /// consuming audio — nothing was muted; it is re-checked every few seconds and starts by itself when it
    /// plays again), `audioServiceUnresponsive` (a Core Audio call never returned), `sleeping`, or `failed: …`.
    /// nil while active.
    var reason: String?
    /// The system-audio-capture permission the software volume needs: `granted`, `denied`, `undetermined` — or
    /// nil when it can't be read. Reported in every mode (a hardware volume doesn't need it), so a client can
    /// tell whether switching to an output with no volume control would work.
    var permission: String?

    var json: String {
        let object: [String: Any] = [
            "active": active, "mode": mode.rawValue, "enabled": enabled,
            "percent": percent, "muted": muted,
            "device": device ?? NSNull(), "reason": reason ?? NSNull(), "permission": permission ?? NSNull(),
        ]
        let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .prettyPrinted])
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    var text: String {
        guard active else {
            let hint: String
            switch reason {
            case "disabled": hint = " — turn it on with: owl-monitor volume on"
            case "permissionNeeded": hint = " — run: owl-monitor volume on (macOS will ask)"
            case "permissionDenied": hint = " — allow Owl Monitor under System Settings › Privacy & Security › System Audio Recording"
            case "deviceNotPlaying": hint = " — the output isn't playing audio: unplug and replug it (HDMI) or restart the audio service; it is re-checked on its own"
            case "audioServiceUnresponsive": hint = " — macOS's audio service isn't responding; restarting it (or the Mac) clears it"
            default: hint = ""
            }
            return "Volume: not active (\(reason ?? "off"))\(hint)"
        }
        let level = muted ? "muted (\(percent)%)" : "\(percent)%"
        return "Volume \(level) — \(mode.rawValue), \(device ?? "default output")"
    }
}
