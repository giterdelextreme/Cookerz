import Foundation
import UserNotifications
#if canImport(AlarmKit) && os(iOS)
import AlarmKit
import SwiftUI
#endif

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
final class AlarmAlerter {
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

            let step = timer.stepIndex + 1
            let title = LocalizedStringResource(
                stringLiteral: String(localized: "\(timer.recipeTitle): step \(step), \(timer.label) — done")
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
                metadata: CookingTimerMetadata(recipeTitle: timer.recipeTitle, stepNumber: step, label: timer.label),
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

/// Local notification when a timer ends (macOS, or iOS without alarm permission).
final class NotificationAlerter {
    private let presenter = ForegroundNotificationPresenter()

    /// Shows timer notifications as banners with sound while the app is in front too.
    func installForegroundPresenter() {
        UNUserNotificationCenter.current().delegate = presenter
    }

    func schedule(_ timer: CookingTimer, reportError: (String) -> Void) async {
        let center = UNUserNotificationCenter.current()
        do {
            guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                reportError(String(localized: """
                    Notifications are turned off for Cookerz, so timers can't alert you when they end. \
                    You can allow them in Settings.
                    """))
                return
            }
            let content = UNMutableNotificationContent()
            content.title = timer.recipeTitle
            content.body = String(localized: "Step \(timer.stepIndex + 1): \(timer.label) — time's up!")
            content.sound = .default
            content.interruptionLevel = .timeSensitive
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, timer.remaining()), repeats: false)
            let request = UNNotificationRequest(identifier: timer.id.uuidString, content: content, trigger: trigger)
            try await center.add(request)
        } catch {
            reportError(String(localized: "Could not schedule the timer notification: \(error.localizedDescription)"))
        }
    }

    func cancel(_ id: UUID) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id.uuidString])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id.uuidString])
    }
}

final class ForegroundNotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
