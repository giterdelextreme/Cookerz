import Foundation

/// Recipes that a refresh found added, changed or removed.
public struct IndexSync: Sendable, Equatable {
    /// Added or changed, now re-indexed.
    public var changed: [UUID]
    public var removed: [UUID]
    /// Not downloaded from iCloud yet; picked up by a later refresh.
    public var pending: Int

    public init(changed: [UUID] = [], removed: [UUID] = [], pending: Int = 0) {
        self.changed = changed
        self.removed = removed
        self.pending = pending
    }

    public var isEmpty: Bool { changed.isEmpty && removed.isEmpty }
}

/// Ties the folder store (source of truth) to the search index (rebuildable cache).
///
/// The data lives below a *data root*: either `localRoot` or a folder the user picked in
/// iCloud Drive (possibly shared with other people). The index always stays on this device.
/// ```
/// <data root>/Recipes/<uuid>/recipe.json, thumb.heic, photo.heic
/// <data root>/Groceries/<uuid>.json     (see `GroceryStore`)
/// <data root>/Pantry/<uuid>.json        (see `PantryStore`)
/// <local root>/Index/index.sqlite       (local only, safe to delete)
/// <local root>/ImageCache/<uuid>/…       (picked folder only, see `RecipeImageCache`)
/// ```
/// Every write goes to the store first, then incrementally to the index.
public struct RecipeLibrary: Sendable {
    public let store: RecipeStore
    public let index: SearchIndex
    /// On-device copies of the images, when the data lives in a picked folder.
    public let images: RecipeImageCache?

    public init(store: RecipeStore, index: SearchIndex, images: RecipeImageCache? = nil) {
        self.store = store
        self.index = index
        self.images = images
    }

    /// Opens recipes below `dataRoot` and the index below `localRoot`.
    public init(dataRoot: URL, localRoot: URL) throws {
        let index = try SearchIndex(fileURL: localRoot.appending(path: "Index/index.sqlite", directoryHint: .notDirectory))
        try self.init(dataRoot: dataRoot, localRoot: localRoot, index: index)
    }

    /// Opens recipes below `dataRoot` with an index that's already open (the app opens the
    /// local index first, to show the list before the iCloud folder is reachable).
    /// When `dataRoot` isn't `localRoot`, images are cached below `localRoot`.
    public init(dataRoot: URL, localRoot: URL, index: SearchIndex) throws {
        let store = try RecipeStore(directory: dataRoot.appending(path: "Recipes", directoryHint: .isDirectory))
        let images = dataRoot.standardizedFileURL == localRoot.standardizedFileURL
            ? nil
            : try RecipeImageCache(directory: Self.imageCacheDirectory(localRoot: localRoot), store: store)
        self.init(store: store, index: index, images: images)
    }

    /// Opens the standard layout with everything below `rootDirectory`.
    public init(rootDirectory: URL) throws {
        try self.init(dataRoot: rootDirectory, localRoot: rootDirectory)
    }

    /// Default local location: `Application Support/Cookerz/` (hidden from the user, backed up).
    public static func defaultRootDirectory() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appending(path: "Cookerz", directoryHint: .isDirectory)
    }

    /// The on-device image copies (see `RecipeImageCache`).
    public static func imageCacheDirectory(localRoot: URL) -> URL {
        localRoot.appending(path: "ImageCache", directoryHint: .isDirectory)
    }

    /// The grocery lines below a data root.
    public static func groceriesDirectory(root: URL) -> URL {
        root.appending(path: "Groceries", directoryHint: .isDirectory)
    }

    /// The pantry products below a data root.
    public static func pantryDirectory(root: URL) -> URL {
        root.appending(path: "Pantry", directoryHint: .isDirectory)
    }

    /// The former single-file grocery list, migrated to `Groceries/`.
    public static func legacyGroceryListURL(root: URL) -> URL {
        root.appending(path: "GroceryList.json", directoryHint: .notDirectory)
    }

    /// The former pantry database, migrated to `Pantry/`.
    public static func legacyPantryURL(root: URL) -> URL {
        root.appending(path: "Pantry.sqlite", directoryHint: .notDirectory)
    }

    /// Brings the index in line with the recipe folders, touching only what changed.
    ///
    /// The index stores each recipe's `recipe.json` modification date, so it doubles as this
    /// device's manifest: one directory listing plus one `stat` per recipe finds the recipes
    /// added, edited or deleted elsewhere (another device, iCloud), and only those are read.
    @discardableResult
    public func syncIndex() async throws -> IndexSync {
        let onDisk = try await store.fileStates()
        let indexed = try await index.modificationDates()
        if onDisk.isEmpty {
            // Possibly iCloud not caught up yet: keep the index until a second refresh agrees.
            guard await store.confirmsEmptyListing(indexedCount: indexed.count) else {
                return IndexSync(pending: indexed.count)
            }
        } else {
            await store.noteNonEmptyListing()
        }
        let diff = ManifestDiff.diff(current: onDisk, manifest: indexed)
        // Before re-indexing: if the app stops in between, the next sync finds the same changes.
        await images?.remove(diff.changed + diff.removed)
        let loaded = await store.loadStored(diff.changed)
        try await index.update(upserting: loaded, removing: diff.removed)
        return IndexSync(changed: loaded.map(\.recipe.id), removed: diff.removed, pending: diff.pending)
    }

    /// Reads every recipe and rebuilds the index from scratch.
    public func rebuildIndex() async throws {
        await images?.removeAll()
        let (recipes, _) = await store.loadAll()
        try await index.rebuild(from: recipes)
    }

    /// Saves to disk, then updates the image copies and the index.
    public func save(_ recipe: Recipe, photo: PhotoChange = .keep) async throws {
        let modificationDate = try await store.save(recipe, photo: photo)
        if let images {
            switch photo {
            case .keep:
                break
            case .replace(let new):
                // A failed copy only means it's read from the folder on first display.
                if (try? await images.store(new, for: recipe.id)) == nil { await images.remove([recipe.id]) }
            case .remove:
                await images.remove([recipe.id])
            }
        }
        try await index.index(recipe, modificationDate: modificationDate)
    }

    public func delete(_ id: UUID) async throws {
        try await store.delete(id)
        await images?.remove([id])
        try await index.remove(id)
    }

    /// A local file with the recipe's image: the on-device copy when the data is in a picked
    /// folder, otherwise the stored file. `nil` when there's no such image (or not downloaded yet).
    @concurrent
    public func imageURL(for id: UUID, _ kind: RecipeImageCache.Kind) async -> URL? {
        if let images { return await images.imageURL(for: id, kind) }
        let url = switch kind {
        case .thumbnail: store.thumbnailURL(for: id)
        case .photo: store.photoURL(for: id)
        }
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? url : nil
    }

    public func load(_ id: UUID) async throws -> Recipe {
        try await store.load(id)
    }

    public func search(_ query: String, filters: SearchFilters = SearchFilters()) async throws -> [RecipeSummary] {
        try await index.search(query, filters: filters)
    }
}
