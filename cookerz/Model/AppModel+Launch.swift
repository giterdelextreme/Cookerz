import CookerzCore
import Foundation
import os

extension AppModel {
    /// What the list needs at launch, all on this device: the search index and the last known order.
    nonisolated private struct LocalStart: Sendable {
        var localRoot: URL
        var index: SearchIndex
        var order: RecipeOrder?
        var rows: [RecipeSummary]
        var tags: [String]
    }

    /// Where the data lives, found off the main thread.
    nonisolated private struct Location: Sendable {
        var localRoot: URL
        var folder: URL?
        var problem: String?
    }

    /// The opened stores. A grocery or pantry failure must not take the recipes down with them.
    nonisolated private struct OpenedStores: Sendable {
        var library: RecipeLibrary?
        var orderStore: RecipeOrderStore?
        var groceryStore: GroceryStore?
        var pantryStore: PantryStore?
        var errors: [String] = []
    }

    /// Application Support, and the picked iCloud folder (bookmark resolution can be slow).
    @concurrent
    nonisolated private static func resolveLocation() async throws -> Location {
        let localRoot = try RecipeLibrary.defaultRootDirectory()
        do {
            return Location(localRoot: localRoot, folder: try StorageLocation.resolveFolder())
        } catch {
            // Keep the bookmark: the folder may come back (iCloud signed in again).
            let problem = String(localized: """
                Couldn't open the iCloud folder (\(error.localizedDescription)). \
                Showing the data saved on this device.
                """)
            return Location(localRoot: localRoot, problem: problem)
        }
    }

    /// Opens the local index and runs the launch search (empty query, no filters) with the
    /// cached order. Never touches the iCloud folder, so the list can show at once.
    @concurrent
    nonisolated private static func openLocalIndex() async -> LocalStart? {
        guard let localRoot = try? RecipeLibrary.defaultRootDirectory(),
              let index = try? SearchIndex(fileURL: indexURL(localRoot: localRoot)),
              let rows = try? await index.search(""),
              let tags = try? await index.allTags() else { return nil }
        let order = (try? Data(contentsOf: orderCacheURL(localRoot: localRoot)))
            .flatMap { try? JSONDecoder().decode(RecipeOrder.self, from: $0) }
        return LocalStart(localRoot: localRoot, index: index, order: order, rows: rows, tags: tags)
    }

    /// The search index, always on this device.
    nonisolated private static func indexURL(localRoot: URL) -> URL {
        localRoot.appending(path: "Index/index.sqlite", directoryHint: .notDirectory)
    }

    /// Local copy of `RecipeOrder.json`, read at launch before the iCloud folder is open.
    nonisolated static func orderCacheURL(localRoot: URL) -> URL {
        localRoot.appending(path: "RecipeOrder.cache.json", directoryHint: .notDirectory)
    }

    /// Opens the recipe library, grocery list and pantry below `dataRoot` (SQLite, migrations,
    /// directory creation), off the main thread. `index`, when given, is reused instead of reopened.
    @concurrent
    nonisolated private static func openStores(
        dataRoot: URL,
        localRoot: URL,
        index: SearchIndex?
    ) async -> OpenedStores {
        var opened = OpenedStores()
        // The old single-file formats only ever existed locally.
        let isLocal = dataRoot == localRoot
        do {
            if let index {
                opened.library = try RecipeLibrary(dataRoot: dataRoot, localRoot: localRoot, index: index)
            } else {
                opened.library = try RecipeLibrary(dataRoot: dataRoot, localRoot: localRoot)
            }
            opened.orderStore = RecipeOrderStore(root: dataRoot)
        } catch {
            opened.errors.append(String(localized: "Could not open the recipe library: \(error.localizedDescription)"))
        }
        do {
            opened.groceryStore = try GroceryStore(
                directory: RecipeLibrary.groceriesDirectory(root: dataRoot),
                legacyFileURL: isLocal ? RecipeLibrary.legacyGroceryListURL(root: localRoot) : nil
            )
        } catch {
            opened.errors.append(String(localized: "Could not open the grocery list: \(error.localizedDescription)"))
        }
        do {
            opened.pantryStore = try PantryStore(
                directory: RecipeLibrary.pantryDirectory(root: dataRoot),
                legacyDatabaseURL: isLocal ? RecipeLibrary.legacyPantryURL(root: localRoot) : nil
            )
        } catch {
            opened.errors.append(String(localized: "Could not open the pantry: \(error.localizedDescription)"))
        }
        return opened
    }

