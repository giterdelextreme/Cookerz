import Foundation
import Testing
@testable import CookerzCore

@Suite("RecipeOrder")
struct RecipeOrderTests {
    private let a = UUID(), b = UUID(), c = UUID(), d = UUID()

    private func rows(_ ids: [UUID]) -> [RecipeSummary] {
        ids.map { RecipeSummary(id: $0, title: $0.uuidString, totalMinutes: nil, updatedAt: .now) }
    }

    private func ids(_ rows: [RecipeSummary]) -> [UUID] { rows.map(\.id) }

    @Test func emptyOrderKeepsGivenOrder() {
        let arranged = RecipeOrder().arrange(rows([a, b, c]))
        #expect(arranged.pinned.isEmpty)
        #expect(ids(arranged.others) == [a, b, c])
    }

    @Test func pinnedFirstThenUnplacedThenPlaced() {
        let order = RecipeOrder(pinned: [c], order: [b, a])
        let arranged = order.arrange(rows([a, b, c, d]))
        #expect(ids(arranged.pinned) == [c])
        // d was never placed (new) → on top of the others.
        #expect(ids(arranged.others) == [d, b, a])
    }

    @Test func missingRecipesAreSkipped() {
        let order = RecipeOrder(pinned: [d, c], order: [b, a])
        let arranged = order.arrange(rows([a, c]))
        #expect(ids(arranged.pinned) == [c])
        #expect(ids(arranged.others) == [a])
    }

    @Test func searchKeepsRelevanceWithPinnedFirst() {
        let order = RecipeOrder(pinned: [c], order: [a, b, c])
        let split = order.pinnedFirst(rows([b, c, a]))
        #expect(ids(split.pinned) == [c])
        #expect(ids(split.others) == [b, a])
    }

    @Test func pinAndUnpin() {
        var order = RecipeOrder(pinned: [a], order: [b, c])
        order.setPinned(true, c)
        #expect(order.pinned == [c, a])
        #expect(order.order == [b])
        order.setPinned(false, a)
        #expect(order.pinned == [c])
        #expect(order.order == [a, b])
    }

    @Test func moveOthersPlacesEveryShownRecipe() {
        var order = RecipeOrder()
        // Drag the last row to the top.
        order.moveOthers([a, b, c], fromOffsets: [2], toOffset: 0)
        #expect(order.order == [c, a, b])
        #expect(ids(order.arrange(rows([a, b, c, d])).others) == [d, c, a, b])
    }

    @Test func movePinnedKeepsHiddenPinsAtTheEnd() {
        var order = RecipeOrder(pinned: [a, b, d])
        order.movePinned([a, b], fromOffsets: [0], toOffset: 2)
        #expect(order.pinned == [b, a, d])
    }

    @Test func placeNewPutsRecipeOnTop() {
        var order = RecipeOrder(pinned: [a])
        order.placeNew(d, shownOthers: [b, c, d])
        #expect(order.order == [d, b, c])
        order.placeNew(a, shownOthers: [d, b, c])
        #expect(order.pinned == [a])
        #expect(order.order == [d, b, c])
    }

    @Test func removeForgetsRecipe() {
        var order = RecipeOrder(pinned: [a], order: [b, c])
        order.remove(a)
        order.remove(c)
        #expect(order == RecipeOrder(pinned: [], order: [b]))
    }

    /// Same semantics as SwiftUI's `move(fromOffsets:toOffset:)`.
    @Test(arguments: [
        ([0], 2, [1, 0, 2, 3]),
        ([0], 4, [1, 2, 3, 0]),
        ([3], 0, [3, 0, 1, 2]),
        ([1, 2], 4, [0, 3, 1, 2]),
        ([0, 3], 2, [1, 0, 3, 2]),
        ([2], 2, [0, 1, 2, 3]),
    ])
    func moveElementsMatchesListSemantics(source: [Int], destination: Int, expected: [Int]) {
        var array = [0, 1, 2, 3]
        array.moveElements(fromOffsets: IndexSet(source), toOffset: destination)
        #expect(array == expected)
    }

    @Test func storeRoundTripAndMissingFile() async throws {
        let temp = try TemporaryDirectory()
        let store = RecipeOrderStore(root: temp.url)
        #expect(try await store.load() == RecipeOrder())
        let order = RecipeOrder(pinned: [a], order: [c, b])
        try await store.save(order)
        #expect(try await RecipeOrderStore(root: temp.url).load() == order)
    }

    @Test func mergeCopiesArrangement() async throws {
        let source = try TemporaryDirectory()
        let destination = try TemporaryDirectory()
        let order = RecipeOrder(pinned: [b], order: [a])
        try await RecipeOrderStore(root: source.url).save(order)
        _ = try LibraryMerge.merge(from: source.url, into: destination.url)
        #expect(try await RecipeOrderStore(root: destination.url).load() == order)
    }
}
