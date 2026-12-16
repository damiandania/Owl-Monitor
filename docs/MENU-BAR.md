# Menu-bar item

With an external display connected, the notch bar would sit over the built-in display's notch, so
Owl Monitor shows the same information as one item in the menu bar instead
(`OwlMonitor/Views/MenuBarStatusItem.swift`). The notch bar comes back when the notched display is the
only screen (`AppDelegate.applyDisplayMode`, re-run on `didChangeScreenParametersNotification`).

## The reference: the system's privacy pill (macOS 27)

The first design copied the dark pill macOS 27 puts in the menu bar: an icon and a count, for example
`4`. It is **not** a public component. It belongs to the system's privacy indicator: it counts the apps
that have access to every other app, through Accessibility or Automation. Clicking it opens a panel
listing them ("Logi Options+ · Accessing all apps", "Claude Code (via System Events) · Accessed Owl
Monitor and 49 more"). It is drawn by `/System/Library/CoreServices/MenuBarAgent.app`
(`com.apple.MenuBarAgent`), whose string table `MenuBarCore.loctable` names the module "AV Controls"
and also holds the menu-bar Live Activity strings.

What we checked before deciding to draw it by hand (MacOSX27.2 SDK):

- `NSStatusBarButton` has no style, background or badge property: only `appearsDisabled`.
- `NSItemBadge` (macOS 26) is for toolbar and menu items, not status items.
- SwiftUI's `MenuBarExtra` has no new API in the macOS 27 interface.
- `ActivityKit` (Live Activities, which MenuBarAgent can also show) is marked unavailable on macOS.

We first drew a copy of that pill by hand: 22.5 pt tall, black at 69 %, measured on a Retina
screenshot. We dropped it. A dark pill drawn by an app clashes with the rest of the menu bar, and
macOS already draws a highlight behind the item while its panel is open.

## How the item is drawn now

The item has no background. Its content is rendered by `ImageRenderer` into the `NSStatusBarButton`'s
`image` (`imagePosition = .imageOnly`, `length = variableLength`), the way Apple's
`NSStatusBarButton` documentation expects status items to be drawn:

- **Black or white, like the system's icons.** A *template* image (`isTemplate = true`) gets that
  for free, but a template keeps only alpha: every colour is lost. To keep the status colours, the
  image is not a template. Each refresh reads `button.effectiveAppearance`
  (`bestMatch(from: [.darkAqua, .vibrantDark, .aqua, .vibrantLight])`), which macOS sets from the
  wallpaper behind the menu bar, and draws logos and quota in white for a dark match, black otherwise.
- **Colour only where it means something.** The status ring around each project (green online,
  magenta serving, orange starting, blue building, yellow attention, red stopped) and the warnings
  (yellow pressure triangle, yellow signed-out or no-data quota badges).
- **Favicons as one-colour logos.** `MenuBarIconMask` reduces a favicon to an alpha mask drawn in the
  ink colour. If more than 5 % of the icon's opaque pixels differ clearly in luminance from its median
  (the dominant fill), the mask is that difference: a white "G" on a black tile becomes the "G", not a
  solid square. Otherwise the mask is the icon's silhouette. Using the corner pixels as the fill
  instead failed on icons with rounded, transparent corners.
- The image is only re-rendered when what it shows changes: a signature of the ink colour, project
  states, quota values, favicon revision and backing scale, checked twice a second.

## The drop-down: `NSStatusItemExpandedInterfaceDelegate` (new in macOS 27)

`NSStatusItem` gained an "expanded interface" API in macOS 27 (`NSStatusItem.h`,
`NSStatusItemExpandedInterfaceSession.h`). It is for items that open a window rather than an
`NSMenu`:

- Set `statusItem.expandedInterfaceDelegate`. A click then calls
  `statusItem(_:didBegin:)` (ObjC `statusItem:didBeginExpandedInterfaceSession:`) — show the window
  there. **Do not also use target/action** on the button; the header says the delegate replaces it.
- `statusItemDidEndExpandedInterfaceSession(_:animated:)` — close the window. The system ends the
  session when the item is clicked again, or when the user moves to another menu-bar item.
- If the app closes the window itself (a click outside, Escape, an action inside), it must call
  `statusItem.expandedInterfaceSession?.cancel()`. The system then sends the end message.
- While a session is open, the system draws its own highlight behind the item, as it does for its
  own menus, and handles keyboard navigation and tracking between menu-bar items.

In Swift 6 with complete concurrency checking, the conformance must be isolated:
`extension MenuBarStatusController: @MainActor NSStatusItemExpandedInterfaceDelegate`.

The deployment target is macOS 26. On macOS 26 the item falls back to target/action:
`sendAction(on: [.leftMouseDown, .rightMouseUp])`, where a right click shows Open Window / Quit.

The first click on the menu bar of a display that is not the active one only makes that menu bar
active. The second click opens the panel. This is the system's behavior and applies to every item.

## The panel

`MenuBarDropdown` is a borderless, non-activating `NSPanel` at `.popUpMenu` level, hung 6 pt under the
item. It has no popover arrow. Its content is `MenuBarView` with
`.glassEffect(.regular.tint(.black.opacity(0.45)), in: .rect(cornerRadius: 22))`, forced to the dark
color scheme like the system's panels. Notes:

- No outer padding and `hasShadow = false`. Padding around the glass showed as a grey rectangle. A
  window shadow is traced as a square frame around the rounded glass.
- `NSHostingView` resizes the window when content grows (a project expanded), and AppKit grows windows
  upward from the bottom-left origin. A `didResizeNotification` observer re-pins the top edge under the item.
- The panel can become key without activating the app (`canBecomeKey` override + `.nonactivatingPanel`),
  so Escape (`cancelOperation`) closes it.

Row proportions follow the system panel: 54 pt rows, a 32 pt rounded icon tile, a 14 pt medium title
over a 12 pt secondary subtitle, a 32 pt round button on the right, and dividers across the row.
Every project starts collapsed each time the panel opens. The footer is made of Control Center-style
modules (14 pt corners, 8 % fill): Keep Awake (the toolbar cup's `SleepGuard`; a click shows a row of
duration buttons under it — 15m, 30m, 1h, 2h, ∞, and Off while on — then the cup fills orange and the
time left counts down; buttons, not a pop-up menu, because a menu's own window inside the notch's
popover swallowed the first click and lost the choice) beside CPU/RAM bars that turn orange
from 75 % and red from 90 %; the quota the item shows, as two choices with their reading (the chosen
one lit and outlined in the accent colour, the same switch as `owl-monitor quota show`); then an
Open Owl Monitor capsule and a round Quit button.
