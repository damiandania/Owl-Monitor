import SwiftUI
import AppKit

/// The notch bar's content drawn as the menu-bar item's image, with no background of its own (macOS
/// draws the highlight while the panel is open). Logos and quota use `ink` — black or white, whichever
/// the system gives the menu bar over the current wallpaper — like every other menu-bar item; only
/// each project's status ring keeps its colour (green online, magenta serving, orange starting, blue
/// building, yellow attention, red stopped) and warnings stay yellow, which a single-colour template
/// image couldn't show.
private struct MenuBarGlyphView: View {
    let ink: Color
    let items: [NotchStatusItem]
    let hidden: Int
    let underPressure: Bool
    let keepingAwake: Bool
    let quota: MenuBarQuotaGlyph

    var body: some View {
        HStack(spacing: 6) {
            if keepingAwake { Image(systemName: "cup.and.saucer.fill").font(.callout.weight(.semibold)) }
            if underPressure {
                Image(systemName: "exclamationmark.triangle.fill").font(.callout.weight(.bold))
                    .foregroundStyle(.yellow)
            }
            if !items.isEmpty {
                HStack(spacing: 3) {
                    ForEach(items) { MenuBarGlyphRing(item: $0) }
                    if hidden > 0 { Text("+\(hidden)").font(.subheadline.weight(.semibold)) }
                }
                .padding(.trailing, 2)
            }
            quota
        }
        .font(.body.weight(.medium)).monospacedDigit()     // 13 pt, the menu bar's own text size
        .foregroundStyle(ink)
        .frame(height: 18)
        .fixedSize()
    }
}

private struct MenuBarGlyphRing: View {
    let item: NotchStatusItem

    var body: some View {
        ZStack {
            Circle().strokeBorder(item.status.color, lineWidth: 1.75)
            if let mask = MenuBarIconMask.mask(for: item.project) {
                Image(nsImage: mask).renderingMode(.template).resizable().interpolation(.high)
                    .frame(width: 9, height: 9)
            } else {
                Image(systemName: item.project.framework.symbolName).font(.system(size: 7.5, weight: .bold))
            }
        }
        .frame(width: 16, height: 16)
    }
}

/// The quota half of the glyph: the provider's logo and what is LEFT of each window.
private struct MenuBarQuotaGlyph: View {
    let source: QuotaSource
    let values: [Int]          // remaining percentages
    let stale: Bool
    let status: QuotaStatus

    var body: some View {
        HStack(spacing: 5) {
            switch source {
            case .claude:
                Image("ClaudeLogo").renderingMode(.template).resizable().scaledToFit().frame(width: 13, height: 13)
            case .gpt:
                Image(nsImage: ChatGPTBrand.menuBarGlyph).renderingMode(.template)
                    .resizable().interpolation(.high).scaledToFit().frame(width: 13, height: 13)
            }
            switch status {
            case .ok:
                if values.isEmpty { Text("—") }
                ForEach(Array(values.enumerated()), id: \.offset) { Text("\($0.element)%") }
            case .notInstalled: Image(systemName: "questionmark.circle").opacity(0.6)
            case .signedOut: Image(systemName: "person.crop.circle.badge.exclamationmark").foregroundStyle(.yellow)
            case .unavailable: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            }
        }
        .opacity(stale ? 0.5 : 1)
    }

    var signature: String { "\(source)|\(values)|\(stale)|\(status)" }
}

/// A project's favicon reduced to a one-colour mask (drawn in `ink`): the logo drawn on the icon's
/// dominant fill when there is one, else the icon's silhouette. Cached per icon file.
@MainActor
private enum MenuBarIconMask {
    private static var cache: [String: NSImage] = [:]

    static func mask(for project: Project) -> NSImage? {
        guard let path = FaviconStore.faviconPath(for: project.path) else { return nil }
        if let hit = cache[path] { return hit }
        guard let source = FaviconStore.favicon(for: project.path),
              let cg = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let n = 36
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))

        func lum(_ i: Int) -> Double {
            let a = Double(px[i + 3]) / 255
            guard a > 0 else { return 0 }
            return (0.2126 * Double(px[i]) + 0.7152 * Double(px[i + 1]) + 0.0722 * Double(px[i + 2])) / 255 / a
        }
        // The icon's dominant fill = the median luminance of its opaque pixels. A logo drawn ON a fill (a
        // white "G" on a black tile or disc) is what differs from it; when hardly anything differs (a
        // flat shape on a transparent background) the silhouette itself is the mask.
        let opaque = stride(from: 0, to: px.count, by: 4).filter { px[$0 + 3] > 128 }
        let sorted = opaque.map(lum).sorted()
        let fill = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
        let contrasting = opaque.filter { abs(lum($0) - fill) > 0.3 }.count
        let glyphOnFill = !opaque.isEmpty && contrasting * 20 > opaque.count     // > 5 % of the icon

        var out = [UInt8](repeating: 0, count: n * n * 4)
        for i in stride(from: 0, to: px.count, by: 4) {
            let a = Double(px[i + 3]) / 255
            let m = glyphOnFill ? min(1, abs(lum(i) - fill) * 2.2) * a : a
            out[i + 3] = UInt8(max(0, min(255, m * 255)))   // black, premultiplied → rgb stay 0
        }
        guard let octx = CGContext(data: &out, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                   space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let maskImage = octx.makeImage() else { return nil }
        let image = NSImage(cgImage: maskImage, size: NSSize(width: 18, height: 18))
        image.isTemplate = true
        cache[path] = image
        return image
    }
}

