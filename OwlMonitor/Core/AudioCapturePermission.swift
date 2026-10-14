import Foundation

/// Whether macOS lets this app read the system audio ("System Audio Recording" in Privacy & Security).
enum AudioCapturePermission: String, Sendable {
    case granted
    case denied
    /// Never asked yet — the first request shows macOS's prompt.
    case undetermined
}

/// The permission gate in front of the software volume.
///
/// It matters more than usual: with the permission DENIED, creating a system-audio tap still succeeds but
/// delivers silence — while its mute behaviour still silences the original output. Starting the engine
/// without the permission would therefore turn the Mac's audio off. So the engine never starts unless this
/// says `granted`.
///
/// There is no public API for the status, so this reads it the way macOS's own tools do, through the TCC
/// framework (`TCCAccessPreflight` / `TCCAccessRequest`, service `kTCCServiceAudioCapture`). If those
/// symbols ever go missing, `status()` returns nil and the volume refuses to engage — never the other way.
enum AudioCapture {
    private static let serviceName = "kTCCServiceAudioCapture"
    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void

    /// The loaded framework, resolved on use (an immutable global of a pointer type isn't Sendable).
    private static func framework() -> UnsafeMutableRawPointer? {
        dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)
    }

    /// The current status, or nil when it can't be determined (the private API is unavailable).
    static func status() -> AudioCapturePermission? {
        guard let handle = framework(), let sym = dlsym(handle, "TCCAccessPreflight") else { return nil }
        let preflight = unsafeBitCast(sym, to: Preflight.self)
        switch preflight(serviceName as CFString, nil) {
        case 0: return .granted
        case 1: return .denied
        default: return .undetermined
        }
    }

    /// Ask for the permission (macOS shows its prompt the first time; later calls just report the stored
    /// answer). `done` gets the outcome. Returns false when the request couldn't be made at all.
    @discardableResult
    static func request(_ done: @escaping @Sendable (Bool) -> Void) -> Bool {
        guard let handle = framework(), let sym = dlsym(handle, "TCCAccessRequest") else { return false }
        let request = unsafeBitCast(sym, to: Request.self)
        request(serviceName as CFString, nil) { granted in done(granted) }
        return true
    }

    /// System Settings → Privacy & Security → the audio-capture pane, for a user who has said no.
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!
}
