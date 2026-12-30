import CookerzCore
import Foundation

/// The recipe list as one flat sequence: the pinned recipes, then the rest, each group under a
/// heading row (shown once something is pinned).
///
/// Both groups share one `ForEach`, so pinning or unpinning keeps the recipe the same row and
/// the list slides it to its new place. With a section per group, the list would delete the row
/// from one section and insert it in the other, leaving a fading copy behind.
struct RecipeListItems {
    enum RecipeGroup {
        case pinned
        case others
    }

    enum Item: Identifiable {
        case heading(RecipeGroup)
        case recipe(RecipeSummary, RecipeGroup)

        /// A recipe keeps its identity whichever group it's in.
        var id: ItemID {
            switch self {
            case .heading(let group): .heading(group)
            case .recipe(let row, _): .recipe(row.id)
            }
        }
    }

    enum ItemID: Hashable {
        case heading(RecipeGroup)
        case recipe(UUID)
    }

    /// A drag, as a move within one group: offsets are relative to that group's recipes.
    struct GroupMove: Equatable {
        var group: RecipeGroup
        var source: IndexSet
        var destination: Int
    }

    let items: [Item]
    /// The headings are always rows, so pinning the first recipe or unpinning the last one only
    /// resizes them: inserting or deleting them sends the other rows to the wrong height first.
    let showsHeadings: Bool
    /// The last pinned recipe, right above the "Recipes" heading: like a list section's last
    /// row, it has no separator.
    let lastPinned: UUID?
    private let pinnedRange: Range<Int>
    private let othersRange: Range<Int>

    init(pinned: [RecipeSummary], others: [RecipeSummary]) {
        // While nothing is pinned the headings are collapsed: the list is just the recipes.
        showsHeadings = !pinned.isEmpty
        lastPinned = pinned.last?.id
        var items: [Item] = [.heading(.pinned)]
        let pinnedStart = items.count
        items += pinned.map { .recipe($0, .pinned) }
        pinnedRange = pinnedStart..<items.count
        items.append(.heading(.others))
        let othersStart = items.count
        items += others.map { .recipe($0, .others) }
        othersRange = othersStart..<items.count
        self.items = items
    }

    /// The same, from a stack's reorder: the dragged items, dropped before `destination`
    /// (`nil`: at the end).
    func groupMove(moving sources: [ItemID], before destination: ItemID?) -> GroupMove? {
        let offsets = IndexSet(sources.compactMap { id in items.firstIndex { $0.id == id } })
        let toOffset = destination.flatMap { id in items.firstIndex { $0.id == id } } ?? items.count
        return groupMove(fromOffsets: offsets, toOffset: toOffset)
    }

    /// Turns a drag in the flat list (List `onMove` offsets) into a move within the dragged
    /// recipe's own group. Dropping past the group's heading lands at that edge of the group.
    /// `nil` when nothing movable was dragged.
    func groupMove(fromOffsets source: IndexSet, toOffset destination: Int) -> GroupMove? {
        guard let first = source.first else { return nil }
        let group: RecipeGroup
        let range: Range<Int>
        if pinnedRange.contains(first) {
            (group, range) = (.pinned, pinnedRange)
        } else if othersRange.contains(first) {
            (group, range) = (.others, othersRange)
        } else {
            return nil
        }
        let moved = IndexSet(source.filter(range.contains).map { $0 - range.lowerBound })
        let clamped = min(max(destination, range.lowerBound), range.upperBound)
        return GroupMove(group: group, source: moved, destination: clamped - range.lowerBound)
    }
}
