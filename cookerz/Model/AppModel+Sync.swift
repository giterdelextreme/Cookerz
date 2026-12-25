import CookerzCore
import Foundation
import os

extension AppModel {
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
            let sync = try await library.syncIndex()
            pending += sync.pending
            await apply(sync)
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

    /// Forgets the cached copies of recipes changed or removed on disk (so open detail views
    /// reload), then re-runs the search when anything changed.
    func apply(_ sync: IndexSync) async {
        guard !sync.isEmpty else { return }
        for id in sync.changed + sync.removed {
            thumbnails.remove(id)
            recipes.remove(id)
            recipeRevisions[id, default: 0] += 1
        }
        await refresh()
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
}
