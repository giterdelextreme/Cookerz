import CookerzCore
import Foundation

/// One duration of one recipe step: where a cooking timer comes from.
struct StepTimerSlot {
    var recipeID: UUID
    var recipeTitle: String
    /// 0-based step index.
    var stepIndex: Int
    /// Which duration of the step (a step can have several).
    var slot: Int
}

extension StepTimerSlot {
    /// Duration `slot` of step `stepIndex` in `recipe`.
    init(recipe: Recipe, stepIndex: Int, slot: Int) {
        self.init(recipeID: recipe.id, recipeTitle: recipe.title, stepIndex: stepIndex, slot: slot)
    }

    /// Same recipe, step and duration. The title is ignored: the recipe may have been renamed
    /// since the timer started.
    func isSameDuration(as other: Self) -> Bool {
        recipeID == other.recipeID && stepIndex == other.stepIndex && slot == other.slot
    }
}

/// Where a cooking timer is: counting down, paused, or ringing.
enum CookingTimerState: Codable, Hashable {
    case running(ends: Date)
    case paused(remaining: TimeInterval)
    case finished(endedAt: Date)

    /// Saved timers were written with the label `at`: keep reading and writing it.
    private enum FinishedCodingKeys: String, CodingKey {
        case endedAt = "at"
    }
}

/// A timer started from a step's duration. Any number can run at the same time.
struct CookingTimer: Identifiable, Codable, Hashable {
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
    var state: CookingTimerState
    /// `true` when an AlarmKit alarm rings for it, `false` for a local notification.
    var usesAlarm = false

    /// A new running timer for `source`, ending `seconds` from now.
    init(_ source: StepTimerSlot, label: String, seconds: Int) {
        recipeID = source.recipeID
        recipeTitle = source.recipeTitle
        stepIndex = source.stepIndex
        slot = source.slot
        self.label = label
        duration = TimeInterval(seconds)
        state = .running(ends: .now + TimeInterval(seconds))
    }

    /// The step duration this timer was started from.
    var source: StepTimerSlot {
        StepTimerSlot(recipeID: recipeID, recipeTitle: recipeTitle, stepIndex: stepIndex, slot: slot)
    }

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
