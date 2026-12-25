import Foundation
import Observation
#if canImport(AlarmKit) && os(iOS)
import AlarmKit
#endif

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
        func rank(_ timer: CookingTimer) -> Int {
            switch timer.state {
            case .finished: 0
            case .running: 1
            case .paused: 2
            }
        }
        return timers.sorted { lhs, rhs in
            if rank(lhs) != rank(rhs) { return rank(lhs) < rank(rhs) }
            return lhs.remaining() < rhs.remaining()
        }
    }

    /// The most recent timer for one duration of one step, if any.
    func timer(for source: StepTimerSlot) -> CookingTimer? {
        timers.last { $0.source.isSameDuration(as: source) }
    }

    // MARK: Actions

    /// Starts a new timer; existing ones keep running.
    func start(_ source: StepTimerSlot, label: String, seconds: Int) {
        let timer = CookingTimer(source, label: label, seconds: seconds)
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
    func toggle(_ source: StepTimerSlot, label: String, seconds: Int) {
        guard let timer = timer(for: source) else {
            start(source, label: label, seconds: seconds)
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
        start(timer.source, label: timer.label, seconds: Int(timer.duration))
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
                reportError(String(localized: """
                    Alarms are turned off for Cookerz, so timers use notifications instead. \
                    You can allow alarms in Settings.
                    """))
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
                timers[index].state = .finished(endedAt: ends)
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
                timers[index].state = .finished(endedAt: .now)
                didChange = true
            }
        }
        if didChange { changed() }
    }
    #endif
}
