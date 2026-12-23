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

    @ObservationIgnored private(set) var library: RecipeLibrary?
    @ObservationIgnored let thumbnails = ThumbnailCache()
    /// Recipes already read from disk, so opening one doesn't wait on iCloud.
    @ObservationIgnored private let recipes = RecipeCache()
    /// Recipes on screen, waiting to be read into `recipes` (newest last).
    @ObservationIgnored private var prefetchWanted: [UUID] = []
    @ObservationIgnored private var prefetchTask: Task<Void, Never>?
    /// Cooking timers started from recipe steps, shown app-wide in the timer tray.
    let timers: CookingTimers
    /// Checked-off steps and ingredients per recipe. In memory only: cleared on relaunch.
    private(set) var progress: [UUID: CookingProgress] = [:]
    /// The shopping list, saved to `Groceries/` after every change (changed lines only).
    private(set) var groceries = GroceryList()
    @ObservationIgnored private(set) var groceryStore: GroceryStore?
    /// Last pending grocery save; each save waits for the previous one so the newest list wins.
    @ObservationIgnored private var grocerySave: Task<Void, Never>?
    /// Everything at home, saved to `Pantry/` (only changed products are written).
    private(set) var pantry = Pantry()
    @ObservationIgnored private(set) var pantryStore: PantryStore?
    /// Last pending pantry write; each waits for the previous one so writes land in order.
    @ObservationIgnored private var pantrySave: Task<Void, Never>?
    /// Expiry notifications and their settings.
    let pantryReminders: PantryReminders
    /// Pinned recipes and the custom list order, saved to `RecipeOrder.json` (synced).
    private(set) var recipeOrder = RecipeOrder()
    @ObservationIgnored private(set) var orderStore: RecipeOrderStore?
    /// Last pending order save; each waits for the previous one so the newest arrangement wins.
    @ObservationIgnored private var orderSave: Task<Void, Never>?

    // MARK: Storage state

    /// `Application Support/Cookerz`: the index, and the data when no folder is picked.
    @ObservationIgnored private var localRoot: URL?
    /// The iCloud folder in use, or `nil` when the data is on this device only.
    private(set) var folderURL: URL?
    /// Set when a folder was picked but couldn't be opened (local data is shown instead).
    private(set) var folderProblem: String?
    /// A refresh from disk is running.
    private(set) var isSyncing = false
    /// Copying data while switching between local storage and an iCloud folder.
    private(set) var isSwitchingStorage = false
    private(set) var lastSynced: Date?
    /// Items iCloud is still downloading; they appear on a later refresh.
    private(set) var pendingDownloads = 0
    /// Bumped when a recipe changes on disk (another device), so an open detail view reloads.
    private(set) var recipeRevisions: [UUID: Int] = [:]

    // MARK: Links shared from other apps

    /// Shared links that couldn't be imported; the recipe list offers them one at a time.
    var failedSharedLinks: [URL] = []
    /// The recipe to open after importing shared links (set when exactly one was imported).
    var sharedRecipeToOpen: UUID?
    @ObservationIgnored private var isImportingSharedLinks = false

    @ObservationIgnored private let signposter = OSSignposter(subsystem: "alan.cookerz", category: "Performance")
    @ObservationIgnored private let logger = Logger(subsystem: "alan.cookerz", category: "Performance")

    init(
        library: RecipeLibrary?, groceryStore: GroceryStore? = nil, pantryStore: PantryStore? = nil,
        orderStore: RecipeOrderStore? = nil,
        timers: CookingTimers = CookingTimers(), pantryReminders: PantryReminders = PantryReminders()
    ) {
        self.library = library
        self.groceryStore = groceryStore
        self.pantryStore = pantryStore
        self.orderStore = orderStore
        self.timers = timers
        self.pantryReminders = pantryReminders
        timers.reportError = { [weak self] message in self?.errorMessage = message }
        pantryReminders.reportError = { [weak self] message in self?.errorMessage = message }
    }

    /// The app's model. Cheap: the storage is opened by `start()`, off the main thread,
    /// so the first frame never waits on disk, SQLite or iCloud.
    static func makeDefault() -> AppModel {
        let model = AppModel(library: nil)
        model.opensDefaultStorage = true
        return model
    }

    /// Set by `makeDefault()`: `start()` still has to find and open the storage.
    @ObservationIgnored private var opensDefaultStorage = false
    /// The running (or finished) startup. Unstructured, so a view's `.task` being cancelled
    /// can't cut it short and leave the list empty.
    @ObservationIgnored private var startTask: Task<Void, Never>?
    /// Opening the stores at launch (iCloud folder, groceries, pantry). The list is already
    /// showing from the local index meanwhile; recipe and image loads wait for this.
    @ObservationIgnored private var storageOpening: Task<Void, Never>?

    /// What the list needs at launch, all on this device: the search index and the last known order.
    private nonisolated struct LocalStart: Sendable {
        var localRoot: URL
        var index: SearchIndex
        var order: RecipeOrder?
        var rows: [RecipeSummary]
        var tags: [String]
    }

    /// Where the data lives, found off the main thread.
    private nonisolated struct Location: Sendable {
        var localRoot: URL
        var folder: URL?
        var problem: String?
    }

    /// The opened stores. A grocery or pantry failure must not take the recipes down with them.
    private nonisolated struct OpenedStores: Sendable {
        var library: RecipeLibrary?
        var orderStore: RecipeOrderStore?
        var groceryStore: GroceryStore?
        var pantryStore: PantryStore?
        var errors: [String] = []
    }

    /// Application Support, and the picked iCloud folder (bookmark resolution can be slow).
    @concurrent
    private nonisolated static func resolveLocation() async throws -> Location {
        let localRoot = try RecipeLibrary.defaultRootDirectory()
        do {
            return Location(localRoot: localRoot, folder: try StorageLocation.resolveFolder())
        } catch {
            // Keep the bookmark: the folder may come back (iCloud signed in again).
            return Location(localRoot: localRoot, problem: String(localized:
                "Couldn't open the iCloud folder (\(error.localizedDescription)). Showing the data saved on this device."))
        }
    }

    /// Opens the local index and runs the launch search (empty query, no filters) with the
    /// cached order. Never touches the iCloud folder, so the list can show at once.
    @concurrent
    private nonisolated static func openLocalIndex() async -> LocalStart? {
        guard let localRoot = try? RecipeLibrary.defaultRootDirectory(),
              let index = try? SearchIndex(fileURL: localRoot.appending(path: "Index/index.sqlite", directoryHint: .notDirectory)),
              let rows = try? await index.search(""),
              let tags = try? await index.allTags() else { return nil }
        let order = (try? Data(contentsOf: orderCacheURL(localRoot: localRoot)))
            .flatMap { try? JSONDecoder().decode(RecipeOrder.self, from: $0) }
        return LocalStart(localRoot: localRoot, index: index, order: order, rows: rows, tags: tags)
    }

    /// Local copy of `RecipeOrder.json`, read at launch before the iCloud folder is open.
    private nonisolated static func orderCacheURL(localRoot: URL) -> URL {
        localRoot.appending(path: "RecipeOrder.cache.json", directoryHint: .notDirectory)
    }

    /// Opens the recipe library, grocery list and pantry below `dataRoot` (SQLite, migrations,
    /// directory creation), off the main thread. `index`, when given, is reused instead of reopened.
    @concurrent
    private nonisolated static func openStores(dataRoot: URL, localRoot: URL, index: SearchIndex?) async -> OpenedStores {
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
    private func openStores(dataRoot: URL, index: SearchIndex? = nil) async {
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

    var filters: SearchFilters { SearchFilters(tags: selectedTags) }

    // MARK: Lifecycle

    /// The first search has finished, so an empty list really means "no recipes".
    private(set) var isLoaded = false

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
            // Bookmark resolution (iCloud) starts now and runs alongside the local search.
            let location = Task { try await Self.resolveLocation() }
            // 1. The local index and cached order: the list shows before iCloud is even reached.
            let firstRows = signposter.beginInterval("First rows")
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
            if !sync.isEmpty {
                for id in sync.changed + sync.removed {
                    thumbnails.remove(id)
                    recipes.remove(id)
                    recipeRevisions[id, default: 0] += 1
                }
                await refresh()
            }
        } catch {
            errorMessage = "Could not update the recipes: \(error.localizedDescription)"
        }
        signposter.endInterval("Index check", state)
    }

    /// Picks up what other devices changed: stats every file, then reads only the recipes,
    /// grocery lines and pantry products whose files changed since this device last saw them.
    /// Runs on pull-to-refresh and whenever the app comes back to the foreground.
    func syncFromDisk() async {
        guard hasStarted, !isSyncing, !isSwitchingStorage, let library else { return }
        isSyncing = true
        defer { isSyncing = false }
        // Let this device's own pending writes land first.
        await grocerySave?.value
        await pantrySave?.value
        await orderSave?.value
        await loadRecipeOrder()
        let state = signposter.beginInterval("Sync")
        var pending = 0
        do {
            let recipes = try await library.syncIndex()
            pending += recipes.pending
            if !recipes.isEmpty {
                for id in recipes.changed + recipes.removed {
                    thumbnails.remove(id)
                    self.recipes.remove(id)
                    recipeRevisions[id, default: 0] += 1
                }
                await refresh()
            }
        } catch {
            errorMessage = "Could not update the recipes: \(error.localizedDescription)"
        }
        if let groceryStore {
            let changes = await groceryStore.changes()
            pending += changes.pending
            if !changes.isEmpty { groceries.apply(changes) }
        }
        if let pantryStore {
            let changes = await pantryStore.changes()
            pending += changes.pending
            if !changes.isEmpty {
                pantry.apply(changes)
                pantryReminders.reschedule(for: pantry)
            }
        }
        signposter.endInterval("Sync", state)
        pendingDownloads = pending
        lastSynced = .now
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

    // MARK: Switching storage

    /// Starts using `picked` (from the folder picker): copies the current data into it
    /// (missing or older items only; the current copy stays as a backup), then reopens everything there.
    func useFolder(_ picked: URL) async {
        guard let localRoot, !isSwitchingStorage else { return }
        guard picked.startAccessingSecurityScopedResource() else {
            errorMessage = "Cookerz isn't allowed to open that folder."
            return
        }
        isSwitchingStorage = true
        defer { isSwitchingStorage = false }
        await grocerySave?.value
        await pantrySave?.value
        await orderSave?.value
        let source = folderURL ?? localRoot
        do {
            if source != picked {
                _ = try await Task.detached { try LibraryMerge.merge(from: source, into: picked) }.value
            }
            try StorageLocation.remember(picked)
        } catch {
            picked.stopAccessingSecurityScopedResource()
            errorMessage = "Could not use that folder: \(error.localizedDescription)"
            return
        }
        folderURL?.stopAccessingSecurityScopedResource()
        folderURL = picked
        folderProblem = nil
        await reopen(dataRoot: picked)
    }

    /// Stops using the iCloud folder: copies its data back to this device (missing or older
    /// items only), then reopens the local library. The folder itself is left untouched.
    func useLocal() async {
        guard let localRoot, !isSwitchingStorage else { return }
        isSwitchingStorage = true
        defer { isSwitchingStorage = false }
        await grocerySave?.value
        await pantrySave?.value
        await orderSave?.value
        if let folder = folderURL {
            do {
                _ = try await Task.detached { try LibraryMerge.merge(from: folder, into: localRoot) }.value
            } catch {
                errorMessage = "Could not copy the iCloud folder to this device: \(error.localizedDescription)"
                return
            }
        }
        StorageLocation.forget(folderURL)
        folderURL = nil
        folderProblem = nil
        await reopen(dataRoot: localRoot)
    }

    /// Swaps the stores and reloads everything from `dataRoot`.
    private func reopen(dataRoot: URL) async {
        // The switch holds `isSwitchingStorage`; let any running startup finish first.
        await startTask?.value
        // The on-device image copies belong to the folder being left.
        await library?.images?.removeAll()
        await openStores(dataRoot: dataRoot)
        groceries = GroceryList()
        pantry = Pantry()
        recipeOrder = RecipeOrder()
        rows = []
        thumbnails.removeAll()
        recipes.removeAll()
        prefetchWanted = []
        recipeRevisions = [:]
        isLoaded = false
        startTask = nil
        await start()
    }

    // MARK: Recipes

    /// The recipe, from memory when it was already read (opened or prefetched).
    func load(_ id: UUID) async throws -> Recipe {
        if let cached = recipes.recipe(for: id) { return cached }
        if library == nil { await storageOpening?.value }
        guard let library else { throw CocoaError(.fileNoSuchFile) }
        let revision = recipeRevisions[id]
        let recipe = try await library.load(id)
        // Not cached if it changed on disk while reading (the copy may be the old one).
        if recipeRevisions[id] == revision { recipes.insert(recipe) }
        return recipe
    }

    /// Reads a recipe shown in the list into memory, so tapping it opens instantly.
    /// One at a time, newest request first, so the reads never crowd out the rest of the app.
    func prefetch(_ id: UUID) {
        guard recipes.recipe(for: id) == nil, !prefetchWanted.contains(id) else { return }
        prefetchWanted.append(id)
        guard prefetchTask == nil else { return }
        prefetchTask = Task(priority: .utility) {
            // Never before the first index check: that read already finds what changed.
            await startTask?.value
            while let next = prefetchWanted.popLast() {
                guard recipes.recipe(for: next) == nil else { continue }
                _ = try? await load(next)
                // Copies the photo to the device (iCloud folder), so opening it never waits on iCloud.
                _ = await library?.imageURL(for: next, .photo)
            }
            prefetchTask = nil
        }
    }

    /// The row scrolled away before its recipe was read.
    func cancelPrefetch(_ id: UUID) {
        prefetchWanted.removeAll { $0 == id }
    }

    /// Logs how long something took, in the Xcode console ("Performance" category).
    func logTiming(_ name: String, since start: ContinuousClock.Instant) {
        let elapsed = ContinuousClock.now - start
        let ms = Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000
        logger.info("\(name, privacy: .public): \(ms, format: .fixed(precision: 1), privacy: .public) ms")
    }

    func save(_ recipe: Recipe, photo: PhotoChange = .keep) async throws {
        guard let library else { throw CocoaError(.fileWriteUnknown) }
        let isNew = (try? await library.load(recipe.id)) == nil
        try await library.save(recipe, photo: photo)
        recipes.insert(recipe)
        if case .keep = photo {} else { thumbnails.remove(recipe.id) }
        if isNew { await placeOnTop(recipe.id) }
        await refresh()
    }

    /// Imports the links queued by the share extension (iPhone): each page's recipe and photo
    /// are saved; links that fail go to `failedSharedLinks`. Runs at launch and on every return
    /// to the foreground; does nothing when the queue is empty.
    func importSharedLinks() async {
        guard !isImportingSharedLinks, let queue = PendingLinks.shared(), !queue.isEmpty else { return }
        isImportingSharedLinks = true
        defer { isImportingSharedLinks = false }
        await start()
        guard library != nil else { return }
        var imported: [UUID] = []
        for url in queue.takeAll() {
            do {
                let result = try await WebRecipeImporter.importRecipe(from: url)
                try await save(result.recipe, photo: result.images.map { .replace($0) } ?? .keep)
                imported.append(result.recipe.id)
            } catch {
                logger.info("Shared link failed: \(error.localizedDescription, privacy: .public)")
                failedSharedLinks.append(url)
            }
        }
        if imported.count == 1 { sharedRecipeToOpen = imported[0] }
    }

    func delete(_ id: UUID) async {
        guard let library else { return }
        do {
            try await library.delete(id)
            thumbnails.remove(id)
            recipes.remove(id)
            updateRecipeOrder { $0.remove(id) }
        } catch {
            errorMessage = "Could not delete the recipe: \(error.localizedDescription)"
        }
        await refresh()
    }

    // MARK: Pinning and order

    /// Searching or filtering: results are ranked by relevance and can't be rearranged.
    var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !selectedTags.isEmpty
    }

    /// The rows split into the pinned section and the rest: the custom order normally,
    /// relevance (pinned matches first) while searching.
    var arrangedRows: (pinned: [RecipeSummary], others: [RecipeSummary]) {
        isSearching ? recipeOrder.pinnedFirst(rows) : recipeOrder.arrange(rows)
    }

    func isPinned(_ id: UUID) -> Bool {
        recipeOrder.isPinned(id)
    }

    func setPinned(_ isPinned: Bool, _ id: UUID) {
        updateRecipeOrder { $0.setPinned(isPinned, id) }
        // Unpinned: back to the very top of the list (above recipes never moved, too).
        if !isPinned { Task { await placeOnTop(id) } }
    }

    func movePinnedRecipes(fromOffsets source: IndexSet, toOffset destination: Int) {
        guard !isSearching else { return }
        let shown = arrangedRows.pinned.map(\.id)
        updateRecipeOrder { $0.movePinned(shown, fromOffsets: source, toOffset: destination) }
    }

    func moveOtherRecipes(fromOffsets source: IndexSet, toOffset destination: Int) {
        guard !isSearching else { return }
        let shown = arrangedRows.others.map(\.id)
        updateRecipeOrder { $0.moveOthers(shown, fromOffsets: source, toOffset: destination) }
    }

    /// Puts a recipe (new, or just unpinned) at the top of the list, below the pinned ones.
    private func placeOnTop(_ id: UUID) async {
        guard let library, let all = try? await library.search("") else { return }
        let others = recipeOrder.arrange(all).others.map(\.id)
        updateRecipeOrder { $0.placeNew(id, shownOthers: others) }
    }

    private func loadRecipeOrder() async {
        guard let orderStore else { return }
        do {
            let loaded = try await orderStore.load()
            if loaded != recipeOrder {
                recipeOrder = loaded
                cacheRecipeOrder()
            }
        } catch {
            errorMessage = "Could not read the recipe order: \(error.localizedDescription)"
        }
    }

    /// Keeps the local copy read at launch in step (written in the background; losing it only
    /// means one launch shows the previous order until the synced file is read).
    private func cacheRecipeOrder() {
        guard let localRoot, let data = try? JSONEncoder().encode(recipeOrder) else { return }
        let url = Self.orderCacheURL(localRoot: localRoot)
        Task.detached(priority: .utility) { try? data.write(to: url, options: .atomic) }
    }

    /// Applies a change, then saves the arrangement in the background, after any earlier save.
    private func updateRecipeOrder(_ change: (inout RecipeOrder) -> Void) {
        change(&recipeOrder)
        cacheRecipeOrder()
        guard let orderStore else { return }
        let snapshot = recipeOrder
        orderSave = Task { [previous = orderSave] in
            await previous?.value
            do {
                try await orderStore.save(snapshot)
            } catch {
                errorMessage = "Could not save the recipe order: \(error.localizedDescription)"
            }
        }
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
    /// This is the single entry point for recipes. Lines store the full need; what the pantry
    /// already covers is subtracted when the list is shown (`GroceryItem.need(given:)`).
    /// - Returns: the number of ingredients added.
    @discardableResult
    func addToGroceries(_ recipe: Recipe) -> Int {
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

    // MARK: Pantry

    /// Inserts or replaces a product (after editing it).
    func savePantryProduct(_ product: PantryProduct) {
        pantry.upsert(product)
        persistPantry(saving: [product])
    }

    func deletePantryProduct(_ id: PantryProduct.ID) {
        pantry.remove(id)
        persistPantry(deleting: id)
    }

    /// Adds a pack to the product matching `name` (or a new product).
    func addPantryBatch(name: String, quantity: Double?, unit: String?, expiresOn: PantryDay?) {
        guard let product = pantry.addBatch(name: name, quantity: quantity, unit: unit,
                                            expiresOn: expiresOn, now: Recipe.timestamp()) else { return }
        persistPantry(saving: [product])
    }

    /// Puts products on the grocery list, skipping those already there (unchecked).
    /// - Returns: how many were added.
    @discardableResult
    func addToGroceries(_ products: [PantryProduct]) -> Int {
        updateGroceries { list in
            products.reduce(0) { count, product in
                guard !list.containsUnchecked(named: product.name), list.addManual(product.name) else { return count }
                return count + 1
            }
        }
    }

    /// Moves bought grocery lines into the pantry: each becomes a pack, then leaves the list.
    func putAway(_ lines: [PutAwayLine]) {
        var changed: [PantryProduct.ID] = []
        let now = Recipe.timestamp()
        for line in lines {
            guard let product = pantry.addBatch(name: line.name, quantity: line.quantity, unit: line.unit,
                                                expiresOn: line.expiresOn, now: now) else { continue }
            if !changed.contains(product.id) { changed.append(product.id) }
        }
        persistPantry(saving: changed.compactMap { pantry.product(id: $0) })
        updateGroceries { list in
            for line in lines { list.remove(line.groceryID) }
        }
    }

    /// Subtracts what was used from the pantry and clears the recipe's checkmarks.
    func finishCooking(recipeID: UUID, deductions: [PantryDeduction]) {
        persistPantry(saving: pantry.apply(deductions))
        resetProgress(for: recipeID)
    }

    private func loadPantry() async {
        guard let pantryStore else { return }
        do {
            pantry = Pantry(products: try await pantryStore.loadAll())
        } catch {
            errorMessage = "Could not open the pantry: \(error.localizedDescription)"
        }
        pantryReminders.reschedule(for: pantry)
    }

    /// Writes changed products in the background, after any earlier write, and refreshes reminders.
    private func persistPantry(saving products: [PantryProduct] = [], deleting id: PantryProduct.ID? = nil) {
        pantryReminders.reschedule(for: pantry)
        guard let pantryStore, !products.isEmpty || id != nil else { return }
        pantrySave = Task { [previous = pantrySave] in
            await previous?.value
            do {
                try await pantryStore.save(products)
                if let id { try await pantryStore.delete(id) }
            } catch {
                errorMessage = "Could not save the pantry: \(error.localizedDescription)"
            }
        }
    }

    // MARK: Images

    /// List thumbnail, decoded off the main actor at display size and cached.
    func thumbnail(for id: UUID, maxPixelSize: Int) async -> CGImage? {
        if let cached = thumbnails.image(for: id) { return cached }
        if library == nil { await storageOpening?.value }
        // The on-device copy when the data is in an iCloud folder (copied on first display).
        guard let library, let url = await library.imageURL(for: id, .thumbnail) else { return nil }
        let image = await ImageProcessor.loadImage(at: url, maxPixelSize: maxPixelSize)
        if let image { thumbnails.insert(image, for: id) }
        return image
    }

    /// Detail photo (not cached: only one is on screen at a time).
    func photo(for id: UUID) async -> CGImage? {
        if library == nil { await storageOpening?.value }
        guard let library, let url = await library.imageURL(for: id, .photo) else { return nil }
        return await ImageProcessor.loadImage(at: url, maxPixelSize: ImageProcessor.photoMaxPixelSize)
    }
}

/// A bought grocery line on its way to the pantry (edited in the Put Away sheet).
struct PutAwayLine {
    var groceryID: GroceryItem.ID
    var name: String
    var quantity: Double?
    var unit: String?
    var expiresOn: PantryDay?
}

/// What the cook has checked off in one recipe: steps done, ingredients no longer needed.
/// Indices refer to the recipe as stored (scaling doesn't change them; editing may).
struct CookingProgress: Equatable {
    var doneSteps: Set<Int> = []
    var doneIngredients: Set<IngredientRef> = []

    var isEmpty: Bool { doneSteps.isEmpty && doneIngredients.isEmpty }
}

/// Recipes read from disk, kept in memory so reopening (or opening a prefetched one) is instant.
/// Entries are dropped on save, delete, and when a refresh finds the file changed.
final class RecipeCache {
    private final class Entry {
        let recipe: Recipe
        init(_ recipe: Recipe) { self.recipe = recipe }
    }

    private let cache = NSCache<NSUUID, Entry>()

    init(countLimit: Int = 200) {
        cache.countLimit = countLimit
    }

    func recipe(for id: UUID) -> Recipe? {
        cache.object(forKey: id as NSUUID)?.recipe
    }

    func insert(_ recipe: Recipe) {
        cache.setObject(Entry(recipe), forKey: recipe.id as NSUUID)
    }

    func remove(_ id: UUID) {
        cache.removeObject(forKey: id as NSUUID)
    }

    func removeAll() {
        cache.removeAllObjects()
    }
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
