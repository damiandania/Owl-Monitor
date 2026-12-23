import SwiftUI

/// Global activity card: system CPU / Memory / Swap meters + the process table (all processes;
/// each supervised server its own row, external dev servers identified). Not tied to a project.
struct ActivityView: View {
    @Environment(AppState.self) private var app
    @State private var percentOfMachine = false
    /// Open by default: the process list is the point of this card. Remembered, and shared with
    /// View ▸ Show/Hide Processes (`ViewCommands`).
    @AppStorage(ViewCommands.processesKey) private var expanded = true
    /// The timeline-charts accordion, sibling to the process list, with its own View menu item.
    @AppStorage(ViewCommands.chartsKey) private var chartsExpanded = false
    /// Height of the process list, set by dragging the handle under it. Remembered across launches.
    @AppStorage("processListHeight") private var listHeight: Double = Self.defaultListHeight
    static let defaultListHeight: Double = 240
    static let listHeightRange: ClosedRange<Double> = 120...640
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            meterRow
            // Two native disclosure groups — the timeline charts (only when the setting is on) and
            // the process list. Collapsed content is UNMOUNTED (`if`), not merely hidden: a hidden
            // view's body still re-evaluates on every observed tick, so a "collapsed" timeline kept
            // re-rendering 3×300 chart points at 2 Hz invisibly. The card's spring animates both.
            if app.settings.showCharts {
                DisclosureGroup(isExpanded: $chartsExpanded) {
                    if chartsExpanded {
                        // Its 2 Hz churn is isolated inside ActivityTimelineView.
                        ActivityTimelineView(sampler: app.systemSampler)
                            .frame(height: 172)
                            .padding(.top, 8)
                    }
                } label: {
                    Text("Charts").font(.subheadline.weight(.semibold))
                }
            }
            DisclosureGroup(isExpanded: $expanded) {
                if expanded {
                    VStack(spacing: 0) {
                        ProcessTableView(sampler: app.systemSampler, percentOfMachine: $percentOfMachine)
                            .frame(height: CGFloat(listHeight))
                            .padding(.top, 8)
                        // The divider between this list and the terminal below: drag to resize the
                        // list (and, with it, how much room the terminal gets). Double-click restores
                        // the default.
                        ResizeHandle(height: $listHeight, range: Self.listHeightRange,
                                     defaultHeight: Self.defaultListHeight)
                    }
                }
            } label: {
                HStack {
                    Text("Processes").font(.subheadline.weight(.semibold))
                    Spacer()
                    if expanded {
                        Toggle("% of machine", isOn: $percentOfMachine)
                            .toggleStyle(.switch).controlSize(.mini)
                            .font(.caption).foregroundStyle(.secondary)
                            .help("Show CPU and memory as a share of the whole machine, instead of CPU per core and memory in GB")
                            // Only meaningful with the process list open — it arrives and leaves with it.
                            .transition(.pop(reduceMotion: reduceMotion))
                    }
                }
            }
        }
        .dmCard()
        .animation(Motion.region(reduceMotion), value: expanded)
        .animation(Motion.region(reduceMotion), value: chartsExpanded)
    }

    /// Section-style card title.
    private var header: some View {
        Text("Activity")
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: - Meters

    private struct Meter: Identifiable {
        let id: String
        let title: String
        let percent: Double      // 0…100
        let detail: String
        let color: Color
        let icon: String
    }

    /// The meters turned on in Settings, always in the catalog's order: turning one off and on again
    /// used to send it to the end.
    private var meters: [Meter] {
        let s = app.systemSampler
        let shown = Set(app.settings.bars)
        return AppSettings.allBars.map(\.id).filter(shown.contains).compactMap { id in
            switch id {
            case "cpu":
                return Meter(id: id, title: "CPU", percent: s.systemCPU,
                             detail: ValueText.percent(s.systemCPU), color: .blue, icon: "cpu.fill")
            case "memory":
                return Meter(id: id, title: String(localized: "Memory"), percent: s.systemMemPercent,
                             detail: ValueText.memory(s.systemMemUsed, of: s.totalMem), color: .indigo, icon: "memorychip.fill")
            case "swap":
                return Meter(id: id, title: "Swap", percent: s.systemSwapPercent,
                             detail: s.systemSwapTotal > 0 ? ValueText.memory(s.systemSwapUsed, of: s.systemSwapTotal)
                                                           : String(localized: "None"),
                             color: s.systemSwapTotal > 0 ? .orange : .secondary, icon: "arrow.left.arrow.right")
            case "load":
                return Meter(id: id, title: "Load", percent: min(100, s.loadAverage / Double(s.coreCount) * 100),
                             detail: ValueText.decimal(s.loadAverage, digits: 2), color: .teal, icon: "speedometer")
            case "devcpu":
                return Meter(id: id, title: "Dev CPU", percent: min(100, s.devTreeCPU / Double(s.coreCount)),
                             detail: ValueText.percent(s.devTreeCPU), color: .green, icon: "xserve")
            case "devmem":
                return Meter(id: id, title: "Dev RAM", percent: s.totalMem > 0 ? s.devTreeMem / s.totalMem * 100 : 0,
                             detail: ValueText.memory(s.devTreeMem), color: .green, icon: "xserve")
            case "temp":
                let t = s.cpuTemperature
                // Map °C onto the 0–100 bar with 90 °C = full, so 45 °C reads as exactly half.
                return Meter(id: id, title: "Temp", percent: t > 0 ? min(100, t / 90 * 100) : 0,
                             detail: t > 0 ? "\(Int(t.rounded()))°C" : "—",
                             color: Self.tempColor(t), icon: "thermometer")
            default:
                return nil
            }
        }
    }

    /// Adaptive grid: gauges keep a comfortable min width and wrap to more rows as the bar count
    /// grows / the window narrows — instead of cramming everything onto one row and wrapping text.
    private var meterRow: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 16)], alignment: .leading, spacing: 12) {
            ForEach(meters) { m in
                MeterGauge(title: m.title, detail: m.detail,
                           fraction: min(max(m.percent / 100, 0), 1),
                           color: m.color, icon: m.icon, help: meterHelp(m))
            }
        }
    }

    /// Human description + live value for a meter tile, shown on hover.
    private func meterHelp(_ m: Meter) -> String {
        let desc: String
        switch m.id {
        case "cpu":    desc = "System CPU usage across all cores"
        case "memory": desc = "System memory in use / total"
        case "swap":   desc = "Swap space in use / total"
        case "load":   desc = "1-minute load average"
        case "devcpu": desc = "CPU used by the dev-server process tree"
        case "devmem": desc = "Memory used by the dev-server process tree"
        case "temp":   desc = "Average CPU / SoC temperature"
        default:       desc = m.title
        }
        return "\(desc) — \(m.detail)"
    }

    /// Temperature colour: green cool → red hot; secondary when no sensor is readable (t < 0).
    private static func tempColor(_ t: Double) -> Color {
        switch t {
        case ..<0:  return .secondary
        case ..<60: return .green
        case ..<80: return .yellow
        case ..<90: return .orange
        default:    return .red
        }
    }
}

