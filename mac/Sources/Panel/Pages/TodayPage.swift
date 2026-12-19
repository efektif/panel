import SwiftUI
import EventKit

@MainActor
final class CalendarService: ObservableObject {
    static let shared = CalendarService()
    @Published var events: [(title: String, start: Date, end: Date)] = []
    @Published var denied = false
    private var loaded = false
    private let store = EKEventStore()

    func load() {
        let status = EKEventStore.authorizationStatus(for: .event)
        switch status {
        case .fullAccess, .authorized:
            fetch()
        case .notDetermined:
            store.requestFullAccessToEvents { [weak self] granted, _ in
                Task { @MainActor in
                    if granted { self?.fetch() } else { self?.denied = true }
                }
            }
        default:
            denied = true
        }
    }

    func fetch() {
        let cal = Calendar.current
        let start = cal.startOfDay(for: Date())
        guard let end = cal.date(byAdding: .day, value: 1, to: start) else { return }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let list = store.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }
            .map { (title: $0.title ?? "(no title)", start: $0.startDate ?? Date(), end: $0.endDate ?? Date()) }
        events = list
        loaded = true
    }
}

struct TodayPage: View {
    @ObservedObject var model: PanelModel
    @ObservedObject var cal = CalendarService.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Date.now.formatted(.dateTime.weekday(.wide).month().day()))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)

                summaryRow

                if !cal.events.isEmpty {
                    section("Calendar") {
                        ForEach(Array(cal.events.enumerated()), id: \.offset) { _, ev in
                            HStack(spacing: 8) {
                                Circle().fill(Color.accentColor).frame(width: 6, height: 6)
                                Text(ev.title).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                                Spacer()
                                Text("\(ev.start.formatted(date: .omitted, time: .shortened))–\(ev.end.formatted(date: .omitted, time: .shortened))")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.white.opacity(0.5))
                            }
                        }
                    }
                } else if cal.denied {
                    section("Calendar") {
                        Text("Calendar access denied. Enable in System Settings › Privacy & Security › Calendars.")
                            .font(.system(size: 10)).foregroundStyle(.white.opacity(0.45))
                    }
                }

                dueTasks
                focusSummary
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
        .onAppear { cal.load() }
    }

    private var summaryRow: some View {
        HStack(spacing: 8) {
            statCard("Open tasks", "\(openTasks.count)", "checklist")
            statCard("Active now", formatDuration(UsageService.shared.today.activeSeconds), "clock")
            statCard("Focus today", formatDuration(focusTodayMinutes * 60), "timer")
        }
    }

    private func statCard(_ title: String, _ value: String, _ symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
            Text(value).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(.white)
            Text(title).font(.system(size: 9)).foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
    }

    private var openTasks: [SyncRecord] {
        model.store.records(kind: "task").filter { ($0.data["done"] as? Bool) == false }
    }

    private var dueTasks: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Tasks").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            if openTasks.isEmpty {
                Text("Nothing open. Add one in Tasks.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.4))
            } else {
                ForEach(openTasks.prefix(5)) { t in
                    HStack(spacing: 8) {
                        Image(systemName: "circle").font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
                        Text((t.data["title"] as? String) ?? "Untitled").font(.system(size: 12)).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                        Spacer()
                        if let due = (t.data["due"] as? NSNumber)?.doubleValue {
                            Text(Date(timeIntervalSince1970: due / 1000).formatted(date: .abbreviated, time: .shortened))
                                .font(.system(size: 9)).foregroundStyle(.white.opacity(0.45))
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 4)
    }

    private var focusTodayMinutes: Int {
        let start = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 * 1000
        return model.store.records(kind: "focus_session").reduce(0) { acc, r in
            let started = (r.data["startedAt"] as? NSNumber)?.doubleValue ?? 0
            let dur = (r.data["duration"] as? Int) ?? 0
            return started >= start && ((r.data["completed"] as? Bool) ?? false) ? acc + dur / 60 : acc
        }
    }

    private var focusSummary: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Focus").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            Text(focusTodayMinutes == 0 ? "No focus sessions today." : "\(focusTodayMinutes) min focused today.")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
        }
        .padding(.horizontal, 4)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            VStack(alignment: .leading, spacing: 6) { content() }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
        }
    }
}
