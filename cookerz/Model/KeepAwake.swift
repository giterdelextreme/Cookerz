import Foundation
import Observation
#if canImport(UIKit)
import UIKit
#endif

/// "Keep awake" toggle for cooking with a recipe open: while on, the device doesn't sleep when idle.
///
/// On macOS a `ProcessInfo` activity holds off both idle system sleep and display sleep (visible
/// in `pmset -g assertions`); on iPhone/iPad the idle timer is disabled. Either way the
/// system lets go automatically when the app quits.
@Observable
final class KeepAwake {
    var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            apply()
        }
    }

    #if os(macOS)
    /// Token from `beginActivity`, held while the Mac is kept awake.
    @ObservationIgnored private var activity: (any NSObjectProtocol)?
    #endif

    /// Short name for the button and menu item.
    static var title: String {
        #if os(macOS)
        String(localized: "Keep Mac Awake")
        #else
        String(localized: "Keep Screen On")
        #endif
    }

    private func apply() {
        #if os(macOS)
        if isOn {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleDisplaySleepDisabled],
                reason: "Cooking: keeping the Mac awake"
            )
        } else if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
        #elseif canImport(UIKit)
        UIApplication.shared.isIdleTimerDisabled = isOn
        #endif
    }
}
