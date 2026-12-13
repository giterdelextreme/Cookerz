import CookerzCore
import Foundation
import Observation
import UserNotifications
#if canImport(AlarmKit) && os(iOS)
import AlarmKit
import SwiftUI
#endif

/// A timer started from a step's duration. Any number can run at the same time.
struct CookingTimer: Identifiable, Codable, Hashable {
    enum State: Codable, Hashable {
        case running(ends: Date)
        case paused(remaining: TimeInterval)
        case finished(at: Date)
    }

    var id = UUID()
    var recipeID: UUID
    var recipeTitle: String
    /// 0-based step index.
    var stepIndex: Int
    /// Which duration of the step (a step can have several).
    var slot: Int
    /// The duration as written in the step ("3 minutes").
    var label: String
    var duration: TimeInterval
    var state: State
    /// `true` when an AlarmKit alarm rings for it, `false` for a local notification.
    var usesAlarm = false

    var isRunning: Bool {
        if case .running = state { true } else { false }
    }

    var isFinished: Bool {
        if case .finished = state { true } else { false }
    }

    /// "2:05", "1:02:05".
    static func clock(_ interval: TimeInterval) -> String {
        let seconds = Int(interval.rounded(.up))
        return Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }

    /// Time left; zero once finished.
    func remaining(at now: Date = .now) -> TimeInterval {
        switch state {
        case .running(let ends): max(0, ends.timeIntervalSince(now))
        case .paused(let remaining): remaining
        case .finished: 0
        }
    }
}

/// Every cooking timer of the app, wherever it was started. Survives relaunches (saved in
/// `UserDefaults`). On iOS each running timer is an AlarmKit alarm set for its end time (rings
/// like the Clock app, even in silent mode); elsewhere, or when alarms aren't allowed, a local
/// notification. The countdown itself is shown in the app only.
@Observable
final class CookingTimers {
    private(set) var timers: [CookingTimer] = []
    /// Called with a user-facing message when something goes wrong.
    @ObservationIgnored var reportError: (String) -> Void = { _ in }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let notifications = NotificationAlerter()
    @ObservationIgnored private var finishTask: Task<Void, Never>?
    #if canImport(AlarmKit) && os(iOS)
    @ObservationIgnored private let alarms = AlarmAlerter()
    @ObservationIgnored private var alarmUpdatesTask: Task<Void, Never>?
    /// Alarms seen in `alarmUpdates`: one that disappears was stopped outside the app.
    @ObservationIgnored private var seenAlarms: Set<UUID> = []
    @ObservationIgnored private var hasReportedAlarmDenial = false
    #endif

