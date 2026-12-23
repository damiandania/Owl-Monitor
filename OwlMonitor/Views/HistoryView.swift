import SwiftUI

/// A persisted timeline of supervision / pressure events (crashes, recycles, builds, OOM retries,
/// pressure) that survives app restarts — read from `EventStore`'s JSONL. Grouped by day, newest
/// first, ten per page. Complements the sidebar "Recent" feed, which only keeps the last few in memory.
struct HistoryView: View {
    @Environment(AppState.self) private var app
    @State private var events: [PersistedEvent] = []
    @State private var confirmingClearHistory = false
    @State private var search = ""
    /// The page shown, 0 = the newest `pageSize` events.
    @State private var page = 0
    private let pageSize = 10

    var body: some View {
        Group {
            if events.isEmpty {
                ContentUnavailableView("No History",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Crashes, recycles, builds and pressure events will appear here."))
            } else if filtered.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                List {
                    ForEach(grouped, id: \.day) { group in
                        Section(group.title) {
                            ForEach(group.events) { row($0) }
                        }
                    }
                }
                .id(currentPage)   // a new page starts at its top
                .safeAreaBar(edge: .bottom) { pager }
            }
        }
        .frame(minWidth: 460, minHeight: 600)   // room for a page of ten
        .navigationTitle("History")
        .toolbar {
            ToolbarItem {
                Button(action: reload) { Label("Refresh", systemImage: "arrow.clockwise") }
                    .help("Reload the event history")
            }
            // The destructive item gets its own group, apart from Refresh.
            ToolbarSpacer(.fixed)
            // Clear the event HISTORY shown here (all of it, not just what the search shows).
            ToolbarItem {
                Button(role: .destructive) { confirmingClearHistory = true } label: {
                    Label("Clear History…", systemImage: "trash")
                }
                .help("Delete every recorded event")
                .disabled(events.isEmpty)
            }
        }
        .searchable(text: $search, prompt: "Filter events")
        .confirmationDialog("Clear all history?",
                            isPresented: $confirmingClearHistory, titleVisibility: .visible) {
            Button("Clear History", role: .destructive, action: clearHistory)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All \(events.count) recorded events are deleted for good. The servers' log files stay.")
        }
        .onAppear { reload() }
        .onChange(of: search) { page = 0 }
    }

    /// "1–10 of 240" and the newer / older buttons, under the list.
    private var pager: some View {
        let first = currentPage * pageSize + 1
        let last = min(first + pageSize - 1, filtered.count)
        return HStack {
            Text("\(first)–\(last) of \(filtered.count)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Spacer()
            ControlGroup {
                Button { page = currentPage - 1 } label: { Label("Newer", systemImage: "chevron.left") }
                    .help("Newer events")
                    .disabled(currentPage == 0)
                Button { page = currentPage + 1 } label: { Label("Older", systemImage: "chevron.right") }
                    .help("Older events")
                    .disabled(currentPage >= pageCount - 1)
            }
            .labelStyle(.iconOnly)
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func row(_ e: PersistedEvent) -> some View {
        HStack(spacing: 10) {
            Image(systemName: e.icon).foregroundStyle(e.tint).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(e.title).fontWeight(.medium)
                    if let p = e.projectName { Text(p).foregroundStyle(.secondary).font(.caption) }
                }
                if !e.body.isEmpty {
                    Text(e.body).foregroundStyle(.secondary).font(.caption).lineLimit(2).help(e.body)
                }
            }
            Spacer(minLength: 8)
            Text(e.date, format: .dateTime.hour().minute()).foregroundStyle(.secondary).font(.caption)
        }
        .padding(.vertical, 2)
        .contextMenu {
            if let project = app.projects.first(where: { $0.name == e.projectName }) {
                Button("Show Project") {
                    app.focusFromNotification(projectID: project.id, showLogs: e.category == .builds)
                }
            }
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString([e.title, e.body].filter { !$0.isEmpty }.joined(separator: "\n"),
                                               forType: .string)
            }
        }
    }

    private func reload() { events = app.eventStore.load() }   // the newest 1000, paged

    private var pageCount: Int { max(1, (filtered.count + pageSize - 1) / pageSize) }
    /// `page`, kept inside the pages there are (a refresh or a clear can leave fewer).
    private var currentPage: Int { min(max(0, page), pageCount - 1) }
    /// The `pageSize` events of the current page, newest first.
    private var pageEvents: ArraySlice<PersistedEvent> {
        let start = currentPage * pageSize
        return filtered[start..<min(start + pageSize, filtered.count)]
    }

    /// Wipe the persisted history and empty the list immediately (so the rows disappear without a
    /// manual Refresh), plus the sidebar "Recent" feed so the two stay consistent.
    private func clearHistory() {
        app.eventStore.clear()
        app.recentNotifications = []
        events = []
        page = 0
    }

    /// The events the search leaves: a match in the title, the body or the project name.
    private var filtered: [PersistedEvent] {
        guard !search.isEmpty else { return events }
        return events.filter {
            $0.title.localizedCaseInsensitiveContains(search)
                || $0.body.localizedCaseInsensitiveContains(search)
                || ($0.projectName?.localizedCaseInsensitiveContains(search) ?? false)
        }
    }

    /// "Today", "Yesterday", then the date.
    private static let dayTitle: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        f.doesRelativeDateFormatting = true
        return f
    }()

    /// The page's events grouped into day buckets, newest day first; within a day the newest-first
    /// order is kept.
    private var grouped: [(day: Date, title: String, events: [PersistedEvent])] {
        let cal = Calendar.current
        let byDay = Dictionary(grouping: pageEvents) { cal.startOfDay(for: $0.date) }
        return byDay.keys.sorted(by: >).map { day in
            (day, Self.dayTitle.string(from: day), byDay[day] ?? [])
        }
    }
}

/// Icon/tint for a persisted event — mirrors `NotificationItem`'s feed mapping so history and the
/// live feed read the same.
extension PersistedEvent {
    var icon: String {
        switch category {
        case .failures: return urgent ? "xmark.octagon.fill" : "exclamationmark.triangle.fill"
        case .recovery: return "arrow.clockwise.circle.fill"
        case .builds:   return "hammer.fill"
        case .pressure: return "gauge.with.dots.needle.67percent"
        }
    }

    var tint: Color {
        if urgent { return category == .pressure ? .orange : .red }
        switch category {
        case .recovery: return .green
        case .builds:   return .green
        case .pressure: return .yellow
        case .failures: return .orange
        }
    }
}
