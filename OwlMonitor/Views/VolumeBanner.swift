import AppKit
import SwiftUI

/// Owl Monitor's own volume banner, shown for the software volume.
///
/// Since macOS 26 the volume overlay is a banner that Control Center draws under the menu bar, top right,
/// and only for volume changes it sees itself: it drops `OSDManager` volume requests from other apps (its log
/// says "Ignore OSD request for: standardDiscreteVolume"). An output with no volume of its own (an HDMI
/// monitor) therefore never gets one. This draws a look-alike in the same place: a Liquid Glass card with the
/// output's name, a speaker and a level bar, on the display under the pointer. A burst of changes (the
/// Stream Dock dial) updates the card in place; it fades out 1.5 s after the last one.
@MainActor
final class VolumeBanner {
    static let shared = VolumeBanner()

    @MainActor @Observable
    final class Model {
        var percent = 0
        var muted = false
        var device = ""
    }

    private let model = Model()
    private var panel: NSPanel?
    private var generation = 0
    private static let width: CGFloat = 290
    private static let visibleFor: Duration = .milliseconds(1500)

    func show(percent: Int, muted: Bool, device: String) {
        withAnimation(.smooth(duration: 0.18)) {
            model.percent = VolumeMath.clamp(percent)
            model.muted = muted
        }
        model.device = device

        let panel = self.panel ?? makePanel()
        self.panel = panel
        place(panel)
        if !panel.isVisible || panel.alphaValue < 1 {
            if !panel.isVisible { panel.alphaValue = 0 }
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                panel.animator().alphaValue = 1
            }
        }

        generation += 1
        let shownAt = generation
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.visibleFor)
            guard let self, self.generation == shownAt, let panel = self.panel else { return }
            await NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.3
                panel.animator().alphaValue = 0
            }
            if self.generation == shownAt { panel.orderOut(nil) }
        }
    }

    private func makePanel() -> NSPanel {
        let host = NSHostingView(rootView: VolumeBannerView(model: model).frame(width: Self.width))
        host.sizingOptions = [.intrinsicContentSize]
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false          // the glass draws its own; a window shadow would trace a square frame
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.contentView = host
        return panel
    }

    /// Top right of the display under the pointer, just under its menu bar — where macOS puts its own.
    private func place(_ panel: NSPanel) {
        let point = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) ?? NSScreen.main
        else { return }
        let size = panel.contentView?.fittingSize ?? panel.frame.size
        let menuBar = max(screen.frame.maxY - screen.visibleFrame.maxY, NSStatusBar.system.thickness)
        let origin = NSPoint(x: screen.frame.maxX - size.width - 10,
                             y: screen.frame.maxY - menuBar - 8 - size.height)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }
}

private struct VolumeBannerView: View {
    let model: VolumeBanner.Model

    private var fraction: CGFloat { model.muted ? 0 : CGFloat(model.percent) / 100 }

    private var symbol: String {
        if model.muted { return "speaker.slash.fill" }
        switch model.percent {
        case 0: return "speaker.fill"
        case ..<34: return "speaker.wave.1.fill"
        case ..<67: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.device.isEmpty ? String(localized: "Volume") : model.device)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 20, alignment: .leading)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.primary.opacity(0.16))
                        Capsule().fill(.primary).frame(width: geo.size.width * fraction)
                    }
                }
                .frame(height: 6)
            }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.muted ? String(localized: "Volume muted") : String(localized: "Volume \(model.percent)%"))
    }
}