/// One activity meter: a native capacity `Gauge` whose label row carries the icon, the title and
/// the live value. Shared by EVERY meter so they all look identical — fixed type sizes, so a longer
/// value like "12.4 / 14 GB" never renders at a different scale than "5.8 / 8 GB"; the adaptive grid
/// keeps each one wide enough for the longest value, so `lineLimit(1)` alone prevents wrapping.
///
/// Deliberately NOT animated — neither the digits nor the bar. The meters resample every ~2 s, so
/// gliding the bars (and rolling the digits) meant the Activity card re-laid-out and re-rendered on
/// the CPU, frame by frame, for a third of all wall time — measured at ~17 % of a core with no
/// servers running, against 0.9 % without it. A monitor for RAM-constrained Macs must not itself be
/// the load it's watching; a value that simply updates in place is the right trade.
private struct MeterGauge: View {
    let title: String
    let detail: String
    let fraction: Double   // 0…1
    let color: Color
    let icon: String
    let help: String

    var body: some View {
        Gauge(value: fraction) {
            HStack(spacing: 5) {
                Label(title, systemImage: icon)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(detail)
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(color)
                    .lineLimit(1)
            }
        }
        .gaugeStyle(.linearCapacity)
        .tint(color)
        .transaction { $0.animation = nil }
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(detail)
    }
}

/// A horizontal divider you drag up or down to change a height. The line is a hairline with a small
/// grip centred on it; the hit area is taller than it looks so it's easy to catch, and the pointer
/// turns into the row-resize arrows over it. (Not a `VSplitView`: the list's height is remembered
/// and clamped, and the terminal below must keep filling whatever is left.)
private struct ResizeHandle: View {
    @Binding var height: Double
    let range: ClosedRange<Double>
    let defaultHeight: Double
    /// The height when the drag began — the translation is applied to THIS, not accumulated, so the
    /// handle tracks the pointer exactly however many updates arrive.
    @State private var startHeight: Double?
    @State private var hovering = false

    var body: some View {
        ZStack {
            Rectangle().fill(.separator).frame(height: 1)
            Capsule().fill(.secondary.opacity(hovering || startHeight != nil ? 0.9 : 0.45))
                .frame(width: 36, height: 4)
        }
        .frame(height: 16)
        .padding(.top, 6)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .pointerStyle(.rowResize)
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let start = startHeight ?? height
                    startHeight = start
                    height = min(max(start + value.translation.height, range.lowerBound), range.upperBound)
                }
                .onEnded { _ in startHeight = nil }
        )
        .onTapGesture(count: 2) { height = defaultHeight }
        .help("Drag to resize the process list — double-click to reset")
        .accessibilityLabel("Resize process list")
        .accessibilityAdjustableAction { direction in
            let step = 40.0
            height = min(max(height + (direction == .increment ? step : -step), range.lowerBound), range.upperBound)
        }
    }
}
