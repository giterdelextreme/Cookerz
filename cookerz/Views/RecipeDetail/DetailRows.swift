import CookerzCore
import SwiftUI

/// Scroll targets in the detail list.
enum DetailAnchor: Hashable {
    case ingredient(IngredientRef)
    case step(Int)
}

/// A row briefly tinted after a jump. A new `token` restarts the fade when the same row is hit twice.
struct DetailHighlight {
    var anchor: DetailAnchor
    var token = UUID()
}

/// An ambiguous step mention waiting for the reader to pick a group.
struct MentionChoice: Equatable {
    var step: Int
    var refs: [IngredientRef]
}

/// Last tap position in a step's text. A class so writing it doesn't invalidate the view.
final class StepTapLocation {
    var step: Int?
    var location: CGPoint = .zero
}

/// What every ingredient and step row needs from the recipe screen: the derived content,
/// what's checked off and in the pantry, and the screen's jump-to-row action.
struct DetailRowContext {
    let derived: DerivedContent
    let progress: CookingProgress
    let stocks: [IngredientRef: PantryStock]
    /// The row tinted after a jump, if any.
    let highlighted: DetailAnchor?
    /// The ambiguous mention whose "Which butter?" popover is open.
    let mentionChoice: Binding<MentionChoice?>
    let lastStepTap: StepTapLocation
    /// Scrolls to a row and tints it briefly.
    let jump: (DetailAnchor) -> Void

    /// The recipe as shown (scaled to the servings picked).
    var shown: Recipe { derived.shown }

    /// The tint of a row right after a jump to it.
    func background(for anchor: DetailAnchor) -> Color? {
        highlighted == anchor ? Color.blue.opacity(0.18) : nil
    }
}

extension IngredientGroup {
    /// Whether the group has a name of its own (not just blanks).
    var isNamed: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Section title of a group; unnamed groups are "Ingredients".
    var displayTitle: String {
        isNamed ? name.trimmingCharacters(in: .whitespacesAndNewlines) : String(localized: "Ingredients")
    }
}

/// An ingredient line with a leading checkbox ("not needed anymore"), whose name is blue and
/// tappable when steps use it: one step → scroll there; several → a "Which step?" popover listing them.
struct DetailIngredientRow: View {
    let ingredient: Ingredient
    let ref: IngredientRef
    let context: DetailRowContext

    @Environment(AppModel.self) private var model
    @State private var isChoosingStep = false

    private var steps: [Int] { context.derived.usages[ref] ?? [] }
    private var done: Bool { context.progress.doneIngredients.contains(ref) }

    var body: some View {
        // Two buttons share the row, so both are borderless: each reacts only to its own tap.
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            CheckButton(isOn: done) { model.toggleIngredient(ref, recipeID: context.shown.id) }
            link
            if !done, let stock = context.stocks[ref] {
                PantryMarker(stock: stock)
            }
        }
    }

    @ViewBuilder private var link: some View {
        let label = Text(Self.line(ingredient, linked: !steps.isEmpty, done: done))
            .foregroundStyle(done ? .secondary : .primary)
            // Mac buttons centre multi-line labels; long ingredient lines read better ragged right.
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        // A crossed-out ingredient is plain text: no jump to its steps.
        switch done ? 0 : steps.count {
        case 0:
            label
        case 1:
            Button { context.jump(.step(steps[0])) } label: { label }
                .buttonStyle(.borderless)
                .accessibilityHint("Shows step \(steps[0] + 1)")
        default:
            Button { isChoosingStep = true } label: { label }
                .buttonStyle(.borderless)
                .accessibilityHint("Choose a step that uses it")
                .popover(isPresented: $isChoosingStep, attachmentAnchor: .rect(.bounds)) {
                    stepChoices
                        .presentationCompactAdaptation(.popover)
                }
        }
    }

    /// "Which step?": every step using the ingredient, with its text.
    private var stepChoices: some View {
        ChoiceList(
            title: "Which step?",
            options: steps.map { step in
                ChoiceList.Option(
                    id: step,
                    title: String(localized: "Step \(step + 1)"),
                    subtitle: IngredientMentions.plainText(context.shown.steps[step])
                )
            }
        ) { step in
            isChoosingStep = false
            context.jump(.step(step))
        }
    }

    /// "200 g **flour** (sifted)" with the name blue when `linked`; grey and struck through when `done`.
    private static func line(_ ingredient: Ingredient, linked: Bool, done: Bool) -> AttributedString {
        var name = AttributedString(ingredient.name)
        if linked && !done { name.foregroundColor = .blue }
        var line = AttributedString()
        if let amount = QuantityFormatter.amount(for: ingredient) { line += AttributedString(amount + " ") }
        line += name
        if let note = ingredient.note, !note.isEmpty { line += AttributedString(" (\(note))") }
        if done { line.strikethroughStyle = .single }
        return line
    }
}

