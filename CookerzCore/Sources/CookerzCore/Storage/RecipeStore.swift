import Foundation

/// Encoded images for a recipe, as produced by `ImageProcessor`.
public struct RecipeImages: Sendable, Hashable {
    /// ~256 px HEIC used in lists.
    public var thumbnail: Data
    /// ~1024 px HEIC used on the detail screen.
    public var photo: Data

    public init(thumbnail: Data, photo: Data) {
        self.thumbnail = thumbnail
        self.photo = photo
    }
}

/// What to do with a recipe's images when saving.
public enum PhotoChange: Sendable {
    case keep
    case replace(RecipeImages)
    case remove
}

/// A recipe read from disk together with the modification date of its `recipe.json`.
public struct StoredRecipe: Sendable {
    public var recipe: Recipe
    public var modificationDate: Date

    public init(recipe: Recipe, modificationDate: Date) {
        self.recipe = recipe
        self.modificationDate = modificationDate
    }
}

/// Cheap summary of the store's state, used to detect a stale search index:
/// number of recipes and the newest `recipe.json` modification date.
public struct StoreFingerprint: Sendable, Equatable {
    public var count: Int
    public var latestModification: Date?

    public init(count: Int, latestModification: Date?) {
        self.count = count
        self.latestModification = latestModification
    }
}

public enum RecipeStoreError: Error, Equatable {
    case notFound(UUID)
    /// The recipes folder couldn't be listed (e.g. iCloud Drive not reachable yet).
    case unreadableDirectory
}

