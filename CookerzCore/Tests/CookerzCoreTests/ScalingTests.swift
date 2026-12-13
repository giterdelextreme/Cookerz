import Foundation
import Testing
@testable import CookerzCore

@Suite("Ingredient scaling")
struct ScalingTests {

    private func scaled(_ quantity: Double, _ unit: String?, by factor: Double) -> (Double?, String?) {
        let result = IngredientScaler.scale(Ingredient(quantity: quantity, unit: unit, name: "x"), by: factor)
        return (result.quantity, result.unit)
    }

    // MARK: Unit recognition

    @Test(arguments: [
        ("tsp", KitchenUnit.tsp), ("Teaspoons", .tsp), ("c. à c.", .tsp), ("c.à.c", .tsp),
        ("cuillère à café", .tsp), ("Cuillères à café", .tsp),
        ("tbsp.", .tbsp), ("tablespoon", .tbsp), ("c. à s.", .tbsp), ("cuillère à soupe", .tbsp),
        ("g", .g), ("grammes", .g), ("Kg", .kg), ("kilo", .kg),
        ("ml", .ml), ("cl", .cl), ("dl", .dl), ("L", .l), ("litres", .l),
    ])
    func recognisesUnits(text: String, expected: KitchenUnit) {
        #expect(KitchenUnit(recognizing: text) == expected)
    }

    @Test(arguments: ["cup", "cups", "tasse", "pinch", "piece", "oz", "lb", ""])
    func doesNotRecogniseOtherUnits(text: String) {
        #expect(KitchenUnit(recognizing: text) == nil)
    }

    // MARK: Factor 1 = as entered

    @Test func factorOneKeepsIngredientAsEntered() {
        let original = Ingredient(quantity: 5, unit: "ml", name: "vanilla")
        #expect(IngredientScaler.scale(original, by: 1) == original)
    }

    @Test func unquantifiedIngredientIsUnchanged() {
        let salt = Ingredient(name: "salt")
        #expect(IngredientScaler.scale(salt, by: 3) == salt)
    }

    // MARK: Spoons stay spoons

    @Test func spoons() {
        #expect(scaled(4, "tbsp", by: 0.5) == (2, "tbsp"))
        #expect(scaled(1, "tbsp", by: 0.5) == (1.5, "tsp"))
        #expect(scaled(1, "tbsp", by: 1.0 / 3.0) == (1, "tsp"))
        #expect(scaled(3, "tsp", by: 2) == (2, "tbsp"))
        #expect(scaled(1, "tsp", by: 2) == (2, "tsp"))
        #expect(scaled(2, "c. à s.", by: 0.25) == (1.5, "tsp"))
        // Rounds to 3 tsp → shown as 1 tbsp.
        #expect(scaled(1, "tsp", by: 2.9) == (1, "tbsp"))
        // 4 × 2 = 8 tbsp is still spoons, 12 tbsp is 180 ml → 1.8 dl.
        #expect(scaled(4, "tbsp", by: 2) == (8, "tbsp"))
        #expect(scaled(6, "tbsp", by: 2) == (1.8, "dl"))
        #expect(scaled(10, "tbsp", by: 8) == (1.2, "l"))
    }

    @Test func tinyAmountsHaveAQuarterTeaspoonMinimum() {
        #expect(scaled(1, "tsp", by: 0.1) == (0.25, "tsp"))
    }

    // MARK: Metric volume stays metric

    @Test func metricVolume() {
        // Tiny metric amounts become spoons.
        #expect(scaled(10, "ml", by: 0.5) == (1, "tsp"))
        #expect(scaled(15, "ml", by: 2) == (2, "tbsp"))
        // 45 ml – 1 l keeps the original unit.
        #expect(scaled(200, "ml", by: 1.5) == (300, "ml"))
        #expect(scaled(203, "ml", by: 1.1) == (225, "ml"))
        #expect(scaled(5, "cl", by: 1.5) == (7.5, "cl"))
        #expect(scaled(2, "dl", by: 1.5) == (3, "dl"))
        #expect(scaled(0.5, "l", by: 0.5) == (250, "ml"))
        // From 1 l → litres.
        #expect(scaled(500, "ml", by: 3) == (1.5, "l"))
        #expect(scaled(4, "dl", by: 3) == (1.2, "l"))
    }

    // MARK: Mass