    private static let storageKey = "cookingTimers"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let saved = try? JSONDecoder().decode([CookingTimer].self, from: data) {
            timers = saved
        }
        notifications.installForegroundPresenter()
        #if canImport(AlarmKit) && os(iOS)
        observeAlarms()
        #endif
        scheduleFinish()
    }

    // MARK: Queries

    /// Finished first, then running (soonest end first), then paused.
    var sorted: [CookingTimer] {
        timers.sorted { a, b in
            func rank(_ timer: CookingTimer) -> Int {
                switch timer.state {
                case .finished: 0
                case .running: 1
                case .paused: 2
                }
            }
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            return a.remaining() < b.remaining()
        }
    }

    /// The most recent timer for one duration of one step, if any.
    func timer(recipeID: UUID, stepIndex: Int, slot: Int) -> CookingTimer? {
        timers.last { $0.recipeID == recipeID && $0.stepIndex == stepIndex && $0.slot == slot }
    }

    // MARK: Actions

    /// Starts a new timer; existing ones keep running.
    func start(recipeID: UUID, recipeTitle: String, stepIndex: Int, slot: Int, label: String, seconds: Int) {
        let timer = CookingTimer(
            recipeID: recipeID, recipeTitle: recipeTitle, stepIndex: stepIndex, slot: slot, label: label,
            duration: TimeInterval(seconds), state: .running(ends: .now + TimeInterval(seconds))
        )
        timers.append(timer)
        changed()
        Task { await schedule(timer) }
    }

    func pause(_ id: UUID) {
        guard let index = timers.firstIndex(where: { $0.id == id }), timers[index].isRunning else { return }
        timers[index].state = .paused(remaining: timers[index].remaining())
        changed()
        // Alarms and notifications ring at a fixed time: drop it now, schedule a new one on resume.
        cancelAlert(for: timers[index])
    }

    func resume(_ id: UUID) {
        guard let index = timers.firstIndex(where: { $0.id == id }),
              case .paused(let remaining) = timers[index].state else { return }
        timers[index].state = .running(ends: .now + remaining)
        let timer = timers[index]
        changed()
        Task { await schedule(timer) }
    }

    /// What tapping a step's timer does: start it, pause or resume it, or dismiss it once finished.
    func toggle(recipeID: UUID, recipeTitle: String, stepIndex: Int, slot: Int, label: String, seconds: Int) {
        guard let timer = timer(recipeID: recipeID, stepIndex: stepIndex, slot: slot) else {
            start(recipeID: recipeID, recipeTitle: recipeTitle, stepIndex: stepIndex, slot: slot, label: label, seconds: seconds)
            return
        }
        switch timer.state {
        case .running: pause(timer.id)
        case .paused: resume(timer.id)
        case .finished: remove(timer.id)
        }
    }

    /// Starts the same timer again from its full duration.
    func restart(_ id: UUID) {
        guard let timer = timers.first(where: { $0.id == id }) else { return }
        remove(id)
        start(recipeID: timer.recipeID, recipeTitle: timer.recipeTitle, stepIndex: timer.stepIndex,
              slot: timer.slot, label: timer.label, seconds: Int(timer.duration))
    }

    /// Stops and forgets a timer (running, paused or finished).
    func remove(_ id: UUID) {
        guard let timer = timers.first(where: { $0.id == id }) else { return }
        timers.removeAll { $0.id == id }
        changed()
        cancelAlert(for: timer)
    }

    // MARK: Scheduling

    /// Sets the alarm (or notification) for the end of a running timer.
    private func schedule(_ timer: CookingTimer) async {
        #if canImport(AlarmKit) && os(iOS)
        switch await alarms.schedule(timer) {
        case .scheduled:
            if let index = timers.firstIndex(where: { $0.id == timer.id }), timers[index].isRunning {
                timers[index].usesAlarm = true
                changed()
            } else {
                // Removed or paused while the alarm was being scheduled.
                alarms.cancel(timer.id)
            }
            return
        case .denied:
            if !hasReportedAlarmDenial {
                hasReportedAlarmDenial = true
                reportError(String(localized: "Alarms are turned off for Cookerz, so timers use notifications instead. You can allow alarms in Settings."))
            }
        case .failed(let message):
            reportError(message)
        }
        #endif
        // Notifications use the time left now (scheduling may have waited for a permission prompt).
        guard let index = timers.firstIndex(where: { $0.id == timer.id }), timers[index].isRunning else { return }
        if timers[index].usesAlarm {
            timers[index].usesAlarm = false
            changed()
        }
        await notifications.schedule(timers[index], reportError: reportError)
    }

    /// Removes the pending alarm or notification of a timer.
    private func cancelAlert(for timer: CookingTimer) {
        if timer.usesAlarm {
            #if canImport(AlarmKit) && os(iOS)
            // Forget it first, so its disappearance isn't taken for a Stop from outside the app.
            seenAlarms.remove(timer.id)
            alarms.cancel(timer.id)
            #endif
        } else {
            notifications.cancel(timer.id)
        }
    }

    /// Saves, and re-arms the task that marks the next timer as finished.
    private func changed() {
        if let data = try? JSONEncoder().encode(timers) {
            defaults.set(data, forKey: Self.storageKey)
        }
        scheduleFinish()
    }

    private func scheduleFinish() {
        finishTask?.cancel()
        let now = Date.now
        let ends = timers.compactMap { timer -> Date? in
            if case .running(let ends) = timer.state { ends } else { nil }
        }
        guard let next = ends.min() else { return }
        finishTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSince(now))))
            guard !Task.isCancelled else { return }
            self?.markFinishedTimers()
        }
    }

    private func markFinishedTimers() {
        let now = Date.now
        var didChange = false
        for index in timers.indices {
            if case .running(let ends) = timers[index].state, ends <= now.addingTimeInterval(0.5) {
                timers[index].state = .finished(at: ends)
                didChange = true
            }
        }
        if didChange { changed() } else { scheduleFinish() }
    }

    // MARK: AlarmKit sync

    #if canImport(AlarmKit) && os(iOS)
    /// Mirrors what happens outside the app: the alarm ringing, and Stop on the ringing alarm.
    private func observeAlarms() {
        // Forget running alarm-backed timers whose alarm no longer exists (stopped while the app was closed).
        if let current = try? AlarmManager.shared.alarms {
            let ids = Set(current.map(\.id))
            seenAlarms = ids
            let stale = timers.filter { $0.usesAlarm && $0.isRunning && !ids.contains($0.id) }
            if !stale.isEmpty {
                timers.removeAll { timer in stale.contains { $0.id == timer.id } }
                changed()
            }
        }
        alarmUpdatesTask = Task { [weak self] in
            for await alarms in AlarmManager.shared.alarmUpdates {
                self?.apply(alarms)
            }
        }
    }

    private func apply(_ alarms: [Alarm]) {
        let byID = Dictionary(alarms.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var didChange = false
        for timer in timers where timer.usesAlarm {
            guard let index = timers.firstIndex(where: { $0.id == timer.id }) else { continue }
            guard let alarm = byID[timer.id] else {
                // Gone after having existed: the ringing alarm was stopped.
                if seenAlarms.contains(timer.id) {
                    seenAlarms.remove(timer.id)
                    timers.remove(at: index)
                    didChange = true
                }
                continue
            }
            seenAlarms.insert(alarm.id)
            if alarm.state == .alerting, timer.isRunning {
                timers[index].state = .finished(at: .now)
                didChange = true
            }
        }
        if didChange { changed() }
    }
    #endif
}

