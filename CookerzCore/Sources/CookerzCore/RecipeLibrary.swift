import Foundation

/// Ties the folder store (source of truth) to the search index (rebuildable cache).
///
/// Layout under `rootDirectory`:
/// ```
/// Recipes/<uuid>/recipe.json, thumb.heic, photo.heic
/// Index/index.sqlite        (local only, safe to delete)
/// GroceryList.json          (see `GroceryStore`)
/// Pantry.sqlite             (see `PantryStore`, source of truth: never deleted)
/// ```
/// Every write goes to the store first, then incrementally to the index.
public struct RecipeLibrary: Sendable {
    public let store: RecipeStore
    public let index: SearchIndex

    public init(store: RecipeStore, index: SearchIndex) {
        self.store = store
        self.index = index
    }

    /// Opens the standard layout below `rootDirectory`.
    public init(rootDirectory: URL) throws {
        let store = try RecipeStore(directory: rootDirectory.appending(path: "Recipes", directoryHint: .isDirectory))
        let index = try SearchIndex(fileURL: rootDirectory.appending(path: "Index/index.sqlite", directoryHint: .notDirectory))
        self.init(store: store, index: index)
    }

    /// Default location: `Application Support/Cookerz/` (hidden from the user, backed up).
    public static func defaultRootDirectory() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appending(path: "Cookerz", directoryHint: .isDirectory)
    }

    /// Location of the grocery list below `rootDirectory`.
    public static func groceryListURL(root rootDirectory: URL) -> URL {
        rootDirectory.appending(path: "GroceryList.json", directoryHint: .notDirectory)
    }

    /// Location of the pantry database below `rootDirectory`.
    public static func pantryURL(root rootDirectory: URL) -> URL {
        rootDirectory.appending(path: "Pantry.sqlite", directoryHint: .notDirectory)
    }

    /// Rebuilds the index only when it disagrees with the store (missing, deleted, or
    /// changed outside the app). Costs one directory listing plus one `stat` per recipe.
    /// - Returns: `true` if a rebuild happened.
    @discardableResult
    public func rebuildIndexIfStale() async throws -> Bool {
        let onDisk = await store.fingerprint()
        let indexed = try await index.fingerprint()
        guard onDisk != indexed else { return false }
        try await rebuildIndex()
        return true
    }

    /// Reads every recipe and rebuilds the index from scratch.
    public func rebuildIndex() async throws {
        let (recipes, _) = await store.loadAll()
        try await index.rebuild(from: recipes)
    }

    /// Saves to disk, then updates the index.
    public func save(_ recipe: Recipe, photo: PhotoChange = .keep) async throws {
        let modificationDate = try await store.save(recipe, photo: photo)
        try await index.index(recipe, modificationDate: modificationDate)
    }

    public func delete(_ id: UUID) async throws {
        try await store.delete(id)
        try await index.remove(id)
    }

    public func load(_ id: UUID) async throws -> Recipe {
        try await store.load(id)
    }

    public func search(_ query: String, filters: SearchFilters = SearchFilters()) async throws -> [RecipeSummary] {
        try await index.search(query, filters: filters)
    }
}
