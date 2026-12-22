import AppKit
import EventKit
import SwiftUI

/// The next two days from the Mac's calendars. Read only, and only after you allow it.
final class CalendarService: ObservableObject {
    struct Item: Identifiable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let allDay: Bool
        let color: Color
    }

    @Published private(set) var events: [Item] = []
    @Published private(set) var allowed = false
    @Published private(set) var refused = false
    private let store = EKEventStore()
    private var sample = false

    func refresh() {
        guard !sample else { return }
        let status = EKEventStore.authorizationStatus(for: .event)
        allowed = status == .fullAccess
        refused = status == .denied || status == .restricted || status == .writeOnly
        guard allowed else { return }
        let now = Date()
        let end = Calendar.current.date(byAdding: .day, value: 2, to: Calendar.current.startOfDay(for: now)) ?? now
        events = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
            .sorted { $0.startDate < $1.startDate }
            .prefix(12)
            .map { Item(id: "\($0.eventIdentifier ?? $0.title ?? "")-\($0.startDate.timeIntervalSince1970)",
                        title: $0.title ?? "Event", start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay,
                        color: Color(nsColor: $0.calendar.color ?? .systemBlue)) }
    }

    func connect() {
        if refused {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        store.requestFullAccessToEvents { [weak self] _, _ in DispatchQueue.main.async { self?.refresh() } }
    }

    /// Sample content for the self-test's snapshots.
    func preview() {
        sample = true
        allowed = true
        let now = Date()
        events = [("Launch review", Color.indigo), ("Lunch with Sam", .orange), ("Design sync", .indigo)].enumerated().map {
            Item(id: $0.element.0, title: $0.element.0, start: now.addingTimeInterval(Double($0.offset) * 5400),
                 end: now.addingTimeInterval(Double($0.offset) * 5400 + 3600), allDay: false, color: $0.element.1)
        }
    }
}