/// The source of truth: one folder per recipe.
///
/// ```
/// <directory>/<uuid>/recipe.json
/// <directory>/<uuid>/thumb.heic
/// <directory>/<uuid>/photo.heic
/// ```
/// The directory is either local or a folder the user picked in iCloud Drive.
/// No file is shared between recipes, which keeps sync conflict-free.
///
/// Reads are `nonisolated` and run on the concurrent pool: opening a recipe must never wait
/// behind a refresh that's stat-ing or reading many (iCloud-coordinated) files on the actor.
/// Only writes and the empty-listing counter are isolated.
public actor RecipeStore {
    public static let recipeFileName = "recipe.json"
    public static let thumbnailFileName = "thumb.heic"
    public static let photoFileName = "photo.heic"

    public nonisolated let directory: URL
    private nonisolated let files: FileAccess
    /// Consecutive refreshes that listed no recipe at all while the index still had some.
    private var emptyListings = 0

    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        files = FileAccess(root: directory)
    }

    // MARK: Paths (nonisolated so the UI can load thumbnails without hopping onto the actor)

    public nonisolated func folderURL(for id: UUID) -> URL {
        directory.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    public nonisolated func recipeURL(for id: UUID) -> URL {
        folderURL(for: id).appending(path: Self.recipeFileName, directoryHint: .notDirectory)
    }

    public nonisolated func thumbnailURL(for id: UUID) -> URL {
        folderURL(for: id).appending(path: Self.thumbnailFileName, directoryHint: .notDirectory)
    }

    public nonisolated func photoURL(for id: UUID) -> URL {
        folderURL(for: id).appending(path: Self.photoFileName, directoryHint: .notDirectory)
    }

    // MARK: Writing

    /// Writes the recipe (and image changes) and returns the new `recipe.json` modification date.
    /// Images are written before the JSON so a recipe never appears without its images.
    @discardableResult
    public func save(_ recipe: Recipe, photo: PhotoChange = .keep) throws -> Date {
        try files.createDirectory(folderURL(for: recipe.id))

        switch photo {
        case .keep:
            break
        case .replace(let images):
            try files.write(images.thumbnail, to: thumbnailURL(for: recipe.id))
            try files.write(images.photo, to: photoURL(for: recipe.id))
        case .remove:
            try files.remove(thumbnailURL(for: recipe.id))
            try files.remove(photoURL(for: recipe.id))
        }

        let data = try Recipe.makeEncoder().encode(recipe)
        let url = recipeURL(for: recipe.id)
        try files.write(data, to: url)
        return try files.modificationDate(of: url)
    }

    public func delete(_ id: UUID) throws {
        try files.remove(folderURL(for: id))
    }

    /// Removes every recipe folder (used by the debug seed tools).
    public func deleteAll() throws {
        for folder in (try? recipeFolders()) ?? [] {
            try files.remove(folder.url)
        }
    }

    // MARK: Reading

    @concurrent
    public nonisolated func load(_ id: UUID) async throws -> Recipe {
        let url = recipeURL(for: id)
        guard files.state(of: url) != .missing else {
            throw RecipeStoreError.notFound(id)
        }
        return try decode(url, folderID: id)
    }

    /// Reads the given recipes with their modification dates, skipping unreadable ones
    /// (they're retried on the next refresh).
    @concurrent
    nonisolated func loadStored(_ ids: [UUID]) async -> [StoredRecipe] {
        ids.compactMap { try? loadStored($0) }
    }

    /// Reads one recipe with its `recipe.json` modification date (used by refreshes).
    private nonisolated func loadStored(_ id: UUID) throws -> StoredRecipe {
        let url = recipeURL(for: id)
        files.resolveConflicts(at: url)
        let recipe = try decode(url, folderID: id)
        // Ask iCloud for the images too, so the list doesn't wait on them later.
        _ = files.state(of: thumbnailURL(for: id))
        _ = files.state(of: photoURL(for: id))
        return StoredRecipe(recipe: recipe, modificationDate: try files.modificationDate(of: url))
    }

    /// Reads every recipe. Unreadable files are skipped (and reported) rather than failing the whole load.
    public func loadAll() -> (recipes: [StoredRecipe], failures: [URL]) {
        var recipes: [StoredRecipe] = []
        var failures: [URL] = []
        for folder in (try? recipeFolders()) ?? [] {
            let url = folder.url.appending(path: Self.recipeFileName, directoryHint: .notDirectory)
            do {
                let date = try files.modificationDate(of: url)
                recipes.append(StoredRecipe(recipe: try decode(url, folderID: folder.id), modificationDate: date))
            } catch {
                failures.append(url)
            }
        }
        return (recipes, failures)
    }

    /// Lists folders and stats each `recipe.json`; never reads file contents.
    public func fingerprint() -> StoreFingerprint {
        var count = 0
        var latest: Date?
        for folder in (try? recipeFolders()) ?? [] {
            let url = folder.url.appending(path: Self.recipeFileName, directoryHint: .notDirectory)
            guard let date = try? files.modificationDate(of: url) else { continue }
            count += 1
            latest = max(latest ?? date, date)
        }
        return StoreFingerprint(count: count, latestModification: latest)
    }

    /// The state of every recipe's `recipe.json`, from one directory listing and one `stat` per
    /// recipe (never reads contents). Folders without a `recipe.json` are left out.
    /// Throws when the folder can't be listed: that must never read as "every recipe was deleted".
    @concurrent
    nonisolated func fileStates() async throws -> [UUID: FileState] {
        var states: [UUID: FileState] = [:]
        for folder in try recipeFolders() {
            let state = files.state(of: folder.url.appending(path: Self.recipeFileName, directoryHint: .notDirectory))
            if state != .missing { states[folder.id] = state }
        }
        return states
    }

    /// Whether an empty listing can be trusted when the index still has `indexedCount` recipes.
    ///
    /// An iCloud folder can list as empty for a moment at launch, before iCloud has caught up.
    /// Removing everything then would wipe the list until the next refresh, so "everything
    /// is gone" is only believed when two refreshes in a row agree.
    func confirmsEmptyListing(indexedCount: Int) -> Bool {
        guard indexedCount > 0 else {
            emptyListings = 0
            return true
        }
        emptyListings += 1
        if emptyListings >= 2 {
            emptyListings = 0
            return true
        }
        return false
    }

    /// Resets the empty-listing check after a listing that found recipes.
    func noteNonEmptyListing() {
        emptyListings = 0
    }

    // MARK: Helpers

    /// Sub-folders whose name is a UUID.
    private nonisolated func recipeFolders() throws -> [(id: UUID, url: URL)] {
        let contents: [URL]
        do {
            contents = try FileManager().contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
        } catch {
            throw RecipeStoreError.unreadableDirectory
        }
        return contents.compactMap { url in
            UUID(uuidString: url.lastPathComponent).map { ($0, url) }
        }
    }

    /// The folder name wins over the `id` inside the JSON, so a copied folder can't
    /// shadow another recipe.
    private nonisolated func decode(_ url: URL, folderID: UUID) throws -> Recipe {
        var recipe = try Recipe.makeDecoder().decode(Recipe.self, from: files.read(url))
        recipe.id = folderID
        return recipe
    }
}
