import CookerzCore
import Foundation
import Observation
import UserNotifications

/// Local notifications for pantry items about to expire, and their settings.
///
/// One notification per day that has something expiring `leadDays` later, at 9:00, listing
/// those products. iOS keeps at most 64 pending notifications per app (shared with cooking
/// timers), so only the soonest `maxScheduled` days are scheduled; the rest follow as the
/// schedule is rebuilt on launch and after every pantry change.
@Observable
final class PantryReminders {
    /// Off by default; turn on with `setEnabled(_:)`, which asks for permission.
    private(set) var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Keys.enabled) }
    }

    /// Days before the expiry date to remind (and to show items as "expiring soon"). 0 = on the day.
    var leadDays: Int {
        didSet {
            defaults.set(leadDays, forKey: Keys.leadDays)
            reschedule(for: lastPantry)
        }
    }

    @ObservationIgnored var reportError: (String) -> Void = { _ in }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var lastPantry = Pantry()
    @ObservationIgnored private var pending: Task<Void, Never>?

    static let reminderHour = 9
    static let maxScheduled = 40
    private static let idPrefix = "pantry."

    private enum Keys {
        static let enabled = "pantryRemindersEnabled"
        static let leadDays = "pantryReminderDays"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isEnabled = defaults.bool(forKey: Keys.enabled)
        leadDays = defaults.object(forKey: Keys.leadDays) as? Int ?? 2
    }

    /// Turning on asks for notification permission; if refused, reminders stay off.
    func setEnabled(_ enabled: Bool) async {
        guard enabled else {
            isEnabled = false
            reschedule(for: lastPantry)
            return
        }
        do {
            guard try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) else {
                isEnabled = false
                reportError(String(localized: """
                    Notifications are turned off for Cookerz, so it can't remind you about expiring food. \
                    You can allow them in Settings.
                    """))
                return
            }
            isEnabled = true
            reschedule(for: lastPantry)
        } catch {
            isEnabled = false
            reportError(String(localized: "Could not turn on expiry reminders: \(error.localizedDescription)"))
        }
    }

    /// Replaces every pending pantry notification with ones for `pantry`.
    /// Calls are serialised; only the latest pantry matters.
    func reschedule(for pantry: Pantry) {
        lastPantry = pantry
        let requests = isEnabled ? Self.requests(for: pantry, leadDays: leadDays, now: .now) : []
        pending = Task { [previous = pending] in
            await previous?.value
            await Self.replacePending(with: requests)
        }
    }

    private static func replacePending(with requests: [UNNotificationRequest]) async {
        let center = UNUserNotificationCenter.current()
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(idPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: old)
        for request in requests {
            try? await center.add(request)
        }
    }

    /// One request per reminder day, soonest first, skipping days already past.
    static func requests(
        for pantry: Pantry,
        leadDays: Int,
        now: Date,
        calendar: Calendar = .current
    ) -> [UNNotificationRequest] {
        // Expiry day → product names expiring then.
        var byExpiry: [PantryDay: [String]] = [:]
        for product in pantry.products {
            for day in Set(product.batches.compactMap(\.expiresOn)) {
                byExpiry[day, default: []].append(product.name)
            }
        }
        return byExpiry.keys.sorted()
            .compactMap { expiry -> (PantryDay, Date)? in
                let remindDay = expiry.adding(days: -leadDays)
                guard let date = remindDay.date(hour: reminderHour, calendar: calendar), date > now else { return nil }
                return (expiry, date)
            }
            .prefix(maxScheduled)
            .map { expiry, date in
                let names = byExpiry[expiry, default: []]
                    .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                let content = UNMutableNotificationContent()
                content.title = String(localized: "Expiring Soon")
                content.body = body(names: names, expiry: expiry, leadDays: leadDays, calendar: calendar)
                content.sound = .default
                let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                return UNNotificationRequest(identifier: idPrefix + expiry.string, content: content, trigger: trigger)
            }
    }

    /// "Milk and eggs expire in 2 days (Dec 16)."
    private static func body(names: [String], expiry: PantryDay, leadDays: Int, calendar: Calendar) -> String {
        let list = names.formatted(.list(type: .and))
        let date = expiry.date(hour: 12, calendar: calendar)?
            .formatted(.dateTime.month(.abbreviated).day()) ?? expiry.string
        switch leadDays {
        case 0: return String(localized: "\(list): expires today.")
        case 1: return String(localized: "\(list): expires tomorrow (\(date)).")
        default: return String(localized: "\(list): expires in \(leadDays) days (\(date)).")
        }
    }
}