    /// Swaps in freshly opened stores below `dataRoot`, keeping the open index.
    func openStores(dataRoot: URL, index: SearchIndex? = nil) async {
        guard let localRoot else { return }
        let opened = await Self.openStores(dataRoot: dataRoot, localRoot: localRoot, index: index ?? library?.index)
        library = opened.library
        orderStore = opened.orderStore
        groceryStore = opened.groceryStore
        pantryStore = opened.pantryStore
        if let last = opened.errors.last { errorMessage = last }
    }

    /// Finds and opens the storage picked on this device. `location` was started earlier,
    /// alongside the local launch search; `index` is the index that search opened.
    private func openDefaultStorage(location resolving: Task<Location, Error>, index: SearchIndex?) async {
        do {
            let location = try await resolving.value
            localRoot = location.localRoot
            folderURL = location.folder
            if let problem = location.problem {
                folderProblem = problem
                errorMessage = problem
            }
            await openStores(dataRoot: location.folder ?? location.localRoot, index: index)
        } catch {
            errorMessage = "Could not open the recipe library: \(error.localizedDescription)"
        }
    }

    // MARK: Lifecycle

    /// Opens the storage, shows the recipes from the index right away, then loads groceries and
    /// pantry and brings the index up to date in the background. Safe to call more than once.
    func start() async {
        if startTask == nil {
            hasStarted = true
            startTask = Task { await performStart() }
        }
        await startTask?.value
    }

    private func performStart() async {
        // Keeps the foreground refresh out until the first index check is done.
        isSyncing = true
        defer { isSyncing = false }
        let launch = ContinuousClock.now
        var showedRows = false
        if opensDefaultStorage {
            opensDefaultStorage = false
            showedRows = await openDefaultStorageShowingLocalRows(launch: launch)
        }
        guard let library else {
            isLoaded = true
            return
        }
        // 3. The synced order, and the current query (it may have changed while opening).
        await loadRecipeOrder()
        await refresh()
        isLoaded = true
        if !showedRows { logTiming("First rows", since: launch) }
        // 4. Everything else, side by side.
        async let groceriesLoaded: Void = loadGroceries()
        async let pantryLoaded: Void = loadPantry()
        _ = await (groceriesLoaded, pantryLoaded)
        // 5. Recipes changed elsewhere since the last launch.
        let state = signposter.beginInterval("Index check")
        do {
            let sync = try await library.syncIndex()
            pendingDownloads = sync.pending
            lastSynced = .now
            await apply(sync)
        } catch {
            errorMessage = "Could not update the recipes: \(error.localizedDescription)"
        }
        signposter.endInterval("Index check", state)
    }

    /// Steps 1 and 2 of the launch: shows the rows from the local index, then opens the stores.
    /// - Returns: whether the local rows were shown (and their timing logged).
    private func openDefaultStorageShowingLocalRows(launch: ContinuousClock.Instant) async -> Bool {
        // Bookmark resolution (iCloud) starts now and runs alongside the local search.
        let location = Task { try await Self.resolveLocation() }
        // 1. The local index and cached order: the list shows before iCloud is even reached.
        let firstRows = signposter.beginInterval("First rows")
        var showedRows = false
        let local = await Self.openLocalIndex()
        if let local {
            localRoot = local.localRoot
            if let order = local.order { recipeOrder = order }
            // Only if nothing was typed or filtered meanwhile (the launch search used neither).
            if !isSearching {
                rows = local.rows
                availableTags = local.tags
                isLoaded = true
                showedRows = true
            }
        }
        signposter.endInterval("First rows", firstRows)
        if showedRows { logTiming("First rows", since: launch) }
        // 2. The iCloud folder, groceries and pantry stores.
        storageOpening = Task { await openDefaultStorage(location: location, index: local?.index) }
        await storageOpening?.value
        return showedRows
    }
}
