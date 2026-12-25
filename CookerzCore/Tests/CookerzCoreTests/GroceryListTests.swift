import Foundation
import Testing
@testable import CookerzCore

@Suite("GroceryList")
struct GroceryListTests {
    let cake = UUID()
    let bread = UUID()

    private func amount(_ item: GroceryItem) -> String? {
        item.amount(locale: Locale(identifier: "en_US"))
    }

    // MARK: Merging

    @Test(arguments: [("Flour", "flour"), ("egg", "eggs"), ("Eggs", "egg"), ("crème", "Creme"), ("tomato", "tomatoes")])
    func namesMerge(_ a: String, _ b: String) {
        var list = GroceryList()
        list.add([Ingredient(quantity: 1, name: a)], fromRecipe: cake, title: "Cake")
        list.add([Ingredient(quantity: 2, name: b)], fromRecipe: bread, title: "Bread")
        #expect(list.items.count == 1)
        #expect(list.items[0].name == a)
        #expect(amount(list.items[0]) == "3")
    }

    @Test func differentNamesStaySeparate() {
        var list = GroceryList()
        list.add([Ingredient(quantity: 1, unit: "g", name: "sugar"),
                  Ingredient(quantity: 1, unit: "g", name: "brown sugar")], fromRecipe: cake, title: "Cake")
        #expect(list.items.count == 2)
    }

    @Test(arguments: [
        (200.0, "g", 0.3, "kg", "500 g"),
        (600.0, "g", 600.0, "g", "1.2 kg"),
        (2.0, "tbsp", 30.0, "ml", "4 tbsp"),
        (1.0, "dl", 2.0, "dl", "3 dl"),
        (1.0, "cup", 1.0, "Cup", "2 cup"),
    ])
    func compatibleUnitsAddUp(_ q1: Double, _ u1: String, _ q2: Double, _ u2: String, _ expected: String) {
        var list = GroceryList()
        list.add([Ingredient(quantity: q1, unit: u1, name: "milk")], fromRecipe: cake, title: "Cake")
        list.add([Ingredient(quantity: q2, unit: u2, name: "milk")], fromRecipe: bread, title: "Bread")
        #expect(list.items.count == 1)
        #expect(amount(list.items[0]) == expected)
    }

    @Test func incompatibleUnitsShareOneLine() {
        var list = GroceryList()
        list.add([Ingredient(quantity: 100, unit: "g", name: "butter")], fromRecipe: cake, title: "Cake")
        list.add([Ingredient(quantity: 2, unit: "tbsp", name: "butter"),
                  Ingredient(quantity: 1, name: "butter"),
                  Ingredient(quantity: 50, unit: "g", name: "Butter")], fromRecipe: bread, title: "Bread")
        #expect(list.items.count == 1)
        #expect(amount(list.items[0]) == "150 g + 2 tbsp + 1")
    }

    @Test func sameIngredientTwiceInOneRecipeIsOneLine() {
        var list = GroceryList()
        // e.g. butter in the dish and in the sauce, salt with and without an amount.
        list.add([Ingredient(quantity: 50, unit: "g", name: "butter"),
                  Ingredient(name: "salt"),
                  Ingredient(quantity: 30, unit: "g", name: "butter"),
                  Ingredient(quantity: 1, unit: "pinch", name: "salt")], fromRecipe: cake, title: "Cake")
        #expect(list.items.map(\.name) == ["butter", "salt"])
        #expect(amount(list.items[0]) == "80 g")
        #expect(amount(list.items[1]) == "1 pinch")
        #expect(list.items[0].recipeTitles == ["Cake"])
    }

    @Test func singleContributionIsShownAsEntered() {
        var list = GroceryList()
        list.add([Ingredient(quantity: 1500, unit: "g", name: "flour", note: "sifted")], fromRecipe: cake, title: "Cake")
        #expect(amount(list.items[0]) == "1,500 g")
        #expect(list.items[0].totals.allSatisfy { $0.note == nil })
    }

    @Test func unquantifiedContributionsAreIgnoredInTheSum() {
        var list = GroceryList()
        list.add([Ingredient(name: "salt")], fromRecipe: cake, title: "Cake")
        #expect(amount(list.items[0]) == nil)
        list.add([Ingredient(name: "Salt")], fromRecipe: bread, title: "Bread")
        #expect(list.items.count == 1)
        #expect(amount(list.items[0]) == nil)
        #expect(list.items[0].recipeTitles == ["Cake", "Bread"])
    }

    @Test func checkedLineIsNeverMergedInto() {
        var list = GroceryList()
        list.add([Ingredient(quantity: 200, unit: "g", name: "flour")], fromRecipe: cake, title: "Cake")
        list.toggle(list.items[0].id)
        list.add([Ingredient(quantity: 300, unit: "g", name: "flour")], fromRecipe: bread, title: "Bread")
        #expect(list.items.count == 2)
        #expect(!list.items[1].isChecked)
        #expect(amount(list.items[1]) == "300 g")
    }

    @Test func addingTheSameRecipeAgainReplacesItsShare() {
        var list = GroceryList()
        list.add([Ingredient(quantity: 200, unit: "g", name: "flour"),
                  Ingredient(quantity: 2, name: "eggs")], fromRecipe: cake, title: "Cake")
        list.add([Ingredient(quantity: 100, unit: "g", name: "flour")], fromRecipe: bread, title: "Bread")
        // Same recipe at double servings: replaces, doesn't stack.
        list.add([Ingredient(quantity: 400, unit: "g", name: "flour"),
                  Ingredient(quantity: 4, name: "eggs")], fromRecipe: cake, title: "Cake")
        #expect(list.items.count == 2)
        #expect(amount(list.items[0]) == "500 g")
        #expect(list.items[0].recipeTitles == ["Bread", "Cake"])
        #expect(amount(list.items[1]) == "4")
    }

