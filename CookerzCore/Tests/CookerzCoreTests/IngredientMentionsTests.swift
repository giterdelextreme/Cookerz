import Foundation
import Testing
@testable import CookerzCore

@Suite("Ingredient mentions")
struct IngredientMentionsTests {

    /// Pasta: spaghetti, olive oil, butter, garlic cloves. Sauce: butter, crème, tomatoes, oil.
    static let groups = [
        IngredientGroup(name: "Pasta", ingredients: [
            Ingredient(quantity: 200, unit: "g", name: "spaghetti"),
            Ingredient(quantity: 1, unit: "tbsp", name: "olive oil"),
            Ingredient(quantity: 20, unit: "g", name: "butter"),
            Ingredient(quantity: 2, name: "garlic cloves"),
        ]),
        IngredientGroup(name: "Sauce", ingredients: [
            Ingredient(quantity: 30, unit: "g", name: "Butter"),
            Ingredient(quantity: 2, unit: "dl", name: "crème"),
            Ingredient(quantity: 4, name: "tomato"),
            Ingredient(quantity: 1, unit: "tsp", name: "oil"),
        ]),
    ]

    static let spaghetti = IngredientRef(group: 0, index: 0)
    static let oliveOil = IngredientRef(group: 0, index: 1)
    static let pastaButter = IngredientRef(group: 0, index: 2)
    static let garlic = IngredientRef(group: 0, index: 3)
    static let sauceButter = IngredientRef(group: 1, index: 0)
    static let creme = IngredientRef(group: 1, index: 1)
    static let tomato = IngredientRef(group: 1, index: 2)
    static let oil = IngredientRef(group: 1, index: 3)

    private func segments(_ step: String) -> [StepSegment] {
        IngredientMentions.segments(in: step, groups: Self.groups)
    }

    // MARK: Markup

