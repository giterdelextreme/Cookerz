import SwiftUI

/// Bar at the bottom of every screen listing the cooking timers: recipe, step, time left,
/// pause/resume and cancel. More than two timers collapse into a summary line until tapped.
struct TimerTray: View {
    @Environment(AppModel.self) private var model
    @State private var isExpanded = false

    var body: some View {
        let timers = model.timers.sorted
        if !timers.isEmpty {
            VStack(spacing: 0) {
                if timers.count > 2 && !isExpanded {
                    summary(timers)
                } else {
                    ForEach(Array(timers.enumerated()), id: \.element.id) { index, timer in
                        if index > 0 { Divider() }
                        TimerTrayRow(timer: timer)
                    }
                    if timers.count > 2 {
                        Divider()
                        Button {
                            withAnimation(.snappy) { isExpanded = false }
                        } label: {
                            Label("Collapse", systemImage: "chevron.down")
                                .font(.footnote.platformScaled.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .trayBackground()
            .padding(.horizontal, 12)
            .padding(.bottom, 4)
            .animation(.snappy, value: timers.map(\.id))
        }
    }

    /// "3 timers · next 2:14" (or "1 done").
    private func summary(_ timers: [CookingTimer]) -> some View {
        Button {
            withAnimation(.snappy) { isExpanded = true }
        } label: {
            HStack(spacing: 10) {
                let finished = timers.filter(\.isFinished).count
                Image(systemName: finished > 0 ? "bell.fill" : "timer")
                    .foregroundStyle(Color.highlight)
                    .symbolEffect(.wiggle, options: .repeating, isActive: finished > 0)
                Text("^[\(timers.count) timer](inflect: true)")
                    .font(.subheadline.platformScaled.weight(.semibold))
                if finished > 0 {
                    Text("· \(finished) done")
                        .font(.subheadline.platformScaled.weight(.semibold))
                        .foregroundStyle(Color.highlight)
                } else if let next = timers.first(where: \.isRunning), case .running(let ends) = next.state {
                    Text("· next")
                        .foregroundStyle(.secondary)
                    Text(timerInterval: Date.now...max(Date.now, ends), countsDown: true)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.up")
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows all timers")
    }
}

/// One timer: "Lasagna / Step 3 · 10 minutes", time left, pause/resume, cancel.
private struct TimerTrayRow: View {
    let timer: CookingTimer

    @Environment(AppModel.self) private var model

    var body: some View {
        let timers = model.timers
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(timer.recipeTitle)
                    .font(.subheadline.platformScaled.weight(.semibold))
                    .lineLimit(1)
                Text("Step \(timer.stepIndex + 1) · \(timer.label)")
                    .font(.caption.platformScaled)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)

            switch timer.state {
            case .running(let ends):
                Text(timerInterval: Date.now...max(Date.now, ends), countsDown: true)
                    .font(.title3.platformScaled.weight(.semibold))
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .frame(minWidth: 64, alignment: .trailing)
                    .fixedSize()
                iconButton("Pause", systemImage: "pause.fill") { timers.pause(timer.id) }
            case .paused(let remaining):
                Text(CookingTimer.clock(remaining))
                    .font(.title3.platformScaled.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 64, alignment: .trailing)
                    .fixedSize()
                iconButton("Resume", systemImage: "play.fill") { timers.resume(timer.id) }
            case .finished:
                Label("Done", systemImage: "bell.fill")
                    .font(.subheadline.platformScaled.weight(.bold))
                    .foregroundStyle(.white)
                    .symbolEffect(.wiggle, options: .repeating)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.highlight))
                iconButton("Restart", systemImage: "arrow.counterclockwise") { timers.restart(timer.id) }
            }
            iconButton(timer.isFinished ? "Dismiss" : "Cancel", systemImage: "xmark") { timers.remove(timer.id) }
        }
        .padding(.vertical, 8)
    }

    private func iconButton(
        _ title: LocalizedStringKey,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(title, systemImage: systemImage, action: action)
            .labelStyle(.iconOnly)
            .font(.body.platformScaled.weight(.semibold))
            .frame(width: 34, height: 34)
            .background(Circle().fill(Color.highlight.opacity(0.15)))
            .foregroundStyle(Color.highlight)
            .buttonStyle(.plain)
            .contentShape(Circle())
    }
}

private extension View {
    /// Liquid Glass tray.
    func trayBackground() -> some View {
        glassEffect(.regular, in: .rect(cornerRadius: 22))
    }
}
