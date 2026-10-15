import AppKit

/// The system's own volume overlay — the speaker and the row of blocks macOS draws when you press a volume key.
///
/// Changing a volume through Core Audio (what `owl-monitor volume` does) shows nothing by itself; macOS only
/// draws that overlay for the keyboard keys. So this asks `OSDManager`, the private class in
/// `OSD.framework` that the keys themselves use, to draw it — the same approach display-control apps use.
/// It is cosmetic: if the framework or the method ever changes, `show` returns false and nothing else is
/// affected.
@MainActor
enum NativeVolumeHUD {
    /// `-[OSDManager showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:]`.
    private typealias Show = @convention(c) (AnyObject, Selector, Int64, UInt32, UInt32, UInt32, UInt32, UInt32, Bool) -> Void

    /// The image codes the overlay understands for audio.
    private static let speaker: Int64 = 3
    private static let speakerMuted: Int64 = 4
    /// The overlay draws 16 blocks, like the system's.
    nonisolated static let blocks = 16

    /// How many of the 16 blocks to fill for a volume `percent`.
    nonisolated static func filledBlocks(forPercent percent: Int) -> Int {
        (VolumeMath.clamp(percent) * blocks + 50) / 100
    }

    /// Draw the overlay for `percent` (muted shows the struck-through speaker and no blocks), on the display
    /// the mouse is on — the one you are looking at. False if it couldn't be shown.
    @discardableResult
    static func show(percent: Int, muted: Bool) -> Bool {
        guard dlopen("/System/Library/PrivateFrameworks/OSD.framework/OSD", RTLD_NOW) != nil,
              let type = NSClassFromString("OSDManager") as? NSObject.Type,
              let manager = type.value(forKey: "sharedManager") as? NSObject else { return false }
        let selector = NSSelectorFromString("showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:")
        guard manager.responds(to: selector), let imp = class_getMethodImplementation(type, selector) else { return false }
        let call = unsafeBitCast(imp, to: Show.self)
        call(manager, selector,
             muted ? speakerMuted : speaker,
             displayUnderMouse(),
             0x1f4,                       // priority the system uses for its own volume overlay
             1500,                        // ms until it fades
             UInt32(muted ? 0 : filledBlocks(forPercent: percent)),
             UInt32(blocks),
             false)
        return true
    }

    /// The display the pointer is on; the main one if it can't be told.
    private static func displayUnderMouse() -> UInt32 {
        let point = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return number?.uint32Value ?? CGMainDisplayID()
    }
}
