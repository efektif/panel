import EventKit
import SwiftUI

/// Today's events. Access is asked for from a button, never on opening the panel.
@MainActor
final class CalendarService: ObservableObject {
    struct Event: Identifiable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let allDay: Bool
    }

    static let shared = CalendarService()
    @Published private(set) var events: [Event] = []
    @Published private(set) var canAsk = EKEventStore.authorizationStatus(for: .event) == .notDetermined
    private let store = EKEventStore()

    func load() {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return }
        let start = Calendar.current.startOfDay(for: Date())
        guard let end = Calendar.current.date(byAdding: .day, value: 1, to: start) else { return }
        events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .sorted { $0.startDate < $1.startDate }
            .map { Event(id: "\($0.eventIdentifier ?? "")\($0.startDate.timeIntervalSince1970)", title: $0.title ?? "Untitled", start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay) }
    }

    func ask() {
        store.requestFullAccessToEvents { [weak self] _, _ in
            Task { @MainActor in
                self?.canAsk = false
                self?.load()
            }
        }
    }
}