/// Owns the menu-bar item used when an external display is connected, where the notch bar would sit
/// over the built-in display's notch. Built on `NSStatusBar.system.statusItem(withLength:)` and its
/// `button` (AppKit's NSStatusItem docs). A click drops down the controls panel (`MenuBarDropdown`).
/// On macOS 27+ the click goes through `NSStatusItemExpandedInterfaceDelegate`, so the menu bar knows
/// the panel is open (keyboard navigation, sliding between menu-bar items); before that, target/action.
@MainActor
final class MenuBarStatusController: NSObject {
    private let appState: AppState
    private let claudeQuota: ClaudeQuotaMonitor
    private let gptQuota: CodexQuotaMonitor
    private let dropdown = MenuBarDropdown()
    private var item: NSStatusItem?
    private var timer: Timer?
    /// What the current image shows; the image is redrawn only when this changes.
    private var renderedSignature = ""

    init(claudeQuota: ClaudeQuotaMonitor, gptQuota: CodexQuotaMonitor, appState: AppState) {
        self.appState = appState
        self.claudeQuota = claudeQuota
        self.gptQuota = gptQuota
        super.init()
        dropdown.onClose = { [weak self] in
            guard let self else { return }
            // Closed by us (click outside, Escape, an action): tell the menu bar the session is over.
            if #available(macOS 27.0, *) { self.item?.expandedInterfaceSession?.cancel() }
            self.refresh()
        }
        // The notch controller already owns this hook; chain so both redraw on a provider switch.
        let previous = appState.quotaSourceDidChange
        appState.quotaSourceDidChange = { [weak self] in
            previous?()
            self?.refresh()
        }
    }

    func setActive(_ active: Bool) {
        active ? install() : remove()
    }

    private func install() {
        guard item == nil else { return }
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "OwlMonitorGroup"      // remembers where the user ⌘-dragged it
        guard let button = statusItem.button else { return }
        if #available(macOS 27.0, *) {
            statusItem.expandedInterfaceDelegate = self
        } else {
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseDown, .rightMouseUp])
        }
        button.setAccessibilityLabel("Owl Monitor")
        button.imagePosition = .imageOnly
        item = statusItem
        renderedSignature = ""
        refresh()
        // Project states and quota change without telling us; redraw (only on a real change) twice a second.
        let timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer.tolerance = 0.1
        self.timer = timer
    }

    private func remove() {
        timer?.invalidate(); timer = nil
        dropdown.close()
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }

    private func refresh() {
        guard let item, let button = item.button else { return }
        let all = NotchStatusStrip.items(for: appState)
        let visible = Array(all.prefix(NotchStatusStrip.maximumVisibleProjects))
        let quota = quotaGlyph()
        // The appearance macOS gives the menu bar over the current wallpaper decides black or white.
        let dark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .vibrantDark, .aqua, .vibrantLight])
        let ink: Color = (dark == .darkAqua || dark == .vibrantDark) ? .white : .black
        let signature = "\(ink)|" + visible.map { "\($0.project.id)\($0.status)" }.joined(separator: ",")
            + "|\(all.count)|\(appState.systemUnderPressure)|\(appState.sleepGuard.isActive)|\(quota.signature)|\(FaviconStore.shared.revision)"
            + "|\(button.window?.backingScaleFactor ?? 2)"
        guard signature != renderedSignature else { return }
        renderedSignature = signature

        let renderer = ImageRenderer(content: MenuBarGlyphView(
            ink: ink, items: visible, hidden: all.count - visible.count,
            underPressure: appState.systemUnderPressure,
            keepingAwake: appState.sleepGuard.isActive, quota: quota))
        renderer.scale = button.window?.backingScaleFactor ?? 2
        guard let image = renderer.nsImage else { return }
        image.isTemplate = false           // keeps the status colours; `ink` follows the appearance
        button.image = image
        button.toolTip = tooltip(all, quota)
    }

    private func quotaGlyph() -> MenuBarQuotaGlyph {
        switch appState.shownQuotaSource {
        case .claude:
            return MenuBarQuotaGlyph(source: .claude,
                                     values: [claudeQuota.fiveHour, claudeQuota.sevenDay].compactMap { $0 }.map(QuotaSource.left),
                                     stale: claudeQuota.isStale, status: claudeQuota.status)
        case .gpt:
            return MenuBarQuotaGlyph(source: .gpt,
                                     values: (gptQuota.primary ?? gptQuota.secondary).map { [QuotaSource.left(of: $0.usedPercent)] } ?? [],
                                     stale: gptQuota.isStale, status: gptQuota.status)
        }
    }

    private func tooltip(_ items: [NotchStatusItem], _ quota: MenuBarQuotaGlyph) -> String {
        var lines = items.map { "\($0.project.name): \($0.detail)" }
        if appState.sleepGuard.isActive { lines.append(KeepAwakeMenu.statusLine(until: appState.sleepGuard.activeUntil)) }
        let name = quota.source == .claude ? "Claude" : "GPT"
        if quota.status == .ok, !quota.values.isEmpty {
            lines.append("\(name) quota left: " + quota.values.map { "\($0)%" }.joined(separator: " · "))
        }
        return lines.joined(separator: "\n")
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp { showMenu(); return }
        if dropdown.isShown { dropdown.close(); return }
        openDropdown(under: sender)
    }

    fileprivate func openDropdown(under button: NSStatusBarButton) {
        dropdown.show(under: button) { [appState] in
            MenuBarView().environment(appState).environment(\.locale, appState.uiLocale)
        }
        refresh()
    }

    private func showMenu() {
        guard let item else { return }
        dropdown.close()
        let menu = NSMenu()
        let open = NSMenuItem(title: "Open Window", action: #selector(openWindow), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Owl Monitor", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        item.button?.performClick(nil)   // shows the menu under the item
        item.menu = nil                  // …and gives left-click back to the panel
    }

    @objc private func openWindow() { appState.bringMainWindowToFront() }
}

