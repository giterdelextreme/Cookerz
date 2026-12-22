import Testing
@testable import CookerzCore

@Suite("Ingredient line parser")
struct IngredientLineParserTests {

    private func parse(_ line: String) -> Ingredient { IngredientLineParser.parse(line) }

    @Test func metricWithFrenchPreposition() {
        #expect(parse("200 g de farine") == Ingredient(quantity: 200, unit: "g", name: "farine"))
        #expect(parse("200g farine") == Ingredient(quantity: 200, unit: "g", name: "farine"))
        #expect(parse("1 l d'eau") == Ingredient(quantity: 1, unit: "l", name: "eau"))
        #expect(parse("1,5 dl de crème entière") == Ingredient(quantity: 1.5, unit: "dl", name: "crème entière"))
    }

    @Test func spoons() {
        #expect(parse("2 c. à soupe d'huile d'olive") == Ingredient(quantity: 2, unit: "tbsp", name: "huile d'olive"))
        #expect(parse("1 cuillère à café de sel") == Ingredient(quantity: 1, unit: "tsp", name: "sel"))
        #expect(parse("1 tbsp. olive oil") == Ingredient(quantity: 1, unit: "tbsp", name: "olive oil"))
        #expect(parse("½ teaspoon baking soda") == Ingredient(quantity: 0.5, unit: "tsp", name: "baking soda"))
    }

    @Test func fractions() {
        #expect(parse("1 1/2 cups flour") == Ingredient(quantity: 1.5, unit: "cup", name: "flour"))
        #expect(parse("1½ cups sugar") == Ingredient(quantity: 1.5, unit: "cup", name: "sugar"))
        #expect(parse("3/4 cup milk") == Ingredient(quantity: 0.75, unit: "cup", name: "milk"))
    }

    @Test func countableItemsAndNotes() {
        #expect(parse("3 eggs") == Ingredient(quantity: 3, name: "eggs"))
        #expect(parse("2 Onions, finely chopped") == Ingredient(quantity: 2, name: "onions", note: "finely chopped"))
        #expect(parse("100 g butter (at room temperature)")
                == Ingredient(quantity: 100, unit: "g", name: "butter", note: "at room temperature"))
        #expect(parse("2 gousses d'ail") == Ingredient(quantity: 2, unit: "clove", name: "ail"))
    }

    @Test func ranges() {
        #expect(parse("2-3 tomatoes") == Ingredient(quantity: 2, name: "tomatoes", note: "2–3"))
        #expect(parse("2 à 3 carottes") == Ingredient(quantity: 2, name: "carottes", note: "2–3"))
    }

    @Test func withoutQuantity() {
        #expect(parse("Salt and pepper") == Ingredient(name: "salt and pepper"))
        #expect(parse("pinch of salt") == Ingredient(unit: "pinch", name: "salt"))
        #expect(parse("Sel, poivre") == Ingredient(name: "sel", note: "poivre"))
    }
}