// MARK: - AlarmKit

#if canImport(AlarmKit) && os(iOS)
/// What the alarm carries about its timer (required by AlarmKit's attributes).
nonisolated struct CookingTimerMetadata: AlarmMetadata {
    var recipeTitle: String
    /// 1-based step number.
    var stepNumber: Int
    /// The duration as written in the step ("3 minutes").
    var label: String
}

/// Schedules cooking timers as AlarmKit alarms at their end time. Alert-only alarms (no
/// countdown presentation), so no widget extension is needed: the countdown is in the app.
private final class AlarmAlerter {
    enum Outcome {
        case scheduled
        case denied
        case failed(String)
    }

    func schedule(_ timer: CookingTimer) async -> Outcome {
        let manager = AlarmManager.shared
        do {
            var state = manager.authorizationState
            if state == .notDetermined {
                state = try await manager.requestAuthorization()
            }
            guard state == .authorized else { return .denied }

            let title = LocalizedStringResource(
                stringLiteral: String(localized: "\(timer.recipeTitle): step \(timer.stepIndex + 1), \(timer.label) — done")
            )
            let alert: AlarmPresentation.Alert
            if #available(iOS 26.1, *) {
                alert = AlarmPresentation.Alert(title: title)
            } else {
                alert = AlarmPresentation.Alert(
                    title: title,
                    stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill")
                )
            }
            let attributes = AlarmAttributes(
                presentation: AlarmPresentation(alert: alert),
                metadata: CookingTimerMetadata(recipeTitle: timer.recipeTitle, stepNumber: timer.stepIndex + 1, label: timer.label),
                tintColor: .orange
            )
            let configuration = AlarmManager.AlarmConfiguration.alarm(
                schedule: .fixed(.now + max(1, timer.remaining())),
                attributes: attributes
            )
            _ = try await manager.schedule(id: timer.id, configuration: configuration)
            return .scheduled
        } catch {
            return .failed(String(localized: "Could not set the alarm: \(error.localizedDescription)"))
        }
    }

    func cancel(_ id: UUID) {
        try? AlarmManager.shared.cancel(id: id)
    }
}
#endif

// MARK: - Notifications

/// Local notification when a timer ends (macOS, visionOS, or iOS without alarm permission).
private final class NotificationAlerter {
    private let presenter = ForegroundNotificationPresenter()

    /// Shows timer notifications as banners with sound while the app is in front too.
    func installForegroundPresenter() {
        UNUserNotificationCenter.current().delegate = presenter
    }

    func schedule(_ timer: CookingTimer, reportError: (String) -> Void) async {
        let center = UNUserNotificationCenter.current()
        do {
            guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                reportError(String(localized: "Notifications are turned off for Cookerz, so timers can't alert you when they end. You can allow them in Settings."))
                return
            }
            let content = UNMutableNotificationContent()
            content.title = timer.recipeTitle
            content.body = String(localized: "Step \(timer.stepIndex + 1): \(timer.label) — time's up!")
            content.sound = .default
            content.interruptionLevel = .timeSensitive
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, timer.remaining()), repeats: false)
            try await center.add(UNNotificationRequest(identifier: timer.id.uuidString, content: content, trigger: trigger))
        } catch {
            reportError(String(localized: "Could not schedule the timer notification: \(error.localizedDescription)"))
        }
    }

    func cancel(_ id: UUID) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id.uuidString])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id.uuidString])
    }
}

private final class ForegroundNotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