/// One step: its number (tap to mark done), the text with mention links, and its timer buttons.
struct DetailStepRow: View {
    let index: Int
    let context: DetailRowContext

    @Environment(AppModel.self) private var model

    private var done: Bool { context.progress.doneSteps.contains(index) }

    var body: some View {
        let step = context.derived.steps[index]
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            number
            VStack(alignment: .leading, spacing: 8) {
                text(step)
                if !step.durations.isEmpty {
                    // Not tappable when done; a running timer keeps going (and stays in the tray).
                    StepTimerButtons(recipe: context.shown, stepIndex: index, durations: step.durations)
                        .disabled(done)
                        .opacity(done ? 0.5 : 1)
                }
            }
        }
    }

    /// The step's number; tapping it marks the step done (shown as a checkmark) and back.
    private var number: some View {
        Button {
            withAnimation {
                model.toggleStep(index, recipeID: context.shown.id, usages: context.derived.usages)
            }
        } label: {
            ZStack {
                // Keeps the column width stable whether the number or the checkmark shows.
                Text("\(index + 1)").hidden()
                if done {
                    Image(systemName: "checkmark.circle.fill")
                } else {
                    Text("\(index + 1)")
                }
            }
            .font(.headline.platformScaled)
            .foregroundStyle(.tint)
            .monospacedDigit()
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)
    }

    /// The step's text with blue mention links. Taps are also tracked so that, when a mention is
    /// ambiguous, the "Which butter?" popover points at the tapped word.
    private func text(_ step: DerivedContent.Step) -> some View {
        let lastTap = context.lastStepTap
        let tapPoint = lastTap.step == index ? lastTap.location : .zero
        let mentionChoice = context.mentionChoice
        return Text(done ? step.doneText : step.text)
            .foregroundStyle(done ? .secondary : .primary)
            .tint(done ? .secondary : .blue)
            .simultaneousGesture(SpatialTapGesture().onEnded { value in
                lastTap.step = index
                lastTap.location = value.location
            })
            .popover(
                isPresented: Binding(
                    get: { mentionChoice.wrappedValue?.step == index },
                    set: { if !$0 { mentionChoice.wrappedValue = nil } }
                ),
                attachmentAnchor: .rect(.rect(CGRect(origin: tapPoint, size: .zero).insetBy(dx: -4, dy: -10)))
            ) {
                if let choice = mentionChoice.wrappedValue {
                    ingredientChoices(for: choice)
                        .presentationCompactAdaptation(.popover)
                }
            }
    }

    /// "Which butter?": the groups holding an ingredient of that name.
    private func ingredientChoices(for choice: MentionChoice) -> some View {
        let groups = context.shown.ingredientGroups
        return ChoiceList(
            title: Self.choiceTitle(choice, groups: groups),
            options: choice.refs.enumerated().map { position, ref in
                ChoiceList.Option(
                    id: position,
                    title: groups[ref.group].displayTitle,
                    subtitle: groups.ingredient(at: ref).map { QuantityFormatter.line(for: $0) } ?? ""
                )
            }
        ) { position in
            context.mentionChoice.wrappedValue = nil
            context.jump(.ingredient(choice.refs[position]))
        }
    }

    /// "Which butter?"
    private static func choiceTitle(_ choice: MentionChoice, groups: [IngredientGroup]) -> String {
        guard let first = choice.refs.first, let ingredient = groups.ingredient(at: first) else { return "" }
        return String(localized: "Which \(ingredient.name)?")
    }
}
