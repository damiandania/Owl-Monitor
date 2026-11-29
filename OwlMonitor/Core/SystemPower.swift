import Foundation
import IOKit.pwr_mgt

/// The system's sleep and wake as IOKit delivers them. Unlike `NSWorkspace.willSleepNotification`, the Mac does
/// not go to sleep until `IOAllowPowerChange` is called (or ~30 s pass), so `willSleep` can finish tearing down
/// work that must not survive a sleep — audio I/O on an HDMI output, which wedged the display-audio driver when
/// it was still open across a wake from hibernation. `willSleep` runs on the main thread and should return within
/// a few seconds.
@MainActor
final class SystemPowerObserver {
    // iokit_common_msg(x) = sys_iokit | sub_iokit_common | x — function-like macros Swift doesn't import.
    private static let canSystemSleep: UInt32 = 0xE000_0270
    private static let systemWillSleep: UInt32 = 0xE000_0280

    private var rootPort: io_connect_t = 0
    private var notifyPort: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private let willSleep: () -> Void

    init(willSleep: @escaping () -> Void) { self.willSleep = willSleep }

    func start() {
        guard rootPort == 0 else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        rootPort = IORegisterForSystemPower(refcon, &notifyPort, { refcon, _, messageType, messageArgument in
            guard let refcon else { return }
            let observer = Unmanaged<SystemPowerObserver>.fromOpaque(refcon).takeUnretainedValue()
            let argument = Int(bitPattern: messageArgument)
            MainActor.assumeIsolated { observer.handle(messageType, argument) }
        }, &notifier)
        guard rootPort != 0, let notifyPort else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(notifyPort).takeUnretainedValue(), .commonModes)
    }

    private func handle(_ type: UInt32, _ argument: Int) {
        switch type {
        case Self.canSystemSleep:
            IOAllowPowerChange(rootPort, argument)
        case Self.systemWillSleep:
            willSleep()
            IOAllowPowerChange(rootPort, argument)
        default:
            break
        }
    }
}
