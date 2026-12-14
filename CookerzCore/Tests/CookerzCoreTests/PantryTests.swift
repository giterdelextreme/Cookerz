import Foundation
import Testing
@testable import CookerzCore

@Suite("Pantry")
struct PantryTests {
    private let en = Locale(identifier: "en_US")

    private func day(_ string: String) -> PantryDay {
        PantryDay(string: string)!
    }

    // MARK: PantryDay

    @Test func dayRoundTripsThroughString() {
        #expect(day("2026-03-07").string == "2026-03-07")
        #expect(PantryDay(string: "2026-13-01") == nil)
        #expect(PantryDay(string: "nope") == nil)
    }

    @Test func dayArithmeticCrossesMonthsAndYears() {
        #expect(day("2026-12-30").adding(days: 3) == day("2027-01-02"))
        #expect(day("2027-01-02").days(since: day("2026-12-30")) == 3)
        #expect(day("2026-12-30").days(since: day("2027-01-02")) == -3)
    }

    @Test(arguments: [
        ("2026-12-13", PantryExpiryStatus.expired),
        ("2026-12-14", .expiringSoon),
        ("2026-12-16", .expiringSoon),
        ("2026-12-17", .fresh),
    ])
    func expiryStatus(_ expires: String, _ expected: PantryExpiryStatus) {
        #expect(day(expires).status(today: day("2026-12-14"), warningDays: 2) == expected)
    }

    // MARK: Totals and stock

    @Test func totalsSumBatchesPerUnitFamily() {
        let product = PantryProduct(name: "flour", batches: [
            PantryBatch(quantity: 1, unit: "kg"),
            PantryBatch(quantity: 200, unit: "g"),
            PantryBatch(quantity: 1, unit: "bag"),
        ])
        #expect(product.amount(locale: en) == "1.2 kg + 1 bag")
        #expect(product.available(in: "g") == 1200)
        #expect(product.available(in: "ml") == nil)
    }

    @Test func lowStock() {
        var product = PantryProduct(name: "rice", lowStockQuantity: 500, lowStockUnit: "g",
                                    batches: [PantryBatch(quantity: 0.4, unit: "kg")])
        #expect(product.isLowStock)
        product.batches.append(PantryBatch(quantity: 100, unit: "g"))
        #expect(!product.isLowStock) // exactly at the threshold
        product.batches = []
        #expect(product.isLowStock) // out of stock
        product.batches = [PantryBatch(quantity: 1, unit: "bag")]
        #expect(!product.isLowStock) // can't compare bags with grams
        product.lowStockQuantity = nil
        product.batches = []
        #expect(!product.isLowStock)
    }

    @Test func matchingIgnoresCaseAccentsAndPlurals() {
        let pantry = Pantry(products: [PantryProduct(name: "Tomatoes", batches: [PantryBatch(quantity: 3)]),
                                       PantryProduct(name: "crème", batches: [PantryBatch(quantity: 2, unit: "dl")])])
        #expect(pantry.product(matching: "tomato")?.name == "Tomatoes")
        #expect(pantry.product(matching: "Creme")?.name == "crème")
        #expect(pantry.product(matching: "sugar") == nil)
    }

    @Test func stockForIngredient() {
        let pantry = Pantry(products: [
            PantryProduct(name: "milk", batches: [PantryBatch(quantity: 1, unit: "l")]),
            PantryProduct(name: "salt", batches: [PantryBatch()]),
            PantryProduct(name: "eggs"),
        ])
        #expect(pantry.stock(for: Ingredient(quantity: 5, unit: "dl", name: "milk")) == .enough)
        #expect(pantry.stock(for: Ingredient(quantity: 2, unit: "l", name: "milk")) == .notEnough)
        #expect(pantry.stock(for: Ingredient(quantity: 2, unit: "cup", name: "milk")) == .unknown)
        #expect(pantry.stock(for: Ingredient(name: "salt")) == .unknown)
        #expect(pantry.stock(for: Ingredient(quantity: 2, name: "egg")) == nil) // out of stock
    }

    // MARK: Cooking

    @Test func deductionTakesEarliestExpiryFirst() throws {
        let later = PantryBatch(quantity: 500, unit: "g", expiresOn: day("2027-06-01"), addedAt: Date(timeIntervalSince1970: 0))
        let sooner = PantryBatch(quantity: 0.3, unit: "kg", expiresOn: day("2027-01-01"), addedAt: Date(timeIntervalSince1970: 10))
        var pantry = Pantry(products: [PantryProduct(name: "flour", batches: [later, sooner])])
        let plan = pantry.deductionPlan(for: [Ingredient(quantity: 400, unit: "g", name: "Flour"),
                                              Ingredient(quantity: 1, name: "lemon")])
        #expect(plan.count == 1)
        let changed = pantry.apply(plan)
        #expect(changed.count == 1)
        let batches = try #require(pantry.products.first?.batches)
        #expect(batches.count == 1) // the 300 g batch is used up
        #expect(batches[0].id == later.id)
        #expect(batches[0].quantity == 400)
    }

