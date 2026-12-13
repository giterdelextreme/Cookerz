import CookerzCore
import CoreGraphics
import Foundation
import Observation
import os

/// App-wide state. Holds only lightweight list rows; full recipes are loaded on demand,
/// and all storage work runs on the CookerzCore actors (off the main actor).
@Observable
final class AppModel {
    /// Rows for the current query and filters.
    private(set) var rows: [RecipeSummary] = []
    /// Every tag in use, for the filter sheet.
    private(set) var availableTags: [String] = []
    var query = ""
    var selectedTags: Set<String> = []
    private(set) var hasStarted = false
    /// User-facing error, shown as an alert.
    var errorMessage: String?

    @ObservationIgnored let library: RecipeLibrary?
    @ObservationIgnored let thumbnails = ThumbnailCache()
    /// Cooking timers started from recipe steps, shown app-wide in the timer tray.
    let timers: CookingTimers
    /// Checked-off steps and ingredients per recipe. In memory only: cleared on relaunch.
    private(set) var progress: [UUID: CookingProgress] = [:]
    /// The shopping list, saved to `GroceryList.json` after every change.
    private(set) var groceries = GroceryList()
    @ObservationIgnored let groceryStore: GroceryStore?
    /// Last pending grocery save; each save waits for the previous one so the newest list wins.
    @ObservationIgnored private var grocerySave: Task<Void, Never>?

    @ObservationIgnored private let signposter = OSSignposter(subsystem: "alan.cookerz", category: "Performance")

    init(library: RecipeLibrary?, groceryStore: GroceryStore? = nil, timers: CookingTimers = CookingTimers()) {
        self.library = library
        self.groceryStore = groceryStore
        self.timers = timers
        timers.reportError = { [weak self] message in self?.errorMessage = message }
    }

    /// Opens the library at the default location (`Application Support/Cookerz/`).
    static func makeDefault() -> AppModel {
        do {
            let root = try RecipeLibrary.defaultRootDirectory()
            return AppModel(
                library: try RecipeLibrary(rootDirectory: root),
                groceryStore: GroceryStore(fileURL: RecipeLibrary.groceryListURL(root: root))
            )
        } catch {
            let model = AppModel(library: nil)
            model.errorMessage = "Could not open the recipe library: \(error.localizedDescription)"
            return model
        }
    }

    var filters: SearchFilters { SearchFilters(tags: selectedTags) }

    // MARK: Lifecycle

    /// Rebuilds the index only if it's missing or stale, then runs the first search.
    func start() async {
        guard !hasStarted, let library else { return }
        hasStarted = true
        await loadGroceries()
        let state = signposter.beginInterval("Index check")
        do {
            try await library.rebuildIndexIfStale()
        } catch {
            errorMessage = "Could not build the search index: \(error.localizedDescription)"
        }
        signposter.endInterval("Index check", state)
        await refresh()
    }

    /// Re-runs the current search. Results from a cancelled (superseded) search are dropped.
    func refresh() async {
        guard let library else { return }
        let state = signposter.beginInterval("Search")
        do {
            let results = try await library.search(query, filters: filters)
            let tags = try await library.index.allTags()
            signposter.endInterval("Search", state)
            guard !Task.isCancelled else { return }
            rows = results
            availableTags = tags
            // Drop filters for tags that no longer exist.
            let existing = Set(tags.map { $0.lowercased() })
            selectedTags = selectedTags.filter { existing.contains($0.lowercased()) }
        } catch {
            signposter.endInterval("Search", state)
            errorMessage = "Search failed: \(error.localizedDescription)"
        }
    }

    // MARK: Recipes

    func load(_ id: UUID) async throws -> Recipe {
        guard let library else { throw CocoaError(.fileNoSuchFile) }
        return try await library.load(id)
    }

    func save(_ recipe: Recipe, photo: PhotoChange = .keep) async throws {
        guard let library else { throw CocoaError(.fileWriteUnknown) }
        try await library.save(recipe, photo: photo)
        if case .keep = photo {} else { thumbnails.remove(recipe.id) }
        await refresh()
    }

    func delete(_ id: UUID) async {
        guard let library else { return }
        do {
            try await library.delete(id)
            thumbnails.remove(id)
        } catch {
            errorMessage = "Could not delete the recipe: \(error.localizedDescription)"
        }
        await refresh()
    }

    // MARK: Cooking progress

    func progress(for recipeID: UUID) -> CookingProgress {
        progress[recipeID] ?? CookingProgress()
    }