@available(macOS 27.0, *)
extension MenuBarStatusController: @MainActor NSStatusItemExpandedInterfaceDelegate {
    func statusItem(_ statusItem: NSStatusItem,
                    didBegin expandedInterfaceSession: NSStatusItemExpandedInterfaceSession) {
        guard let button = statusItem.button else { expandedInterfaceSession.cancel(); return }
        openDropdown(under: button)
    }

    func statusItemDidEndExpandedInterfaceSession(_ statusItem: NSStatusItem, animated: Bool) {
        dropdown.close()
    }
}

/// A borderless panel that keeps keyboard focus (Escape) without activating the app.
private final class DropdownPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
    var onCancel: (() -> Void)?
}

/// The menu-bar item's drop-down, styled like the system's own menu-bar panels: a Liquid Glass card
/// (`glassEffect(_:in:)`) hanging just under the item with no popover arrow. Closes on a click
/// outside it, on Escape, or on a second click on the item.
@MainActor
final class MenuBarDropdown {
    private var panel: DropdownPanel?
    private var monitors: [Any] = []
    private var resizeObserver: NSObjectProtocol?
    private weak var anchor: NSStatusBarButton?
    private var topEdge: CGFloat = 0
    var onClose: (() -> Void)?

    var isShown: Bool { panel != nil }

    func show<Content: View>(under button: NSStatusBarButton, @ViewBuilder content: () -> Content) {
        close()
        guard let buttonWindow = button.window else { return }
        anchor = button

        // Dark tinted glass, like the system's menu-bar panels, so rows stay legible over any window.
        let card = content()
            .environment(\.colorScheme, .dark)
            .glassEffect(.regular.tint(.black.opacity(0.45)), in: .rect(cornerRadius: 22))
        let host = NSHostingView(rootView: card)
        host.sizingOptions = [.intrinsicContentSize, .minSize, .maxSize]

        let panel = DropdownPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                  styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false  // a window shadow is traced as a square frame around the rounded glass
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.contentView = host
        panel.onCancel = { [weak self] in self?.close() }
        self.panel = panel

        let buttonRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        topEdge = buttonRect.minY - 6
        place(centeredOn: buttonRect.midX)

        // The content grows when a project is expanded: keep the top edge pinned under the item.
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: panel, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.pinTop() } }

        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            panel.animator().alphaValue = 1
        }

        // Clicks in other apps.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown],
                                                          handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }) { monitors.append(global) }
        // Clicks in this app's other windows. A click on the item itself is left to its action (toggle).
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown],
                                                        handler: { [weak self] event in
            let clicked: ObjectIdentifier? = event.window.map { ObjectIdentifier($0) }
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel else { return }
                let inside = clicked == ObjectIdentifier(panel)
                    || clicked == self.anchor?.window.map { ObjectIdentifier($0) }
                if !inside { self.close() }
            }
            return event
        }) { monitors.append(local) }
    }

    func close() {
        guard let panel else { return }
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
        resizeObserver = nil
        self.panel = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: { MainActor.assumeIsolated { panel.orderOut(nil) } })
        onClose?()
    }

    private func place(centeredOn midX: CGFloat) {
        guard let panel else { return }
        let size = panel.frame.size
        let screen = anchor?.window?.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        let x = min(max(midX - size.width / 2, visible.minX + 4), visible.maxX - size.width - 4)
        panel.setFrameOrigin(NSPoint(x: x, y: topEdge - size.height))
    }

    private func pinTop() {
        guard let panel else { return }
        let f = panel.frame
        if abs(f.maxY - topEdge) > 0.5 { panel.setFrameOrigin(NSPoint(x: f.minX, y: topEdge - f.height)) }
    }
}