    @Test func singleWordMarkup() {
        #expect(segments("Cook the @spaghetti.") == [
            .text("Cook the "), .mention(text: "spaghetti", refs: [Self.spaghetti]), .text("."),
        ])
    }

    @Test func bracedMarkupWithSpaces() {
        #expect(segments("Heat @{olive oil}") == [
            .text("Heat "), .mention(text: "olive oil", refs: [Self.oliveOil]),
        ])
    }

    @Test func groupQualifiedMarkup() {
        #expect(segments("Melt @{Sauce/butter}") == [
            .text("Melt "), .mention(text: "butter", refs: [Self.sauceButter]),
        ])
        // Group names are case- and accent-insensitive too.
        #expect(segments("@{sauce/BUTTER}") == [.mention(text: "BUTTER", refs: [Self.sauceButter])])
    }

    @Test func unqualifiedDuplicateNameGivesEveryGroup() {
        #expect(segments("@butter") == [.mention(text: "butter", refs: [Self.pastaButter, Self.sauceButter])])
    }

    @Test func markupMatchesPluralsAndWholeWordsOfLongerNames() {
        #expect(segments("@tomatoes") == [.mention(text: "tomatoes", refs: [Self.tomato])])
        #expect(segments("@garlic") == [.mention(text: "garlic", refs: [Self.garlic])])
    }

    @Test func markupPrefersExactNameOverPartialWord() {
        // "oil" is an ingredient of its own; it must not also link "olive oil".
        #expect(segments("@oil") == [.mention(text: "oil", refs: [Self.oil])])
    }

    @Test func unmatchedMarkupBecomesPlainText() {
        #expect(segments("Add @saffron and @{fresh basil}.") == [.text("Add saffron and fresh basil.")])
        #expect(segments("@{Sauce/saffron}") == [.text("saffron")])
    }

    @Test func unknownGroupFallsBackToNameInEveryGroup() {
        // E.g. the group was renamed after the step was written.
        #expect(segments("@{Gravy/butter}") == [.mention(text: "butter", refs: [Self.pastaButter, Self.sauceButter])])
    }

    @Test func emailsDoubleAtAndBareAtAreNotMarkup() {
        #expect(segments("Mail chef@example.ch") == [.text("Mail chef@example.ch")])
        #expect(segments("Write @@spaghetti") == [.text("Write @"), .mention(text: "spaghetti", refs: [Self.spaghetti])])
        #expect(segments("Serve @ 60 °C, @ {x") == [.text("Serve @ 60 °C, @ {x")])
    }

    @Test func trailingHyphenIsNotPartOfTheName() {
        #expect(segments("@spaghetti-") == [.mention(text: "spaghetti", refs: [Self.spaghetti]), .text("-")])
    }

    // MARK: Automatic matching

    @Test func automaticMatchIgnoresCaseAccentsAndPlurals() {
        #expect(segments("Stir the Creme into the TOMATOES") == [
            .text("Stir the "), .mention(text: "Creme", refs: [Self.creme]),
            .text(" into the "), .mention(text: "TOMATOES", refs: [Self.tomato]),
        ])
    }

    @Test func automaticMatchPrefersLongestName() {
        #expect(segments("Drizzle olive oil, then oil") == [
            .text("Drizzle "), .mention(text: "olive oil", refs: [Self.oliveOil]),
            .text(", then "), .mention(text: "oil", refs: [Self.oil]),
        ])
    }

    @Test func automaticMatchNeedsWholeWords() {
        #expect(segments("Boil the water") == [.text("Boil the water")])
        #expect(segments("Add buttermilk") == [.text("Add buttermilk")])
    }

    @Test func automaticMatchRunsAroundMarkupButNotInsideIt() {
        #expect(segments("Mix @{Sauce/butter} with spaghetti") == [
            .text("Mix "), .mention(text: "butter", refs: [Self.sauceButter]),
            .text(" with "), .mention(text: "spaghetti", refs: [Self.spaghetti]),
        ])
    }

    @Test func automaticDuplicateNameGivesEveryGroup() {
        #expect(segments("Melt the butter") == [
            .text("Melt the "), .mention(text: "butter", refs: [Self.pastaButter, Self.sauceButter]),
        ])
    }

    // MARK: Usages, markup generation, plain text

    @Test func usagesListStepsInOrderOnce() {
        let recipe = Recipe(
            title: "Pasta",
            ingredientGroups: Self.groups,
            steps: ["Cook spaghetti in water, drain the spaghetti.", "Melt @{Sauce/butter}.", "Toss spaghetti with butter."]
        )
        let usages = IngredientMentions.usages(in: recipe)
        #expect(usages[Self.spaghetti] == [0, 2])
        #expect(usages[Self.sauceButter] == [1, 2])
        #expect(usages[Self.pastaButter] == [2])
        #expect(usages[Self.creme] == nil)
    }

    @Test func markupForInsertion() {
        #expect(IngredientMentions.markup(for: Self.spaghetti, in: Self.groups) == "@{spaghetti}")
        #expect(IngredientMentions.markup(for: Self.oliveOil, in: Self.groups) == "@{olive oil}")
        #expect(IngredientMentions.markup(for: Self.sauceButter, in: Self.groups) == "@{Sauce/Butter}")
        #expect(IngredientMentions.markup(for: IngredientRef(group: 5, index: 0), in: Self.groups) == "")
    }

    @Test func generatedMarkupResolvesBackToItsIngredient() {
        for (g, group) in Self.groups.enumerated() {
            for i in group.ingredients.indices {
                let ref = IngredientRef(group: g, index: i)
                let markup = IngredientMentions.markup(for: ref, in: Self.groups)
                guard case let .mention(_, refs)? = segments(markup).first else {
                    Issue.record("\(markup) did not resolve")
                    continue
                }
                #expect(refs == [ref], "\(markup)")
            }
        }
    }

    @Test func plainTextRemovesMarkup() {
        #expect(IngredientMentions.plainText("Heat @{olive oil}, add @{Sauce/butter} and @salt; mail a@b.ch @@") ==
                "Heat olive oil, add butter and salt; mail a@b.ch @")
    }
    // MARK: Timers

    @Test func automaticDurationsBecomeTimers() {
        #expect(segments("Cook the spaghetti for 10 minutes, then add butter.") == [
            .text("Cook the "), .mention(text: "spaghetti", refs: [Self.spaghetti]),
            .text(" for "), .timer(text: "10 minutes", duration: StepDuration(seconds: 600)),
            .text(", then add "), .mention(text: "butter", refs: [Self.pastaButter, Self.sauceButter]), .text("."),
        ])
    }

    @Test func timerMarkup() {
        #expect(segments("Simmer for ~{3 minutes}.") == [
            .text("Simmer for "), .timer(text: "3 minutes", duration: StepDuration(seconds: 180)), .text("."),
        ])
        #expect(segments("Cook ~{6 to 7 minutes} per side") == [
            .text("Cook "), .timer(text: "6 to 7 minutes", duration: StepDuration(seconds: 360, upperSeconds: 420)),
            .text(" per side"),
        ])
    }

    @Test func timerMarkupThatIsNotADurationIsPlainText() {
        #expect(segments("Wait ~{until golden}.") == [.text("Wait until golden.")])
    }

    @Test func doubleTildeIsALiteralTilde() {
        #expect(segments("About ~~ half, ~ more") == [.text("About ~ half, ~ more")])
    }

    @Test func twoTimersInOneStep() {
        let durations = IngredientMentions.durations(in: "Brown ~{2 minutes}, then simmer for 1 h 30.")
        #expect(durations.map(\.text) == ["2 minutes", "1 h 30"])
        #expect(durations.map(\.duration.seconds) == [120, 5400])
    }

    @Test func plainTextRemovesTimerMarkup() {
        #expect(IngredientMentions.plainText("Simmer ~{3 minutes} ~~") == "Simmer 3 minutes ~")
    }
}
