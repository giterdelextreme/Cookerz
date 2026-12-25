import CookerzCore
import SwiftUI

/// Everything the detail list derives from the recipe: the scaled recipe, which steps use which
/// ingredient, and each step's styled text (normal and done) and durations. Parsing step text
/// is the costly part, so it's done once here rather than on every body pass.
nonisolated struct DerivedContent: Sendable {
    struct Step: Sendable {
        var text: AttributedString
        var doneText: AttributedString
        var durations: [(text: String, duration: StepDuration)]
    }

    let source: Recipe
    let servings: Int?
    let shown: Recipe
    let usages: [IngredientRef: [Int]]
    let steps: [Step]

    /// Parsing every step is the costly part: do it off the main thread.
    @concurrent
    static func build(recipe: Recipe, servings: Int?) async -> Self {
        Self(recipe: recipe, servings: servings)
    }

    init(recipe: Recipe, servings: Int?) {
        source = recipe
        self.servings = servings
        let shown = servings.map { recipe.scaled(toServings: $0) } ?? recipe
        self.shown = shown
        usages = IngredientMentions.usages(in: shown)
        steps = shown.steps.enumerated().map { index, step in
            Step(
                text: Self.stepText(step, step: index, groups: shown.ingredientGroups, done: false),
                doneText: Self.stepText(step, step: index, groups: shown.ingredientGroups, done: true),
                durations: IngredientMentions.durations(in: step)
            )
        }
    }

    /// Step text with mentions turned into blue links and durations into orange ones (markup removed).
    /// When `done`, it's plain struck-through text: no links, no colours.
    private static func stepText(
        _ step: String,
        step index: Int,
        groups: [IngredientGroup],
        done: Bool
    ) -> AttributedString {
        var result = AttributedString()
        var timerSlot = 0
        for segment in IngredientMentions.segments(in: step, groups: groups) {
            switch segment {
            case .text(let text):
                result += AttributedString(text)
            case let .mention(text, refs):
                var mention = AttributedString(text)
                if !done {
                    mention.link = IngredientLink.url(for: refs, step: index)
                    mention.foregroundColor = .blue
                }
                result += mention
            case .timer(let text, _):
                var duration = AttributedString(text)
                if !done {
                    duration.link = TimerLink.url(step: index, slot: timerSlot)
                    duration.foregroundColor = Color("Highlight") // by name: this runs off the main actor
                }
                result += duration
                timerSlot += 1
            }
        }
        if done { result.strikethroughStyle = .single }
        return result
    }
}

/// What the cached content depends on.
struct DerivedKey: Equatable {
    var recipe: Recipe?
    var servings: Int?
}

/// Internal URL carried by step mentions: `cookerz-ingredient://mention?step=2&ref=0.2&ref=1.0`.
nonisolated enum IngredientLink {
    static let scheme = "cookerz-ingredient"

    static func url(for refs: [IngredientRef], step: Int) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "mention"
        components.queryItems = [URLQueryItem(name: "step", value: String(step))]
            + refs.map { URLQueryItem(name: "ref", value: "\($0.group).\($0.index)") }
        return components.url
    }

    /// The step index and ingredient refs of a mention URL; `nil` for any other URL.
    static func parse(_ url: URL) -> (step: Int, refs: [IngredientRef])? {
        guard url.scheme == scheme,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let step = items.first(where: { $0.name == "step" })?.value.flatMap({ Int($0) }) else { return nil }
        let refs = items.filter { $0.name == "ref" }.compactMap { item -> IngredientRef? in
            let parts = (item.value ?? "").split(separator: ".").compactMap { Int($0) }
            return parts.count == 2 ? IngredientRef(group: parts[0], index: parts[1]) : nil
        }
        return refs.isEmpty ? nil : (step, refs)
    }
}

/// Internal URL carried by step durations: `cookerz-timer://start?step=2&slot=0`.
nonisolated enum TimerLink {
    static let scheme = "cookerz-timer"

    static func url(step: Int, slot: Int) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "start"
        components.queryItems = [
            URLQueryItem(name: "step", value: String(step)),
            URLQueryItem(name: "slot", value: String(slot))
        ]
        return components.url
    }

    /// The step index and duration slot of a timer URL; `nil` for any other URL.
    static func parse(_ url: URL) -> (step: Int, slot: Int)? {
        guard url.scheme == scheme,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let step = items.first(where: { $0.name == "step" })?.value.flatMap({ Int($0) }),
              let slot = items.first(where: { $0.name == "slot" })?.value.flatMap({ Int($0) }) else { return nil }
        return (step, slot)
    }
}
