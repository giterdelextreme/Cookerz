import CookerzCore
import CoreGraphics
import Foundation
import os

extension AppModel {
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
        guard !isPinned else {
            updateRecipeOrder { $0.setPinned(true, id) }
            return
        }
        // Unpinned: back to the very top of the list (above recipes never moved, too).
        guard !isSearching else {
            updateRecipeOrder { $0.setPinned(false, id) }
            // Not every recipe is shown while searching: place it against the full list.
            Task { await placeOnTop(id) }
            return
        }
        // Every recipe is shown, so it goes to the top in the same change (one animation).
        let others = arrangedRows.others.map(\.id)
        updateRecipeOrder { order in
            order.setPinned(false, id)
            order.placeNew(id, shownOthers: others)
        }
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

    func loadRecipeOrder() async {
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
