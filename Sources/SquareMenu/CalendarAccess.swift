import EventKit
import Foundation

/// Calendar access (EventKit) for plugins: `sm.calendar.*`.
/// macOS asks for permission once, on the first `requestAccess()`.
enum CalendarAccess {
    static let store = EKEventStore()

    /// authorized | denied | notDetermined | restricted | writeOnly, without asking for permission.
    static func status() -> String {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return "authorized"
        case .writeOnly: return "writeOnly"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "notDetermined"
        @unknown default: return "unknown"
        }
    }

    /// Request access (shows the system dialog if not asked yet).
    static func requestAccess() async -> Bool {
        if await MainActor.run(body: { Notifier.dryRun }) { return false }
        do { return try await store.requestFullAccessToEvents() } catch { return false }
    }

    /// Events in [from, to] (milliseconds since 1970), sorted by start.
    static func events(from: Double, to: Double, calendars: [String]?) throws -> [[String: Any]] {
        guard status() == "authorized" else { throw ConfigError.message("no calendar access") }
        var cals: [EKCalendar]?
        if let names = calendars, !names.isEmpty {
            cals = store.calendars(for: .event).filter { names.contains($0.title) }
        }
        let predicate = store.predicateForEvents(
            withStart: Date(timeIntervalSince1970: from / 1000),
            end: Date(timeIntervalSince1970: to / 1000),
            calendars: cals
        )
        return store.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }
            .map { e in
                var d: [String: Any] = [
                    "id": e.eventIdentifier ?? "",
                    "title": e.title ?? "",
                    "start": e.startDate.timeIntervalSince1970 * 1000,
                    "end": e.endDate.timeIntervalSince1970 * 1000,
                    "allDay": e.isAllDay,
                    "calendar": e.calendar?.title ?? "",
                ]
                if let s = e.location { d["location"] = s }
                if let s = e.notes { d["notes"] = String(s.prefix(4000)) }
                if let u = e.url { d["url"] = u.absoluteString }
                if let c = e.calendar?.cgColor, let comps = c.components, comps.count >= 3 {
                    d["color"] = String(format: "#%02X%02X%02X", Int(comps[0] * 255), Int(comps[1] * 255), Int(comps[2] * 255))
                }
                return d
            }
    }
}