    /// Toggles a step, auto-checking ingredients once every step using them is done,
    /// and unchecking the step's ingredients when it's unchecked (they're needed again).
    /// - Parameter usages: ingredient → steps mentioning it (`IngredientMentions.usages(in:)`).
    func toggleStep(_ step: Int, recipeID: UUID, usages: [IngredientRef: [Int]]) {
        var current = progress(for: recipeID)
        let ingredientsInStep = usages.filter { $0.value.contains(step) }
        if current.doneSteps.contains(step) {
            current.doneSteps.remove(step)
            current.doneIngredients.subtract(ingredientsInStep.keys)
        } else {
            current.doneSteps.insert(step)
            for (ref, steps) in ingredientsInStep where steps.allSatisfy(current.doneSteps.contains) {
                current.doneIngredients.insert(ref)
            }
        }
        progress[recipeID] = current.isEmpty ? nil : current
    }

    func toggleIngredient(_ ref: IngredientRef, recipeID: UUID) {
        var current = progress(for: recipeID)
        if current.doneIngredients.remove(ref) == nil {
            current.doneIngredients.insert(ref)
        }
        progress[recipeID] = current.isEmpty ? nil : current
    }

    func resetProgress(for recipeID: UUID) {
        progress[recipeID] = nil
    }

    // MARK: Groceries

    /// Sends every ingredient of `recipe` (as shown, i.e. already scaled) to the grocery list.
    /// This is the single entry point for recipes.
    /// - Returns: the number of ingredients added.
    @discardableResult
    func addToGroceries(_ recipe: Recipe) -> Int {
        // Future: subtract what's already in the pantry here, before adding.
        let ingredients = recipe.ingredients
        return updateGroceries { $0.add(ingredients, fromRecipe: recipe.id, title: recipe.title) }
    }

    /// Adds a line typed by hand. Returns `false` when the text is blank.
    @discardableResult
    func addGroceryItem(_ text: String) -> Bool {
        updateGroceries { $0.addManual(text) }
    }

    func toggleGrocery(_ id: GroceryItem.ID) {
        updateGroceries { $0.toggle(id, now: Recipe.timestamp()) }
    }

    func removeGrocery(_ id: GroceryItem.ID) {
        updateGroceries { $0.remove(id) }
    }

    func removeCheckedGroceries() {
        updateGroceries { $0.removeChecked() }
    }

    func removeGroceries(fromRecipe recipeID: UUID) {
        updateGroceries { $0.removeItems(fromRecipe: recipeID) }
    }

    func removeAllGroceries() {
        updateGroceries { $0.removeAll() }
    }

    private func loadGroceries() async {
        guard let groceryStore else { return }
        do {
            groceries = try await groceryStore.load()
        } catch {
            errorMessage = "Could not open the grocery list: \(error.localizedDescription)"
        }
    }

    /// Applies a change, then saves the whole list in the background, after any earlier save.
    private func updateGroceries<Result>(_ change: (inout GroceryList) -> Result) -> Result {
        let result = change(&groceries)
        if let groceryStore {
            let snapshot = groceries
            grocerySave = Task { [previous = grocerySave] in
                await previous?.value
                do {
                    try await groceryStore.save(snapshot)
                } catch {
                    errorMessage = "Could not save the grocery list: \(error.localizedDescription)"
                }
            }
        }
        return result
    }

    // MARK: Images

    /// List thumbnail, decoded off the main actor at display size and cached.
    func thumbnail(for id: UUID, maxPixelSize: Int) async -> CGImage? {
        if let cached = thumbnails.image(for: id) { return cached }
        guard let library else { return nil }
        let image = await ImageProcessor.loadImage(at: library.store.thumbnailURL(for: id), maxPixelSize: maxPixelSize)
        if let image { thumbnails.insert(image, for: id) }
        return image
    }

    /// Detail photo (not cached: only one is on screen at a time).
    func photo(for id: UUID) async -> CGImage? {
        guard let library else { return nil }
        return await ImageProcessor.loadImage(at: library.store.photoURL(for: id), maxPixelSize: ImageProcessor.photoMaxPixelSize)
    }
}

/// What the cook has checked off in one recipe: steps done, ingredients no longer needed.
/// Indices refer to the recipe as stored (scaling doesn't change them; editing may).
struct CookingProgress: Equatable {
    var doneSteps: Set<Int> = []
    var doneIngredients: Set<IngredientRef> = []

    var isEmpty: Bool { doneSteps.isEmpty && doneIngredients.isEmpty }
}

/// Small, bounded in-memory cache of decoded thumbnails.
/// `NSCache` evicts automatically under memory pressure and when the cost limit is reached.
final class ThumbnailCache {
    private let cache = NSCache<NSUUID, CGImage>()

    init(costLimitBytes: Int = 16 * 1024 * 1024) {
        cache.totalCostLimit = costLimitBytes
    }

    func image(for id: UUID) -> CGImage? {
        cache.object(forKey: id as NSUUID)
    }

    func insert(_ image: CGImage, for id: UUID) {
        cache.setObject(image, forKey: id as NSUUID, cost: ImageProcessor.memoryCost(of: image))
    }

    func remove(_ id: UUID) {
        cache.removeObject(forKey: id as NSUUID)
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}
