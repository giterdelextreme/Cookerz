import CookerzCore
import SwiftUI

/// One clock button per duration of a step.
struct StepTimerButtons: View {
    let recipe: Recipe
    let stepIndex: Int
    let durations: [(text: String, duration: StepDuration)]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(durations.indices, id: \.self) { slot in
                StepTimerButton(
                    source: StepTimerSlot(recipe: recipe, stepIndex: stepIndex, slot: slot),
                    text: durations[slot].text,
                    duration: durations[slot].duration
                )
            }
        }
    }
}

/// Clock capsule of one duration: "⏱ 3 min" → tap starts; while running it counts down and a
/// tap pauses (tap again resumes); once finished it rings ("Done") and a tap dismisses it.
struct StepTimerButton: View {
    let source: StepTimerSlot
    let text: String
    let duration: StepDuration

    @Environment(AppModel.self) private var model

    var body: some View {
        let timers = model.timers
        let timer = timers.timer(for: source)
        Button {
            timers.toggle(source, label: text, seconds: duration.seconds)
        } label: {
            label(for: timer)
        }
        .buttonStyle(.borderless)
        .contextMenu {
            if let timer {
                Button("Restart", systemImage: "arrow.counterclockwise") { timers.restart(timer.id) }
                Button("Start Another", systemImage: "plus") { start() }
                Button("Cancel Timer", systemImage: "xmark", role: .destructive) { timers.remove(timer.id) }
            } else {
                Button("Start Timer", systemImage: "timer") { start() }
            }
        }
        .accessibilityLabel(accessibilityLabel(for: timer))
    }

    private func start() {
        model.timers.start(source, label: text, seconds: duration.seconds)
    }

    private func label(for timer: CookingTimer?) -> some View {
        HStack(spacing: 5) {
            switch timer?.state {
            case nil:
                Image(systemName: "timer")
                Text(StepDurations.label(for: duration))
            case .running(let ends)?:
                Image(systemName: "timer")
                Text(timerInterval: Date.now...max(Date.now, ends), countsDown: true)
                Image(systemName: "pause.fill")
                    .font(.caption2.platformScaled)
            case .paused(let remaining)?:
                Image(systemName: "timer")
                Text(CookingTimer.clock(remaining))
                Image(systemName: "play.fill")
                    .font(.caption2.platformScaled)
            case .finished?:
                Image(systemName: "bell.fill")
                    .symbolEffect(.wiggle, options: .repeating)
                Text("Done")
            }
        }
        .font(.subheadline.platformScaled.weight(.semibold))
        .monospacedDigit()
        .foregroundStyle(timer?.isFinished == true ? Color.white : Color.highlight)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(timer?.isFinished == true ? Color.highlight : Color.highlight.opacity(0.15)))
        .contentShape(Capsule())
    }

    private func accessibilityLabel(for timer: CookingTimer?) -> String {
        let length = StepDurations.label(for: duration)
        switch timer?.state {
        case nil: return String(localized: "Start \(length) timer")
        case .running?: return String(localized: "\(length) timer running, double-tap to pause")
        case .paused?: return String(localized: "\(length) timer paused, double-tap to resume")
        case .finished?: return String(localized: "\(length) timer done, double-tap to dismiss")
        }
    }
}