    @Test func deductionConvertsSpoonsToMilliliters() {
        var pantry = Pantry(products: [PantryProduct(name: "oil", batches: [PantryBatch(quantity: 1, unit: "dl")])])
        pantry.apply(pantry.deductionPlan(for: [Ingredient(quantity: 2, unit: "tbsp", name: "oil")]))
        #expect(pantry.products[0].batches[0].quantity == 0.7)
    }

    @Test func openedBatchIsUsedFirstOnTies() {
        let sealed = PantryBatch(quantity: 1, unit: "jar", addedAt: Date(timeIntervalSince1970: 0))
        let opened = PantryBatch(quantity: 1, unit: "jar", openedOn: day("2026-12-01"), addedAt: Date(timeIntervalSince1970: 10))
        var pantry = Pantry(products: [PantryProduct(name: "jam", batches: [sealed, opened])])
        pantry.apply(pantry.deductionPlan(for: [Ingredient(quantity: 0.5, unit: "jar", name: "jam")]))
        #expect(pantry.products[0].batches.first { $0.id == opened.id }?.quantity == 0.5)
        #expect(pantry.products[0].batches.first { $0.id == sealed.id }?.quantity == 1)
    }

    @Test func incompatibleDeductionChangesNothing() {
        var pantry = Pantry(products: [PantryProduct(name: "butter", batches: [PantryBatch(quantity: 250, unit: "g")])])
        let changed = pantry.apply(pantry.deductionPlan(for: [Ingredient(quantity: 2, unit: "tbsp", name: "butter")]))
        #expect(changed.isEmpty)
        #expect(pantry.products[0].batches[0].quantity == 250)
    }

    @Test func takingMoreThanAvailableEmptiesTheProduct() {
        var pantry = Pantry(products: [PantryProduct(name: "eggs", batches: [PantryBatch(quantity: 2), PantryBatch(quantity: 1)])])
        pantry.apply(pantry.deductionPlan(for: [Ingredient(quantity: 6, name: "egg")]))
        #expect(pantry.products.count == 1)
        #expect(pantry.products[0].batches.isEmpty)
        #expect(!pantry.products[0].hasStock)
    }

    @Test func urgentAmountCountsOnlyTheMostUrgentPacks() {
        let today = day("2026-12-14")
        var product = PantryProduct(name: "milk", batches: [
            PantryBatch(quantity: 1, unit: "l", expiresOn: day("2027-01-10")),
            PantryBatch(quantity: 5, unit: "dl", expiresOn: day("2026-12-15")),
            PantryBatch(quantity: 2, unit: "dl", expiresOn: day("2026-12-16")),
        ])
        #expect(product.urgentAmount(today: today, warningDays: 2, locale: en) == "7 dl")
        product.batches.append(PantryBatch(quantity: 1, unit: "dl", expiresOn: day("2026-12-10")))
        #expect(product.urgentAmount(today: today, warningDays: 2, locale: en) == "1 dl") // expired first
        #expect(PantryProduct(name: "rice", batches: [PantryBatch(quantity: 1, unit: "kg")])
            .urgentAmount(today: today, warningDays: 2) == nil)
    }

    // MARK: Restocking

    @Test func addBatchMergesIntoMatchingProductOrCreatesOne() {
        var pantry = Pantry(products: [PantryProduct(name: "Eggs")])
        let merged = pantry.addBatch(name: "egg", quantity: 6, unit: " ", expiresOn: day("2027-01-01"))
        #expect(merged?.name == "Eggs")
        #expect(pantry.products.count == 1)
        #expect(pantry.products[0].batches.first?.unit == nil)
        let created = pantry.addBatch(name: " Rice ", quantity: 1, unit: "kg")
        #expect(created?.name == "Rice")
        #expect(pantry.products.count == 2)
        #expect(pantry.addBatch(name: "  ", quantity: 1, unit: nil) == nil)
    }

    @Test func expiringAndLowStockLists() {
        let pantry = Pantry(products: [
            PantryProduct(name: "milk", batches: [PantryBatch(quantity: 1, unit: "l", expiresOn: day("2026-12-15"))]),
            PantryProduct(name: "rice", lowStockQuantity: 1, lowStockUnit: "kg", batches: [PantryBatch(quantity: 200, unit: "g")]),
        ])
        #expect(pantry.expiring(today: day("2026-12-14"), warningDays: 2).map(\.name) == ["milk"])
        #expect(pantry.lowStock.map(\.name) == ["rice"])
    }
}
