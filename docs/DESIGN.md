# Design guide

How every view in Owl Monitor looks and behaves. It turns Apple's Human Interface Guidelines (HIG) into short rules
for this app: a Mac utility that supervises dev servers and builds, with a main window, a Settings window, secondary
windows, a menu-bar item, a notch bar and notifications.

## 1. Purpose and how to use it

- Every new or changed view follows this guide. A view that can't follow a rule gets a dated entry in
  `docs/decisions.md` saying which rule and why, in the same PR.
- Reviewers check UI changes against the checklist in §6 and cite the section ("§4.4") when they ask for a change.
- `docs/decisions.md` wins for the cases it records (menu-bar panel, notch bar, terminal tab strip);
  `docs/MENU-BAR.md` has the menu-bar item's details. The rules are in our own words: when one is unclear, read the
  linked Apple page, and don't copy Apple's text into the repo.
- **Open:** marks a gap found in the current views on 2026-12-23. Delete the line when it's fixed.

### Sources (all read 2026-12-23)

Apple's official site only. HIG pages live at `https://developer.apple.com/design/human-interface-guidelines/<page>`;
the same content is served as JSON at `/tutorials/data/design/human-interface-guidelines/<page>.json`.

- Changes: [What's new](https://developer.apple.com/design/whats-new/)
- Platform: [Design principles](https://developer.apple.com/design/human-interface-guidelines/design-principles) · [Designing for macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos)
- Foundations: [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility) · [Color](https://developer.apple.com/design/human-interface-guidelines/color) · [Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode) · [Layout](https://developer.apple.com/design/human-interface-guidelines/layout) · [Materials](https://developer.apple.com/design/human-interface-guidelines/materials) · [Typography](https://developer.apple.com/design/human-interface-guidelines/typography) · [SF Symbols](https://developer.apple.com/design/human-interface-guidelines/sf-symbols) · [Icons](https://developer.apple.com/design/human-interface-guidelines/icons) · [Writing](https://developer.apple.com/design/human-interface-guidelines/writing) · [Motion](https://developer.apple.com/design/human-interface-guidelines/motion)
- Patterns: [Settings](https://developer.apple.com/design/human-interface-guidelines/settings) · [Searching](https://developer.apple.com/design/human-interface-guidelines/searching) · [Loading](https://developer.apple.com/design/human-interface-guidelines/loading) · [Feedback](https://developer.apple.com/design/human-interface-guidelines/feedback) · [Modality](https://developer.apple.com/design/human-interface-guidelines/modality) · [Managing notifications](https://developer.apple.com/design/human-interface-guidelines/managing-notifications) · [Entering data](https://developer.apple.com/design/human-interface-guidelines/entering-data) · [Undo and redo](https://developer.apple.com/design/human-interface-guidelines/undo-and-redo)
- Components: [Windows](https://developer.apple.com/design/human-interface-guidelines/windows) · [Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars) · [Split views](https://developer.apple.com/design/human-interface-guidelines/split-views) · [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars) · [Lists and tables](https://developer.apple.com/design/human-interface-guidelines/lists-and-tables) · [Segmented controls](https://developer.apple.com/design/human-interface-guidelines/segmented-controls) · [Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons) · [Menus](https://developer.apple.com/design/human-interface-guidelines/menus) · [Context menus](https://developer.apple.com/design/human-interface-guidelines/context-menus) · [Pull-down buttons](https://developer.apple.com/design/human-interface-guidelines/pull-down-buttons) · [Pop-up buttons](https://developer.apple.com/design/human-interface-guidelines/pop-up-buttons) · [Toggles](https://developer.apple.com/design/human-interface-guidelines/toggles) · [Pickers](https://developer.apple.com/design/human-interface-guidelines/pickers) · [Search fields](https://developer.apple.com/design/human-interface-guidelines/search-fields) · [Labels](https://developer.apple.com/design/human-interface-guidelines/labels) · [Text fields](https://developer.apple.com/design/human-interface-guidelines/text-fields) · [Alerts](https://developer.apple.com/design/human-interface-guidelines/alerts) · [Sheets](https://developer.apple.com/design/human-interface-guidelines/sheets) · [Popovers](https://developer.apple.com/design/human-interface-guidelines/popovers) · [Panels](https://developer.apple.com/design/human-interface-guidelines/panels) · [Progress indicators](https://developer.apple.com/design/human-interface-guidelines/progress-indicators) · [Gauges](https://developer.apple.com/design/human-interface-guidelines/gauges) · [Charts](https://developer.apple.com/design/human-interface-guidelines/charts) · [Charting data](https://developer.apple.com/design/human-interface-guidelines/charting-data) · [Disclosure controls](https://developer.apple.com/design/human-interface-guidelines/disclosure-controls) · [Scroll views](https://developer.apple.com/design/human-interface-guidelines/scroll-views) · [Tab views](https://developer.apple.com/design/human-interface-guidelines/tab-views) · [Boxes](https://developer.apple.com/design/human-interface-guidelines/boxes) · [The menu bar](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar) (includes menu bar extras) · [Notifications](https://developer.apple.com/design/human-interface-guidelines/notifications)
- Inputs: [Keyboards](https://developer.apple.com/design/human-interface-guidelines/keyboards) · [Pointing devices](https://developer.apple.com/design/human-interface-guidelines/pointing-devices) · [Focus and selection](https://developer.apple.com/design/human-interface-guidelines/focus-and-selection)
- SwiftUI: [Applying Liquid Glass to custom views](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views) · [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass) · the API page of each modifier named below, under `https://developer.apple.com/documentation/swiftui/`

Recent HIG changes that matter here: touch input on Mac, including controls that only show on hover (Oct 2026); Design
principles, menu-item icons, sidebar icon colors, scroll edge effects, search terminology (Jun 2026); sheet button
placement (Mar 2026); Color, Buttons and Toolbars for Liquid Glass (Dec 2025); Materials and Motion for Liquid Glass
(Sep 2025).

## 2. Principles for this app

Source: [Design principles](https://developer.apple.com/design/human-interface-guidelines/design-principles), [Designing for macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos), [Materials](https://developer.apple.com/design/human-interface-guidelines/materials).
1. **Native components first.** A standard SwiftUI or AppKit control brings Liquid Glass, vibrancy, focus, VoiceOver,
   window states and next year's redesign for free. Draw your own only when no system component does the job (the
   notch bar, the menu-bar image), and record why in `decisions.md`.
2. **Two layers.** Liquid Glass is the functional layer: toolbars, sidebars, bars, floating panels and HUDs. Content
   (cards, logs, tables, charts, forms) sits beneath on standard fills. No glass in content, no glass on glass.
3. **Content first.** The window shows server state, logs and metrics. Chrome stays quiet: no painted or tinted bars,
   no card shadows, no decoration that moves.
4. **Act like the Mac apps people know.** Finder, Mail, System Settings, Activity Monitor and Xcode set the
   expectations for menus, shortcuts, selection, context menus, Settings and windows. When unsure, do what they do.
5. **Use the Mac's room.** More on screen, fewer levels, fewer modal steps. Windows resize, every command is in the
   menu bar, everything works from the keyboard.
6. **State is always legible.** Say it in words or a symbol, never by color or motion alone.
7. **Forgive mistakes.** Undo and the Trash before dialogs; confirm only what is rare and irreversible.

## 3. Foundations

### 3.1 Color

Source: [Color](https://developer.apple.com/design/human-interface-guidelines/color), [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility).
- Semantic colors only: `.primary`…`.quaternary` for text, `.fill.*` and `.separator` for shapes, `Color(nsColor:)`
  for AppKit roles. No RGB for interface chrome. A custom color is an asset-catalog Color Set with light, dark and
  increased-contrast variants.
- The accent color is the user's choice. It marks selection, the prominent button and sidebar icons. Don't override
  `.tint` app-wide.
- Fixed colors only where the color means something: the status palette (`SessionState+UI.swift`,
  `RunControlButton.swift`) and brand logos (`Color.claudeCoral`, never on controls). One color, one meaning, in every
  surface:

  | Running, online | Launching, recycling | Degraded | Stopped, failed | Building | Preview |
  |---|---|---|---|---|---|
  | green | orange | yellow | red | blue | magenta |

- Never color alone: pair each status color with a distinct symbol (`checkmark.circle.fill`,
  `exclamationmark.triangle.fill`, `xmark.octagon.fill`) or a word. A tooltip doesn't count.
- Contrast at least 4.5:1, ideally 7:1 for small text on custom colors. Check with Increase Contrast and Reduce
  Transparency.

### 3.2 Dark Mode and appearance

Source: [Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode).
- Follow the system appearance; the HIG advises against an app-level light/dark switch. Test light and dark, with
  Increase Contrast and Reduce Transparency.
- Semi-transparent neutral fills (`.fill.quaternary` in `dmCard()`) pick up desktop tinting; opaque custom backgrounds
  don't.
- A forced dark scheme only on HUDs over arbitrary content: the menu-bar panel and the notch bar. The terminal theme
  is content styling, like Terminal's profiles.
- **Open:** Settings ▸ General ▸ Theme (`AppSettingsView.swift`) is an app-level appearance switch. Remove it or
  record the exception.

### 3.3 Typography

Source: [Typography](https://developer.apple.com/design/human-interface-guidelines/typography), [Labels](https://developer.apple.com/design/human-interface-guidelines/labels).
- Text styles only. `.system(size:)` only in drawings scaled to a container (`BrandMark`, the menu-bar image).
- macOS sizes: Large Title 26, Title 1 22, Title 2 17, Title 3 15, Headline 13 bold, Body 13, Callout 12, Subheadline
  11, Footnote and Captions 10. Nothing smaller.
- Emphasis with `.fontWeight` (medium to bold) or `.bold()`; no ultralight, thin or light.
- `.monospacedDigit()` for changing numbers; `.monospaced()` for code, paths, ports, PIDs, env vars.
- macOS has no Dynamic Type. Design instead for the sidebar size setting, longer es/fr strings and narrow windows;
  truncate secondary text, never the name or the state.
- `.textSelection(.enabled)` on values people copy: errors, paths, PIDs, URLs, commands. SF Pro and SF Mono only.

### 3.4 SF Symbols and icons

Source: [SF Symbols](https://developer.apple.com/design/human-interface-guidelines/sf-symbols), [Icons](https://developer.apple.com/design/human-interface-guidelines/icons).
- Every interface icon is an SF Symbol, or a custom symbol made from an SF Symbols template. Favicons are content.
- Standard actions, standard symbols: Add `plus`, Remove `minus`, Delete `trash`, More `ellipsis`, Search
  `magnifyingglass`, Filter `line.3.horizontal.decrease`, Share `square.and.arrow.up`, Copy `document.on.document`,
  Undo `arrow.uturn.backward`, Move to `folder`. Refresh is `arrow.clockwise` everywhere.
- The container picks outline or fill; force `.fill` only when it means a state (`cup.and.saucer.fill` = Keep Awake
  on). No outlined-circle variants in toolbars.
- Monochrome by default, hierarchical for depth, multicolor only where the symbol's colors mean something, variable
  color for levels.
- Weight matches the adjacent text; resize with `.imageScale`. Custom images get an accessibility label or
  `.accessibilityHidden(true)`. Animate symbols rarely; state swaps use `.contentTransition(.symbolEffect(.replace))`.

### 3.5 Layout and spacing

Source: [Layout](https://developer.apple.com/design/human-interface-guidelines/layout), [Windows](https://developer.apple.com/design/human-interface-guidelines/windows), [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility).
- Most important first, top and leading: project state, then activity, then logs. Align to one leading edge; indent
  only for hierarchy. Group with space, then a container, then a divider.
- Spacing steps 4, 8, 12, 16. Cards: 16 pt padding, 24 pt radius (`CardMetrics`); nested shapes use
  `ConcentricRectangle` (`.cardInset`).
- Hit areas at least 20×20 pt (28×28 is the norm), with about 12 pt around bezeled controls and 24 pt around
  borderless ones.
- Nothing critical at the bottom edge of a window or sidebar; windows often hang off the screen. A bottom bar holds
  only small related information (a count, a pager).
- Minimum window and pane sizes keep the layout whole and the dividers visible. Test at the minimum and on a large
  display.

### 3.6 Materials and Liquid Glass

Source: [Materials](https://developer.apple.com/design/human-interface-guidelines/materials), [Scroll views](https://developer.apple.com/design/human-interface-guidelines/scroll-views), [Applying Liquid Glass to custom views](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views).

| Layer | What | How |
|---|---|---|
| Functional (glass) | Toolbar, sidebar, `safeAreaBar` bars, terminal tab strip, menu-bar panel, notch bar, volume HUD | System bars; `glassEffect(_:in:)`, `.glass`, `.glassProminent` for custom pieces |
| Content (no glass) | Dashboard and Activity cards, tables, logs, charts, forms | `dmCard()` (`.fill.quaternary`); a standard `Material` only if needed |

- Regular glass. The clear variant is for media backgrounds, which this app doesn't have.
- No glass on glass: controls on a glass panel are `.bordered`, `.borderless` or plain. Don't add glass to toolbar
  items.
- Custom glass: `glassEffect` after other appearance modifiers, neighbours in one `GlassEffectContainer`, few shapes
  on screen.
- No painted bar backgrounds, monochrome labels on glass; the automatic scroll edge effect separates bars from
  content, one per pane.

### 3.7 Motion

Source: [Motion](https://developer.apple.com/design/human-interface-guidelines/motion), [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility).
- Motion shows a change of state. It never decorates and never runs on interactions repeated all day.
- Durations and curves come from `Components/Motion.swift`, which also applies Reduce Motion
  (`accessibilityReduceMotion`): fades instead of slides and scales, no bounce, no loops.
- Never animate live samples (meters, CPU %, timers): CPU for no meaning (decisions 2026-10-13).
- Motion is never the only signal, and nothing waits for an animation to finish.

### 3.8 Accessibility

Source: [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility), [Focus and selection](https://developer.apple.com/design/human-interface-guidelines/focus-and-selection), [Pointing devices](https://developer.apple.com/design/human-interface-guidelines/pointing-devices).
- Icon-only controls are `Label("Title", systemImage:)` with `.labelStyle(.iconOnly)` (or in a toolbar) plus `.help`.
- Anything clickable is a `Button`, `Toggle` or `Menu`; `.onTapGesture` has no keyboard access, no button trait, no
  press state.
- Gauges, status dots and custom views set `.accessibilityLabel` and `.accessibilityValue`; decorative images are
  hidden.
- Every action works from the keyboard (menu command, shortcut, or Tab with Full Keyboard Access). Lists take arrows,
  Return and Delete. System focus rings on fields, row highlight in lists; focus never moves unasked.
- Hover-only controls also need a context-menu route (touch on Mac). Nothing people must read auto-dismisses.
- Before merging: VoiceOver (⌘F5), Accessibility Inspector, Full Keyboard Access, Increase Contrast, Reduce
  Transparency, Reduce Motion.

### 3.9 Writing

Source: [Writing](https://developer.apple.com/design/human-interface-guidelines/writing), [Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons), [Menus](https://developer.apple.com/design/human-interface-guidelines/menus), [Alerts](https://developer.apple.com/design/human-interface-guidelines/alerts).

| Case | Elements | Examples |
|---|---|---|
| Title Case | Buttons, menu items, toolbar items, segments, tabs, column headings, window and panel titles, notification actions, empty-state titles | Add Project…, Move to Trash, Open Logs, No Projects |
| Sentence case | Form labels, toggles, section headers, footers, descriptions, tooltips, alert titles, notification text | Share RAM between servers, Clear all history? |

- Actions start with a verb ("Stop Server"); segments, tabs, panes and columns are nouns. No articles in menu items,
  no needless "my"/"your", never "we".
- `…` (one character) on a button or menu item that needs more input: it opens a sheet, dialog, open panel or window
  to work in.
- Specific and short. Errors say what happened and what to do, next to the problem, without blame or "Oops".
- Use developers' own words (port, PID, worktree, heap); never internal type names (`SleepGuard`, `DevSession`). Say
  "window", never "scene", "popover" or "sheet".
- To send someone to a setting, give a button that opens it ("Open System Settings").
- Localization (en, es, fr; `Resources/Localizable.xcstrings`): every string goes through the String Catalog. No
  sentences assembled from pieces, no "(s)", no `count == 1 ? "" : "es"`; use plural variants. Format numbers, bytes
  and dates with `FormatStyle`, not `String(format:)`.
- Memory, percentages and decimals go through `ValueText` (`Core/ValueText.swift`).

### 3.10 Keyboard

Source: [Keyboards](https://developer.apple.com/design/human-interface-guidelines/keyboards).
- Standard shortcuts keep their meaning: ⌘, Settings, ⌘W Close, ⌘Q Quit, ⌘Z/⇧⌘Z Undo/Redo, ⌘F Find, ⌘C Copy, ⌘.
  Cancel, ⌘O Open, ⌘E Use Selection for Find.
- Custom shortcuts only for the most frequent commands: Command first, Shift second, no Control. Shown in menu-bar
  menus, not context menus.

## 4. Components

Each subsection: when to use it, rules, API, and where Owl Monitor uses it.

### 4.1 Windows and the Settings window

Source: [Windows](https://developer.apple.com/design/human-interface-guidelines/windows), [Settings](https://developer.apple.com/design/human-interface-guidelines/settings), [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars).
- **Main window**: one `Window("Owl Monitor", id: "main")`. Title = selected project (`navigationTitle`), subtitle =
  live state (`navigationSubtitle`); the app name only when nothing is selected.
- **Secondary windows** (History, Doctor): `Window(_:id:)` scenes opened with `openWindow`, each with a Window-menu
  command. Anything people keep open beside the main window is a window, not a sheet. Never open a window unasked.
  Sizes: `.defaultSize`, `.windowResizability(.contentMinSize)`.
- No custom frames or window buttons; the system draws main, key and inactive states. The borderless menu-bar panel
  and notch bar are recorded exceptions.
- **Settings**: the `Settings { }` scene, ⌘, in the app menu, never a toolbar button. The title follows the pane, the
  last pane returns on reopen, minimize and zoom stay off. A System Settings–style sidebar replaces the pane toolbar
  because there's a pane per project (decisions 2026-12-22).
- Owl Monitor: `App/OwlMonitorApp.swift`, `RootSplitView.swift`, `AppSettingsView.swift`, `HistoryView.swift`,
  `DoctorSheet.swift` (a window, despite its name).

### 4.2 Sidebars and split views

Source: [Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars), [Split views](https://developer.apple.com/design/human-interface-guidelines/split-views).
- `NavigationSplitView`: the sidebar navigates, the highlighted selection drives the detail. Two levels at most
  (folder ▸ project), groups as `Section(isExpanded:)`.
- Rows are a `Label` (icon + name) with at most a trailing status; no buttons in rows. Icons take the accent color
  unless a fixed color means something.
- Shown by default, hideable (toolbar toggle and View ▸ Hide Sidebar). Nothing critical at its bottom.
- Widths via `.navigationSplitViewColumnWidth(min:ideal:max:)`, thin dividers. A hidden pane (terminal, process list)
  comes back from a menu command as well as a button. Growing per-selection detail goes in `.inspector(isPresented:)`.
- The sidebar's Recent rows (`NotificationsFeedView.swift`) select the event's project; History only when it has none.
- Owl Monitor: `ProjectSidebar.swift`, `AppSettingsView.swift`, `DoctorSheet.swift`.

### 4.3 Toolbars

Source: [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars).
- **Belongs**: the title, the sidebar toggle, the few commands used most on what's shown, search. **Doesn't**:
  Settings, switches, checkboxes, radio buttons, square buttons, help buttons, status text.
- **Placement**: leading = sidebar toggle and title; center = common commands (first into the overflow menu when the
  window narrows); trailing = must-stay-visible items, search, the one primary action.
- **Grouping**: at most three groups, by function. `ToolbarSpacer(.fixed)` between groups, `ToolbarSpacer(.flexible)`
  to push trailing, `ToolbarItemGroup` or `ControlGroup` for related items.
- **Icon-only versus text**: borderless symbols; text only when no symbol is clear. Keep a text item apart from symbol
  items.
- Every item is a `Label` with `.help`, and also a menu-bar command.
- One prominent item at most (`.glassProminent`), trailing, for the key action (Doctor's Analyze). Exception,
  decided by Damián (2026-12-23): `KeepAwakeMenu` (`RootSplitView.swift`) is a round glass cup with no menu arrow; while
  on, the cup is orange inside an orange ring that drains with the time left.
- No toolbar backgrounds or tints. `.searchable` places search at the trailing end. A non-control item (the owl) gets
  `.sharedBackgroundVisibility(.hidden)`. Past about six items, `.toolbar(id:)` for customization.
- Bars that belong to content: `.safeAreaBar(edge: .top)` for filter or scope bars, `edge: .bottom` for pagers and
  counts.
- Owl Monitor: `RootSplitView.swift`, `ProjectSidebar.swift`, `DashboardView.swift` (`ProjectOpenGroup`),
  `HistoryView.swift`, `DoctorSheet.swift`.

### 4.4 Lists and tables

Source: [Lists and tables](https://developer.apple.com/design/human-interface-guidelines/lists-and-tables), [Context menus](https://developer.apple.com/design/human-interface-guidelines/context-menus), [Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons).
- `List` for one column (sidebar, events, skills); `Table` for items with attributes (processes). Selection via
  `List(selection:)` / `Table(selection:)`, multiple when an action applies to many.
- **Row actions, the Mac way**, never a row of small icon buttons on every row:
  1. Context menu: `.contextMenu(forSelectionType:menu:primaryAction:)`.
  2. Double-click and Return: its `primaryAction:` (Start/Stop, Open).
  3. Delete key: `.onDeleteCommand`.
  4. `+` / `−` borderless symbol buttons right under the list, each a `Label` with `.help`; `−` acts on the selection
     and is disabled without one.
  5. The same commands in the menu bar or the list's bottom bar.
- A single trailing control in a row is fine when it is the row's purpose (a switch in a settings list).
- Columns: Title Case nouns, sortable (`sortOrder`, `TableColumn(_:value:)`), resizable;
  `.alternatingRowBackgrounds()` on wide tables; paths truncate in the middle.
- Scroll, don't page, and keep the system scroll bars. Hierarchies use `List(_:children:)` or `OutlineGroup`.
- Exception, decided by Damián (2026-12-23): `HistoryView.swift` pages ten events at a time, over the newest
  1000. `.scrollIndicators(.never)` is for the terminal tab strip only. An editable list is a `Table` with
  `+`/`−` under it (`EnvSection` in `AppSettingsView.swift`).
- Reference: `AgentToolsSettings.swift`. Also `ProjectSidebar.swift`, `ProcessTableView.swift`.

### 4.5 Segmented controls

Source: [Segmented controls](https://developer.apple.com/design/human-interface-guidelines/segmented-controls), [Tab views](https://developer.apple.com/design/human-interface-guidelines/tab-views).
- For 2 to about 5 related choices that change one view or object, or to switch views in a toolbar, bar or inspector.
  Panes inside a window body switch with a sidebar or a tab view.
- All text or all symbols; similar widths; Title Case nouns. Symbol segments get `.help` and an accessibility label
  each.
- A control either selects or performs actions (momentary), never both.
- API: `Picker(...).pickerStyle(.segmented)`; `.labelsHidden()` only when the context names it.
- Owl Monitor: Settings ▸ AI Tools category bar (`AgentToolsSettings.swift`). The menu-bar panel's quota choice is
  custom (`docs/MENU-BAR.md`).

### 4.6 Buttons

Source: [Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons).

| Style | Use |
|---|---|
| default (bordered push button) | Forms, dialogs, sheets |
| `.borderedProminent` / `.glassProminent` | The single most likely action in a view; two at most |
| `.borderless` | Symbol buttons under a list or beside a field |
| `.glass` | Custom controls on the functional layer only |
| `.plain` / custom `ButtonStyle` | Custom rows and panel tiles, which must still show a press state |

- Mark the preferred choice by style, not size; buttons in a set share a size.
- Roles: `.cancel`, `.destructive`, `.confirm`, or `.keyboardShortcut(.defaultAction)`. One default button per dialog
  or sheet, on Return, never the destructive one. `.destructive` only for actions that destroy data or kill work.
- Labels: verb first, Title Case, one to three words, `…` when more input follows.
- Custom styles (`ModuleButtonStyle` in `MenuBarView.swift`) show pressed, disabled and focus states and set
  `.contentShape`.
- Square buttons go under a list, never in a toolbar. A help button: one per window, bottom corner, only if there is
  help to open.
- Owl Monitor: `Components/RunControlButton.swift`, `Components/RunControl.swift`, `Components/CopyButton.swift`,
  `MenuBarView.swift`, `DoctorSheet.swift`.

### 4.7 Menus and context menus

Source: [Menus](https://developer.apple.com/design/human-interface-guidelines/menus), [Context menus](https://developer.apple.com/design/human-interface-guidelines/context-menus), [Pull-down buttons](https://developer.apple.com/design/human-interface-guidelines/pull-down-buttons).
- Items: verb, Title Case, no articles, `…` when more input follows. A toggled item changes its label ("Show
  Terminal"/"Hide Terminal") or shows a checkmark.
- Most-used first; related items together between `Divider()`s or in a `Section`. Submenus one level deep, about five
  items, named for the shared word ("Move To", "Keep Awake For").
- Icons only where they help, standard symbols, for a whole group or none.
- Menu-bar menus disable unavailable items; context menus hide them (except Cut, Copy, Paste).
- Context menus: only what applies to the clicked item, about three groups, no shortcuts shown, the same in every
  list.
- Destructive items: `role: .destructive`, last in their group, undoable or confirmed (§5.5).
- A pull-down (`Menu` with a label) holds at least three commands tied to its purpose, never a view's main actions.
- Owl Monitor: `App/OwlMonitorApp.swift`, `RootSplitView.swift`, `BranchWorktreeMenu.swift`, `ProjectSidebar.swift`,
  `AgentToolsSettings.swift`, `ProcessTableView.swift`.

### 4.8 Pickers and pop-up buttons

Source: [Pop-up buttons](https://developer.apple.com/design/human-interface-guidelines/pop-up-buttons), [Pickers](https://developer.apple.com/design/human-interface-guidelines/pickers), [Toggles](https://developer.apple.com/design/human-interface-guidelines/toggles).
- Pop-up (`Picker`, menu style): mutually exclusive values, a default most people want, a label saying what is chosen.
  Commands go in a pull-down instead.
- `.pickerStyle(.radioGroup)` for 2 to 5 options people should see at once; pop-up for more or when space is tight.
- Predictable order (sizes ascending, names alphabetical, System first). Rare values behind a "Custom…" item.
- Every picker has a real title, hidden with `.labelsHidden()` when the row names it.
- Owl Monitor: `AppSettingsView.swift`, `AgentToolsSettings.swift` (Scope).

### 4.9 Toggles

Source: [Toggles](https://developer.apple.com/design/human-interface-guidelines/toggles).
- Switch (`.toggleStyle(.switch)`) for a feature or a group of settings; mini (`.controlSize(.mini)`) in single
  grouped-form rows.
- Checkbox (`.toggleStyle(.checkbox)`) for option lists, dependent settings (indented under their parent, mixed state
  when children differ), or a modifier inside a row (the "Auto" checkbox). Don't turn an existing checkbox into a
  switch.
- Never in a toolbar or status bar. The label says what turning it on does; on and off differ by more than color.
- Owl Monitor: `AppSettingsView.swift`.

### 4.10 Text fields and search fields

Source: [Text fields](https://developer.apple.com/design/human-interface-guidelines/text-fields), [Entering data](https://developer.apple.com/design/human-interface-guidelines/entering-data), [Search fields](https://developer.apple.com/design/human-interface-guidelines/search-fields).
- Text fields for short input, as wide as the expected value. A label names the field; the placeholder shows the
  format ("3000", "/health") and is never the only label.
- Validate as soon as it makes sense and show the problem beside the field; numbers via `TextField(value:format:)`.
  Offer a choice when the values are known. Logical Tab order; secure fields for secrets.
- Search: `.searchable(text:placement:prompt:)` in windows with a toolbar. The prompt names the scope ("Filter
  events"); results update while typing; ⌘F focuses it; `.searchSuggestions` and `.searchScopes` when useful; start
  broad.
- A pane without its own toolbar puts an inline search field directly above the list it filters (Settings ▸ AI Tools).
- Owl Monitor: `HistoryView.swift`, `AgentToolsSettings.swift`, `LogPaneView.swift`, `AppSettingsView.swift`.

### 4.11 Forms in Settings

Source: [Settings](https://developer.apple.com/design/human-interface-guidelines/settings), [Boxes](https://developer.apple.com/design/human-interface-guidelines/boxes), [Writing](https://developer.apple.com/design/human-interface-guidelines/writing).
- `Form { Section { … } header: { … } footer: { … } }.formStyle(.grouped)`, as in System Settings.
- `Toggle`, `Picker` and `TextField` carry their own titles; `LabeledContent("Label") { … }` for read-only values and
  composite controls. A one-line explanation is a second `Text` in the control's label; a section-wide note goes in
  the footer.
- Section headers: short noun phrases, sentence case, no colon. Common settings first; the destructive one (Remove
  Project) last, in its own section.
- Changes apply at once, with no Save button; a footer says when something takes effect later.
- Read-only values in `.secondary`, selectable when useful. Links to system settings are buttons.
- Don't repeat system-wide settings: appearance, language (macOS sets a per-app language in System Settings ▸ General
  ▸ Language & Region), accessibility. **Open:** Theme and Language in `GeneralSettings` (`AppSettingsView.swift`).
- Owl Monitor: `AppSettingsView.swift`, `AgentToolsSettings.swift` (`AgentSetupForm`).

### 4.12 Alerts and confirmation dialogs

Source: [Alerts](https://developer.apple.com/design/human-interface-guidelines/alerts), [Feedback](https://developer.apple.com/design/human-interface-guidelines/feedback), [Modality](https://developer.apple.com/design/human-interface-guidelines/modality).
- Only for a problem people must handle now, or to confirm a rare destructive action that can't be undone. Not for
  information, not at launch, not for actions that undo or use the Trash.
- Title: what happened, specific, two lines at most; never "Error", a code or a bare noun. Message text only when it
  adds something.
- Up to three buttons with specific verbs ("Move to Trash", "Clear History"). "OK" only when purely informational.
  Cancel is titled Cancel and is never the default.
- When the person chose the destructive command, the confirm button repeats its name. When the loss is a side effect
  they may not expect, mark it `.destructive` and leave no default button.
- `.dialogSuppressionToggle` for repeated alerts; a caution `.dialogIcon` or `.dialogSeverity(.critical)` only for
  unexpected data loss. Escape and ⌘. cancel.
- Something the person just did failed: inline beside the control, or an alert if it blocks them. A background event
  (crash, failed build): notification plus inline status.
- API: `.alert(_:isPresented:actions:message:)`,
  `.confirmationDialog(_:isPresented:titleVisibility:actions:message:)`.
- The title names what failed ("Couldn't switch to main"), never the tool ("Git").
- Owl Monitor: `HistoryView.swift`, `AgentToolsSettings.swift`, `DoctorSheet.swift`, `BranchWorktreeMenu.swift`.

### 4.13 Sheets

Source: [Sheets](https://developer.apple.com/design/human-interface-guidelines/sheets), [Modality](https://developer.apple.com/design/human-interface-guidelines/modality).
- A short task tied to the window (create a worktree). One at a time, never a sheet over a sheet.
- Cancel (`.cancellationAction`) and one confirm button (`.confirmationAction`, default on Return). No Done without
  Cancel; never Cancel, Done and Back together.
- A sensible fixed size, a title that names the task, and a confirmation before discarding typed input.
- Reference: `NewWorktreeSheet` in `BranchWorktreeMenu.swift`.

### 4.14 Popovers, panels and HUDs

Source: [Popovers](https://developer.apple.com/design/human-interface-guidelines/popovers), [Panels](https://developer.apple.com/design/human-interface-guidelines/panels).
- Popover (`.popover(isPresented:arrowEdge:)`): a little detail or a couple of controls, pointing at its control.
  Closes on an outside click, keeps changes, never stacks, never carries a warning. Error details on request are fine
  (`RunControlButton.swift`).
- Panel (`NSPanel`): supplementary controls for the current window. Short noun title, no minimize, not in the Window
  menu's window list.
- HUD: dark, translucent, small, color only for the key value, never covering what it adjusts: the notch bar, the
  volume HUD, the menu-bar panel.
- Owl Monitor: `Components/RunControlButton.swift`, `VolumeBanner.swift`, `QuotaHUD.swift`, `MenuBarStatusItem.swift`.

### 4.15 Progress and loading indicators

Source: [Progress indicators](https://developer.apple.com/design/human-interface-guidelines/progress-indicators), [Loading](https://developer.apple.com/design/human-interface-guidelines/loading).
- Determinate (`ProgressView(value:)`) whenever the amount is known; switch from indeterminate as soon as it is. Never
  switch between spinner and bar.
- A small unlabeled spinner (`ProgressView().controlSize(.small)`) for background work or in a row; a bar for long
  foreground work.
- Time-based progress uses `ProgressView(timerInterval:)` and `Text(timerInterval:)`, never a ticking `TimelineView`.
- Keep it moving; if it stalls, say why. Describe the work ("Scanning 12 projects…"), never just "Loading". Offer Stop
  when stopping is safe. Same place every time.
- Owl Monitor: `Components/RunTimerBar.swift`, `DoctorSheet.swift`, `PressureSuggestionsView.swift`,
  `VolumeBanner.swift`.

### 4.16 Gauges and charts

Source: [Gauges](https://developer.apple.com/design/human-interface-guidelines/gauges), [Charts](https://developer.apple.com/design/human-interface-guidelines/charts), [Charting data](https://developer.apple.com/design/human-interface-guidelines/charting-data).
- One value in a range (CPU, RAM): `Gauge` with `.gaugeStyle(.linearCapacity)`. Fill turns orange from 75 % and red
  from 90 %, with the number as text beside it, plus `accessibilityLabel` / `accessibilityValue`.
- Swift Charts only where the trend matters. Line marks for time series; one color per metric in every chart; a fixed
  0–100 range for percentages, dynamic for bytes; familiar ticks, few grid lines.
- A title or legend names what's plotted and the unit; the current value is readable without hovering.
- Accessibility: per-series labels, `accessibilityChartDescriptor`, values described rather than colors. New samples
  are not animated. Plain numbers fit a table better than a chart.
- Owl Monitor: `ActivityView.swift` (`MeterGauge`), `MenuBarView.swift`, `Components/MetricChart.swift`,
  `SessionChartsView.swift`, `ActivityTimelineView.swift`.

### 4.17 Disclosure controls, scroll views and tabs

Source: [Disclosure controls](https://developer.apple.com/design/human-interface-guidelines/disclosure-controls), [Scroll views](https://developer.apple.com/design/human-interface-guidelines/scroll-views), [Tab views](https://developer.apple.com/design/human-interface-guidelines/tab-views).
- `DisclosureGroup` labeled with what it hides ("Charts", "Processes"), state remembered; one disclosure button per
  view at most.
- No same-axis scroll view inside another; system scroll bars stay. Scroll a new selection or search hit into view,
  only as far as needed. Logs follow output only while already at the bottom.
- `TabView` for up to six related panes, noun labels, controls affecting only their pane. The terminal strip is
  document-style tabs, one per process, and may hold more (decisions 2026-12-22).
- Owl Monitor: `ActivityView.swift`, `LogPaneView.swift`, `GlobalTerminalView.swift`.

### 4.18 Badges, tags and status dots

Source: [Notifications](https://developer.apple.com/design/human-interface-guidelines/notifications), [Color](https://developer.apple.com/design/human-interface-guidelines/color).
- The app-icon badge counts unread notifications only; never imitate it. Row counts: `.badge(_:)`, sparingly,
  `.badgeProminence` to tone down.
- `StatusDot` has an accessibility label (or is hidden when adjacent text states it) and is never the only cue.
- Tags (framework, package manager, provider): `.secondary` caption text, optionally on a `.fill.quaternary` capsule;
  not buttons unless they act. The diff stat shows `+` and `−` as well as green and red.
- Owl Monitor: `Components/StatusDot.swift`, `ProjectSidebar.swift`, `DashboardView.swift` (`UncommittedDiffStat`),
  `QuotaHUD.swift`.

### 4.19 The menu bar

Source: [The menu bar](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar).
- Standard menus in order: Owl Monitor, File, Edit, View, Server, Window, Help.
- App menu: About Owl Monitor, Settings… (⌘,), app-level items such as updates, Services, Hide, Quit. File holds Add
  Project…; View holds Show/Hide Sidebar and show/hide items for the terminal and process list; Window holds
  Minimize, Zoom, and Doctor… and History… for the secondary windows.
- Every command lives here, including those in toolbars, context menus and rows, with its shortcut. Unavailable items
  are disabled, never removed. Option-key alternates only for commands that exist elsewhere too.
- Owl Monitor: `App/OwlMonitorApp.swift`, `App/Updater.swift`.

### 4.20 The menu-bar item (menu bar extra)

Source: [The menu bar](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar), `docs/MENU-BAR.md`.
- The HIG default is a template-like symbol that opens a menu. Owl Monitor's item shows live status (logos in the menu
  bar's ink, colored rings only for status) and opens a panel, because gauges, timers and per-project controls don't
  fit a menu (decisions 2026-11-27).
- People decide whether it appears. Settings ▸ General ▸ Menu bar has a switch for it and one for the notch bar.
- Don't rely on it: everything it offers also exists in the main window and the menu bar; a Dock menu is a good second
  route.
- Panel: content-layer controls on its glass, no `Menu` inside (decisions 2026-12-16), Escape closes it, keyboard
  works, compact, projects collapsed on open. Right click: Open Window, Quit.
- Owl Monitor: `MenuBarStatusItem.swift`, `MenuBarView.swift`, `QuotaHUD.swift` (notch bar).

### 4.21 Notifications

Source: [Notifications](https://developer.apple.com/design/human-interface-guidelines/notifications), [Managing notifications](https://developer.apple.com/design/human-interface-guidelines/managing-notifications).
- For events that happen while people look elsewhere: a crash, a failed build, memory pressure. While the app is
  frontmost, show them in Activity and Recent instead.
- Honest interruption levels: `.timeSensitive` only for what needs attention now (a crash, critical pressure);
  `.passive` for recoveries and finished builds; `.active` otherwise.
- Title: project and event ("hacienda crashed"). Body: one or two sentences, sentence case. No app name (the system
  shows it) and no secrets (env values, webhook URLs, tokens).
- One notification per event; coalesce repeats such as a recycle loop.
- Up to four actions, short Title Case verbs ("Restart", "Open Logs", "Stop Other Servers"); none that only opens the
  app.
- Settings ▸ Notifications: per-category switches, and a button to System Settings when permission is off.
- No action that only opens the app: clicking the notification does that.
- Owl Monitor: `Core/Notifier.swift`, `NotificationItem+UI.swift`, `AppSettingsView.swift` (`NotificationsSettings`),
  `NotificationsFeedView.swift`.

## 5. Patterns

### 5.1 Settings

Source: [Settings](https://developer.apple.com/design/human-interface-guidelines/settings).
- App-wide, rarely changed options in Settings; per-project options in the project's pane; options about one view
  (filters, columns, which bars show) in that view.
- Defaults good enough that most people never open Settings. Never ask for what the app can detect (browsers, editors,
  package manager, port).

### 5.2 Search

Source: [Searching](https://developer.apple.com/design/human-interface-guidelines/searching).
- One search per window, where people expect it: the toolbar's trailing end (History) or above the list in a pane
  without a toolbar (AI Tools). The log filter is local to its log.
- The placeholder names what is searched; results narrow while typing; no results is
  `ContentUnavailableView.search(text:)`.

### 5.3 Feedback and status

Source: [Feedback](https://developer.apple.com/design/human-interface-guidelines/feedback).

| Information | Where |
|---|---|
| Ongoing state (running, port, uptime, CPU) | Inline: window subtitle, dashboard card, sidebar row, menu-bar item |
| A background event (crash, build finished) | Notification, Activity / Recent, History |
| A problem with what people just did | Beside the control; an alert only if it blocks them |
| Unexpected, irreversible loss ahead | Confirmation dialog |

- Routine success needs no confirmation: the changed state is the feedback. When a command can't run, say why ("No
  server is running for hacienda").

### 5.4 Empty states

Source: [Writing](https://developer.apple.com/design/human-interface-guidelines/writing), [`ContentUnavailableView`](https://developer.apple.com/documentation/swiftui/contentunavailableview).
- Every list, table or pane that can be empty uses `ContentUnavailableView`: a symbol, a Title Case title ("No
  Projects"), one sentence on what will appear or what to do, and the obvious action ("Add Project…").
- As an overlay on the empty list; at natural height inside a card.

### 5.5 Destructive actions and undo

Source: [Undo and redo](https://developer.apple.com/design/human-interface-guidelines/undo-and-redo), [Alerts](https://developer.apple.com/design/human-interface-guidelines/alerts), [Feedback](https://developer.apple.com/design/human-interface-guidelines/feedback).
1. **Undo** first: register with `@Environment(\.undoManager)`; Edit ▸ Undo names the action ("Undo Remove Project");
   ⌘Z and ⇧⌘Z; show what changed if it's off screen.
2. **Trash** for files: `FileManager.trashItem` or `NSWorkspace.recycle`, never a hard delete. The command is "Move to
   Trash" and the message says Finder can restore it.
3. **Confirm** only rare actions that can't be undone: clearing history, killing a process the app doesn't supervise,
   closing several processes at once.

- Removing a project deletes nothing on disk; make it undoable instead of asking. Undo restores its place, settings
  and running server (`AppState.removeProject`).
- Stopping a supervised server is routine: no dialog. Ending a process Owl Monitor didn't start always
  asks, through `.killConfirmation` (`KillConfirmation.swift`).
- Destructive controls use `role: .destructive`, sit last in their group, and are never the default button.

### 5.6 Loading

Source: [Loading](https://developer.apple.com/design/human-interface-guidelines/loading).
- Show the last known data at once, then refresh; a window never opens blank while a scan runs.
- Long work runs in the background and the rest of the window stays usable. Data refreshes on its own; a Refresh
  button is a shortcut, not a requirement. Progress follows §4.15.

## 6. Review checklist

Run before merging any UI change.

1. Standard SwiftUI/AppKit components only, or the exception is in `decisions.md`. (§2)
2. No glass in content, no glass on glass; custom glass in a `GlassEffectContainer`. (§3.6)
3. Semantic colors; fixed colors only for meaning; no state by color or motion alone. (§3.1, §3.7)
4. Checked in light and dark, with Increase Contrast and Reduce Transparency. (§3.2)
5. Text styles only; numbers monospaced-digit; copyable values selectable. (§3.3)
6. Standard SF Symbols for standard actions, weight matched to text. (§3.4)
7. Animations from `Motion`, honouring Reduce Motion; live samples not animated. (§3.7)
8. Icon-only controls are `Label`s with `.help`; nothing clickable uses `.onTapGesture`. (§3.8)
9. Every action works from the keyboard and is in the menu bar; standard shortcuts keep their meaning. (§3.8, §3.10,
   §4.19)
10. Title Case for actions and titles, sentence case for labels and text, `…` only where input follows. (§3.9)
11. Strings in the String Catalog; no concatenated sentences, no "(s)", numbers formatted. (§3.9)
12. Toolbar: three groups at most, borderless symbols, one prominent action at most, no Settings, no switches. (§4.3)
13. Lists: selection, context menu, double-click/Return, Delete, `+`/`−` under the list; no rows of icon buttons; no
    paging. (§4.4)
14. Pickers have real titles; segmented controls are all text or all symbols. (§4.5, §4.8)
15. One default button per dialog or sheet, never the destructive one; Cancel titled Cancel. (§4.6, §4.12)
16. Alerts only for blocking problems or irreversible loss, titled with what happened. (§4.12)
17. Destructive actions undo or use the Trash; only rare irreversible ones are confirmed. (§5.5)
18. Empty states are `ContentUnavailableView` with a next step. (§5.4)
19. Progress is determinate when possible, timer-based without `TimelineView`, stoppable when safe. (§4.15)
20. Gauges and charts have labels, units and accessibility values. (§4.16)
21. Settings apply at once, don't duplicate system settings, and sit where they belong. (§4.11, §5.1)
22. Notifications: honest interruption level, no secrets, one per event, no open-the-app action. (§4.21)
23. The window works at its minimum size with nothing critical at the bottom edge. (§3.5, §4.1)