    @Test func checkedShareIsKeptWhenTheRecipeIsAddedAgain() {
        var list = GroceryList()
        list.add([Ingredient(quantity: 2, name: "eggs")], fromRecipe: cake, title: "Cake")
        list.toggle(list.items[0].id)
        #expect(!list.containsRecipe(cake))
        list.add([Ingredient(quantity: 2, name: "eggs")], fromRecipe: cake, title: "Cake")
        #expect(list.items.count == 2)
        #expect(list.containsRecipe(cake))
        #expect(!list.containsRecipe(bread))
    }

    @Test func blankNamesAreSkipped() {
        var list = GroceryList()
        let added = list.add([Ingredient(quantity: 1, name: "  "), Ingredient(name: "salt")], fromRecipe: cake, title: "Cake")
        #expect(added == 1)
        #expect(list.items.count == 1)
    }

    // MARK: Manual lines

    @Test func manualLinesWithoutAmountKeepTheText() {
        var list = GroceryList()
        let added = list.addManual("  Dish Soap ")
        let addedBlank = list.addManual("   ")
        #expect(added)
        #expect(!addedBlank)
        #expect(list.items.map(\.name) == ["Dish Soap"])
        #expect(list.items[0].isManual)
        #expect(list.items[0].recipeTitles.isEmpty)
        #expect(amount(list.items[0]) == nil)
    }

    @Test func manualLinesSplitOffTheAmount() {
        var list = GroceryList()
        list.addManual("2 onions")
        list.addManual("500 g flour")
        #expect(list.items.map(\.name) == ["onions", "flour"])
        #expect(amount(list.items[0]) == "2")
        #expect(amount(list.items[1]) == "500 g")
    }

    @Test func manualLinesMergeWithMatchingLines() {
        var list = GroceryList()
        list.add([Ingredient(quantity: 1, name: "onion")], fromRecipe: cake, title: "Cake")
        list.addManual("2 onions")
        list.addManual("flour")
        list.add([Ingredient(quantity: 200, unit: "g", name: "flour")], fromRecipe: bread, title: "Bread")
        list.addManual("flour")
        #expect(list.items.count == 2)
        #expect(list.items[0].name == "onion")
        #expect(amount(list.items[0]) == "3")
        #expect(amount(list.items[1]) == "200 g")
        #expect(!list.items[1].isManual)

        // Removing the recipe keeps what was typed by hand.
        list.removeItems(fromRecipe: cake)
        #expect(amount(list.items[0]) == "2")
        #expect(list.items[0].isManual)
    }

    @Test func manualLinesDontMergeIntoCheckedLines() {
        var list = GroceryList()
        list.addManual("2 lemons")
        list.toggle(list.items[0].id)
        list.addManual("1 lemon")
        #expect(list.items.count == 2)
    }

    @Test(arguments: [
        ("2 onions", "onion ×2"),
        ("3 tomatoes", "tomato ×3"),
        ("2 berries", "berry ×2"),
        ("3 eggs", "egg ×3"),
        ("1 lemon", "lemon ×1"),
        ("2 glass", "glass ×2"),
        ("500 g flour", "500 g flour"),
        ("dish soap", "dish soap"),
    ])
    func labels(_ typed: String, _ expected: String) {
        var list = GroceryList()
        list.addManual(typed)
        let item = list.items[0]
        #expect(item.label(.notInPantry, locale: Locale(identifier: "en_US")) == expected)
    }

    // MARK: Removing

    @Test func removingARecipeSubtractsOnlyItsShare() {
        var list = GroceryList()
        list.add([Ingredient(quantity: 200, unit: "g", name: "flour"),
                  Ingredient(quantity: 3, name: "eggs")], fromRecipe: cake, title: "Cake")
        list.add([Ingredient(quantity: 300, unit: "g", name: "flour")], fromRecipe: bread, title: "Bread")
        list.addManual("soap")
        #expect(list.sourceRecipes.map(\.title) == ["Cake", "Bread"])

        list.removeItems(fromRecipe: cake)
        #expect(list.items.map(\.name) == ["flour", "soap"])
        #expect(amount(list.items[0]) == "300 g")
        #expect(list.sourceRecipes.map(\.id) == [bread])
    }

    @Test func removeAndRemoveChecked() {
        var list = GroceryList()
        list.addManual("a")
        list.addManual("b")
        list.addManual("c")
        list.toggle(list.items[0].id)
        list.remove(list.items[1].id)
        #expect(list.items.map(\.name) == ["a", "c"])
        list.removeChecked()
        #expect(list.items.map(\.name) == ["c"])
        list.removeAll()
        #expect(list.items.isEmpty)
    }

    // MARK: Order

    @Test func checkedLinesGoLastInCheckOrder() {
        var list = GroceryList()
        for name in ["a", "b", "c", "d"] { list.addManual(name) }
        let start = Date(timeIntervalSince1970: 1000)
        list.toggle(list.items[2].id, now: start)
        list.toggle(list.items[0].id, now: start.addingTimeInterval(1))
        #expect(list.displayOrder.map(\.name) == ["b", "d", "c", "a"])
        #expect(list.uncheckedCount == 2)

        list.toggle(list.items[2].id)
        #expect(list.displayOrder.map(\.name) == ["b", "c", "d", "a"])
    }
}
