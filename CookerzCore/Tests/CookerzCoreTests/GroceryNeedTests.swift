import Foundation
import Testing
@testable import CookerzCore

@Suite("GroceryNeed")
struct GroceryNeedTests {
    let cake = UUID()
    let soup = UUID()
    let en = Locale(identifier: "en_US")

    private func pantry(_ name: String, _ batches: PantryBatch...) -> Pantry {
        Pantry(products: [PantryProduct(name: name, batches: batches)])
    }

    private func toBuy(_ item: GroceryItem, _ pantry: Pantry) -> String? {
        item.amountToBuy(item.need(given: pantry, locale: en), locale: en)
    }

    @Test func oneOnionAtHomeCoversOne() {
        var list = GroceryList()
        list.add([Ingredient(quantity: 1, name: "onion")], fromRecipe: cake, title: "Cake")
        let need = list.items[0].need(given: pantry("onions", PantryBatch(quantity: 1)), locale: en)
        #expect(need.isCovered)
        #expect(need.have == "1")
    }

    @Test func twoRecipesShareThePantry() {
        var list = GroceryList()
        list.add([Ingredient(quantity: 1, name: "onion")], fromRecipe: cake, title: "Cake")
        list.add([Ingredient(quantity: 1, name: "onion")], fromRecipe: soup, title: "Soup")
        let home = pantry("onion", PantryBatch(quantity: 1))
        #expect(list.items.count == 1)
        #expect(toBuy(list.items[0], home) == "1")
        #expect(list.toBuyCount(given: home) == 1)

        // Removing one recipe: the pantry now covers what's left.
        list.removeItems(fromRecipe: soup)
        #expect(list.items[0].need(given: home).isCovered)
        #expect(list.toBuyCount(given: home) == 0)
    }

    @Test func subtractsAcrossMetricUnits() {
        var list = GroceryList()
        list.add([Ingredient(quantity: 500, unit: "g", name: "flour")], fromRecipe: cake, title: "Cake")
        let need = list.items[0].need(given: pantry("flour", PantryBatch(quantity: 0.2, unit: "kg")), locale: en)
        guard case .partly = need else { Issue.record("expected partly, got \(need)"); return }
        #expect(list.items[0].amountToBuy(need, locale: en) == "300 g")
    }

    @Test func incomparableUnitsAskToCheck() {
        var list = GroceryList()
        list.add([Ingredient(quantity: 2, unit: "cup", name: "flour")], fromRecipe: cake, title: "Cake")
        let home = pantry("flour", PantryBatch(quantity: 1, unit: "kg"))
        #expect(list.items[0].need(given: home, locale: en) == .checkAmount(have: "1 kg"))
        #expect(toBuy(list.items[0], home) == "2 cup")
    }

    @Test func unquantifiedInStockIsCovered() {
        var list = GroceryList()
        list.add([Ingredient(name: "salt")], fromRecipe: cake, title: "Cake")
        #expect(list.items[0].need(given: pantry("salt", PantryBatch())).isCovered)
    }

    @Test func outOfStockOrMissingIsNotInPantry() {
        var list = GroceryList()
        list.add([Ingredient(quantity: 1, name: "onion")], fromRecipe: cake, title: "Cake")
        #expect(list.items[0].need(given: pantry("onion")) == .notInPantry)
        #expect(list.items[0].need(given: pantry("onion", PantryBatch(quantity: 0))) == .notInPantry)
        #expect(list.items[0].need(given: Pantry()) == .notInPantry)
    }

    @Test func manualLinesAreNeverReduced() {
        var list = GroceryList()
        list.addManual("onion")
        #expect(list.items[0].need(given: pantry("onion", PantryBatch(quantity: 5))) == .notInPantry)
    }

    @Test func checkedLinesKeepTheReducedAmount() {
        var list = GroceryList()
        list.add([Ingredient(quantity: 2, name: "onion")], fromRecipe: cake, title: "Cake")
        list.toggle(list.items[0].id)
        let home = pantry("onion", PantryBatch(quantity: 1))
        #expect(toBuy(list.items[0], home) == "1")
        #expect(list.toBuyCount(given: home) == 0) // checked lines aren't counted
    }

    @Test func piecesRoundUp() {
        var list = GroceryList()
        list.add([Ingredient(quantity: 1.5, name: "onion")], fromRecipe: cake, title: "Cake")
        #expect(toBuy(list.items[0], pantry("onion", PantryBatch(quantity: 1))) == "1")
    }

    @Test func mixedUnitsOnlyReduceTheComparablePart() {
        var list = GroceryList()
        list.add([Ingredient(quantity: 100, unit: "g", name: "butter")], fromRecipe: cake, title: "Cake")
        list.add([Ingredient(quantity: 2, unit: "tbsp", name: "butter")], fromRecipe: soup, title: "Soup")
        let need = list.items[0].need(given: pantry("butter", PantryBatch(quantity: 150, unit: "g")), locale: en)
        guard case .partly = need else { Issue.record("expected partly, got \(need)"); return }
        #expect(list.items[0].amountToBuy(need, locale: en) == "2 tbsp")
    }
}