    @Test func mass() {
        #expect(scaled(600, "g", by: 2) == (1.2, "kg"))
        #expect(scaled(0.5, "kg", by: 0.5) == (250, "g"))
        #expect(scaled(250, "g", by: 1.5) == (375, "g"))
        #expect(scaled(100, "g", by: 1.0 / 3.0) == (35, "g"))
        #expect(scaled(3, "g", by: 1.5) == (4.5, "g"))
        #expect(scaled(1, "g", by: 0.1) == (0.5, "g"))
        #expect(scaled(998, "g", by: 1.004) == (1, "kg"))
        #expect(scaled(1, "kg", by: 2) == (2, "kg"))
    }

    // MARK: Unknown units

    @Test func unknownUnitsAreMultipliedOnly() {
        #expect(scaled(1, "cup", by: 2) == (2, "cup"))
        #expect(scaled(3, nil, by: 0.5) == (1.5, nil))
        #expect(scaled(2, "tasse", by: 1.0 / 3.0) == (0.67, "tasse"))
    }

    // MARK: Recipe scaling

    @Test func recipeScaledToServings() {
        let recipe = RecipeModelTests.sample() // serves 2: 200 g spaghetti, 1.5 tbsp oil, salt
        let scaled = recipe.scaled(toServings: 6)
        #expect(scaled.servings == 6)
        #expect(scaled.ingredients[0] == Ingredient(quantity: 600, unit: "g", name: "spaghetti"))
        #expect(scaled.ingredients[1] == Ingredient(quantity: 4.5, unit: "tbsp", name: "olive oil", note: "extra virgin"))
        #expect(scaled.ingredients[2] == Ingredient(name: "salt"))
        #expect(scaled.id == recipe.id)
    }

    @Test func recipeScalingCoversEveryGroup() {
        var recipe = RecipeModelTests.sample()
        recipe.ingredientGroups.append(IngredientGroup(name: "Sauce", ingredients: [Ingredient(quantity: 100, unit: "g", name: "butter")]))
        let scaled = recipe.scaled(toServings: 4)
        #expect(scaled.ingredientGroups.map(\.name) == ["", "Sauce"])
        #expect(scaled.ingredientGroups[0].ingredients[0] == Ingredient(quantity: 400, unit: "g", name: "spaghetti"))
        #expect(scaled.ingredientGroups[1].ingredients[0] == Ingredient(quantity: 200, unit: "g", name: "butter"))
    }

    @Test func recipeWithoutServingsCannotScale() {
        var recipe = RecipeModelTests.sample()
        recipe.servings = nil
        #expect(recipe.scaled(toServings: 4) == recipe)
        let original = RecipeModelTests.sample()
        #expect(original.scaled(toServings: 2) == original)
    }
}

@Suite("Quantity formatting")
struct QuantityFormatterTests {
    let locale = Locale(identifier: "en_US")

    @Test func fractionsForSpoonsAndPieces() {
        #expect(QuantityFormatter.string(for: 1.5, unit: "tsp", locale: locale) == "1½")
        #expect(QuantityFormatter.string(for: 0.25, unit: "tsp", locale: locale) == "¼")
        #expect(QuantityFormatter.string(for: 0.67, unit: nil, locale: locale) == "⅔")
        #expect(QuantityFormatter.string(for: 3, unit: nil, locale: locale) == "3")
        #expect(QuantityFormatter.string(for: 0.5, unit: "cup", locale: locale) == "½")
    }

    @Test func decimalsForMetric() {
        #expect(QuantityFormatter.string(for: 1.2, unit: "kg", locale: locale) == "1.2")
        #expect(QuantityFormatter.string(for: 0.5, unit: "l", locale: locale) == "0.5")
        #expect(QuantityFormatter.string(for: 1.2, unit: "kg", locale: Locale(identifier: "fr_FR")) == "1,2")
    }

    @Test func nonFractionValuesFallBackToDecimals() {
        #expect(QuantityFormatter.string(for: 1.1, unit: nil, locale: locale) == "1.1")
    }

    @Test func fullLine() {
        let line = QuantityFormatter.line(
            for: Ingredient(quantity: 1.5, unit: "tbsp", name: "olive oil", note: "extra virgin"),
            locale: locale
        )
        #expect(line == "1½ tbsp olive oil (extra virgin)")
        #expect(QuantityFormatter.line(for: Ingredient(name: "salt"), locale: locale) == "salt")
        #expect(QuantityFormatter.line(for: Ingredient(quantity: 3, name: "eggs"), locale: locale) == "3 eggs")
    }
}
