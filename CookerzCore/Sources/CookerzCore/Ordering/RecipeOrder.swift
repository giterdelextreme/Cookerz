import Foundation

/// How the user arranged the recipe list: pinned recipes (in their order) on top, then the
/// others in a custom order.
///
/// Recipes this arrangement doesn't know yet (new, imported, or added on another device) come
/// first among the others, in the order they're given (alphabetical). So new recipes show up
/// at the top, and a library that was never rearranged stays alphabetical.
public struct RecipeOrder: Codable, Sendable, Equatable {
    /// Pinned recipes, top to bottom.
    public var pinned: [UUID]
    /// The other recipes, top to bottom, once they've been placed.
    public var order: [UUID]

    public init(pinned: [UUID] = [], order: [UUID] = []) {
        self.pinned = pinned
        self.order = order
    }

    public func isPinned(_ id: UUID) -> Bool {
        pinned.contains(id)
    }

    /// The full list as shown: pinned recipes, then unplaced ones (as given), then placed ones.
    public func arrange(_ rows: [RecipeSummary]) -> (pinned: [RecipeSummary], others: [RecipeSummary]) {
        let byID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let pinnedSet = Set(pinned)
        let placed = Set(order)
        let pinnedRows = pinned.compactMap { byID[$0] }
        let unplaced = rows.filter { !pinnedSet.contains($0.id) && !placed.contains($0.id) }
        let placedRows = order.compactMap { pinnedSet.contains($0) ? nil : byID[$0] }
        return (pinnedRows, unplaced + placedRows)
    }

    /// Search results: keeps their (relevance) order, matching pinned recipes first.
    public func pinnedFirst(_ rows: [RecipeSummary]) -> (pinned: [RecipeSummary], others: [RecipeSummary]) {
        let pinnedSet = Set(pinned)
        return (rows.filter { pinnedSet.contains($0.id) }, rows.filter { !pinnedSet.contains($0.id) })
    }

    /// Pins a recipe at the top of the pinned ones, or unpins it to the top of the placed others
    /// (follow with `placeNew` to put it above never-placed recipes too).
    public mutating func setPinned(_ isPinned: Bool, _ id: UUID) {
        pinned.removeAll { $0 == id }
        order.removeAll { $0 == id }
        if isPinned {
            pinned.insert(id, at: 0)
        } else {
            order.insert(id, at: 0)
        }
    }

    /// Applies a drag in the pinned section. `shown` is the section as displayed.
    public mutating func movePinned(_ shown: [UUID], fromOffsets source: IndexSet, toOffset destination: Int) {
        var moved = shown
        moved.moveElements(fromOffsets: source, toOffset: destination)
        // Pinned recipes that aren't shown (not downloaded yet) keep their place at the end.
        pinned = moved + pinned.filter { !moved.contains($0) }
    }

    /// Applies a drag among the other recipes. `shown` is the full section as displayed, so
    /// after the first drag every recipe is placed.
    public mutating func moveOthers(_ shown: [UUID], fromOffsets source: IndexSet, toOffset destination: Int) {
        var moved = shown
        moved.moveElements(fromOffsets: source, toOffset: destination)
        order = moved + order.filter { !moved.contains($0) && !pinned.contains($0) }
    }

    /// Puts a recipe (new, or just unpinned) at the top of the others. `shownOthers` is the current arrangement of
    /// the others, which gets placed too, so the new recipe stays first even in a library that
    /// was still alphabetical.
    public mutating func placeNew(_ id: UUID, shownOthers: [UUID]) {
        guard !pinned.contains(id) else { return }
        let rest = shownOthers.filter { $0 != id }
        order = [id] + rest + order.filter { $0 != id && !rest.contains($0) }
    }

    /// Forgets a deleted recipe.
    public mutating func remove(_ id: UUID) {
        pinned.removeAll { $0 == id }
        order.removeAll { $0 == id }
    }
}

extension Array {
    /// Same as SwiftUI's `move(fromOffsets:toOffset:)` (List `onMove` semantics: `destination`
    /// is an offset in the array *before* the move). This package doesn't import SwiftUI.
    mutating func moveElements(fromOffsets source: IndexSet, toOffset destination: Int) {
        let moving = source.filter { indices.contains($0) }.map { self[$0] }
        let before = source.filter { $0 < destination && indices.contains($0) }.count
        for index in source.sorted(by: >) where indices.contains(index) {
            remove(at: index)
        }
        insert(contentsOf: moving, at: Swift.min(Swift.max(destination - before, 0), count))
    }
}

/// Reads and writes the arrangement: one small JSON file, `RecipeOrder.json`, at the data root
/// (next to `Recipes/`), so it syncs with the iCloud folder. Last writer wins.
public actor RecipeOrderStore {
    public static let fileName = "RecipeOrder.json"

    public nonisolated let fileURL: URL
    private let files: FileAccess

    public init(root: URL) {
        fileURL = root.appending(path: Self.fileName, directoryHint: .notDirectory)
        files = FileAccess(root: root)
    }

    /// The saved arrangement, or an empty one when there's none yet (or it's still downloading).
    public func load() throws -> RecipeOrder {
        guard case .present = files.state(of: fileURL) else { return RecipeOrder() }
        files.resolveConflicts(at: fileURL)
        return try JSONDecoder().decode(RecipeOrder.self, from: files.read(fileURL))
    }

    public func save(_ order: RecipeOrder) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try files.write(encoder.encode(order), to: fileURL)
    }
}
