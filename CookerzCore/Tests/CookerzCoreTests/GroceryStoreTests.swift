import Foundation
import Testing
@testable import CookerzCore

@Suite("GroceryStore")
struct GroceryStoreTests {
    private let temp: TemporaryDirectory
    private let cake = UUID()

    init() throws {
        temp = try TemporaryDirectory()
    }

    private func makeStore() throws -> GroceryStore {
        try GroceryStore(
            directory: RecipeLibrary.groceriesDirectory(root: temp.url),
            legacyFileURL: RecipeLibrary.legacyGroceryListURL(root: temp.url)
        )
    }

    private func sampleList() -> GroceryList {
        var list = GroceryList()
        list.add([Ingredient(quantity: 2, unit: "tbsp", name: "oil"), Ingredient(name: "eggs")], fromRecipe: cake, title: "Cake")
        list.addManual("soap")
        list.toggle(list.items[1].id, now: Recipe.timestamp())
        return list
    }

    @Test func roundTripKeepsOrder() async throws {
        #expect(try await makeStore().load() == GroceryList())
        let list = sampleList()
        try await makeStore().save(list)
        let loaded = try await makeStore().load()
        #expect(loaded == list)
        #expect(loaded.items.map(\.position) == [1, 2, 3])
    }

    @Test func savingWritesOnlyChangedLines() async throws {
        let store = try makeStore()
        var list = sampleList()
        try await store.save(list)
        let soap = RecipeLibrary.groceriesDirectory(root: temp.url).appending(path: "\(list.items[2].id.uuidString).json")
        let before = try FileAccess(coordinated: false).modificationDate(of: soap)
        try await Task.sleep(for: .milliseconds(20))
        list.toggle(list.items[0].id, now: Recipe.timestamp())
        list.remove(list.items[1].id)
        try await store.save(list)
        #expect(try FileAccess(coordinated: false).modificationDate(of: soap) == before)
        #expect(try await makeStore().load() == list)
    }

    @Test func concurrentEditsOnTwoDevicesBothSurvive() async throws {
        let phoneA = try makeStore()
        let phoneB = try makeStore()
        var listA = sampleList()
        try await phoneA.save(listA)
        var listB = try await phoneB.load()

        try await Task.sleep(for: .milliseconds(20))
        // A checks off oil; B adds milk (B's list still has oil unchecked).
        listA.toggle(listA.items[0].id, now: Recipe.timestamp())
        try await phoneA.save(listA)
        listB.addManual("milk")
        try await phoneB.save(listB)

        let changesForA = await phoneA.changes()
        #expect(changesForA.upserted.map(\.name) == ["milk"])
        listA.apply(changesForA)
        let changesForB = await phoneB.changes()
        #expect(changesForB.upserted.map(\.name) == ["oil"])
        listB.apply(changesForB)

        #expect(listA == listB)
        #expect(listA.items.map(\.name) == ["oil", "eggs", "soap", "milk"])
        #expect(listA.items[0].isChecked)
        #expect(try await makeStore().load() == listA)
    }

    @Test func removalElsewhereIsReported() async throws {
        let phoneA = try makeStore()
        let phoneB = try makeStore()
        var list = sampleList()
        try await phoneA.save(list)
        _ = try await phoneB.load()
        let soap = list.items[2].id
        list.remove(soap)
        try await phoneA.save(list)
        #expect(await phoneB.changes().removed == [soap])
    }

    @Test func migratesTheOldSingleFileOnce() async throws {
        var legacy = sampleList()
        for index in legacy.items.indices { legacy.items[index].position = 0 }
        let legacyURL = RecipeLibrary.legacyGroceryListURL(root: temp.url)
        // The old format had no positions.
        var json = String(decoding: try Recipe.makeEncoder().encode(legacy), as: UTF8.self)
        json = json.replacingOccurrences(of: "\"position\" : 0,", with: "")
        try Data(json.utf8).write(to: legacyURL)

        let loaded = try await makeStore().load()
        #expect(loaded.items.map(\.id) == legacy.items.map(\.id))
        #expect(loaded.items.map(\.position) == [1, 2, 3])
        #expect(!FileManager.default.fileExists(atPath: legacyURL.path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: legacyURL.path(percentEncoded: false) + ".migrated"))
    }
}

@Suite("Sync")
struct SyncTests {
    @Test func manifestDiff() {
        let (a, b, c, d) = (UUID(), UUID(), UUID(), UUID())
        let old = Date(timeIntervalSinceReferenceDate: 1)
        let new = Date(timeIntervalSinceReferenceDate: 2)
        let result = ManifestDiff.diff(
            current: [a: .present(modificationDate: old), b: .present(modificationDate: new), c: .pending],
            manifest: [a: old, b: old, c: old, d: old]
        )
        #expect(result.changed == [b])
        #expect(result.removed == [d])
        #expect(result.pending == 1)

        let fresh = ManifestDiff.diff(current: [a: .present(modificationDate: old), c: .pending], manifest: [:])
        #expect(fresh.changed == [a])
        #expect(fresh.removed.isEmpty)
    }

    @Test func mergeCopiesMissingAndNewerOnly() async throws {
        let local = try TemporaryDirectory()
        let shared = try TemporaryDirectory()
        let mine = try RecipeLibrary(rootDirectory: local.url)
        let theirs = try RecipeLibrary(rootDirectory: shared.url)

        // Both have the pasta; theirs is newer. Only I have the soup, with a photo.
        try await mine.save(SearchIndexTests.pasta)
        try await mine.save(SearchIndexTests.soup, photo: .replace(RecipeImages(thumbnail: Data([1]), photo: Data([2]))))
        try await Task.sleep(for: .milliseconds(20))
        var theirPasta = SearchIndexTests.pasta
        theirPasta.title = "Their pasta"
        try await theirs.save(theirPasta)

        let myGroceries = try GroceryStore(directory: RecipeLibrary.groceriesDirectory(root: local.url))
        var list = GroceryList()
        list.addManual("soap")
        try await myGroceries.save(list)

        let summary = try LibraryMerge.merge(from: local.url, into: shared.url)
        #expect(summary == LibraryMerge.Summary(recipes: 1, groceries: 1, pantry: 0))
        #expect(try await theirs.load(SearchIndexTests.pasta.id).title == "Their pasta")
        #expect(try await theirs.load(SearchIndexTests.soup.id) == SearchIndexTests.soup)
        #expect(try Data(contentsOf: theirs.store.thumbnailURL(for: SearchIndexTests.soup.id)) == Data([1]))
        #expect(try await theirs.syncIndex().changed == [SearchIndexTests.soup.id])
        let sharedGroceries = try GroceryStore(directory: RecipeLibrary.groceriesDirectory(root: shared.url))
        #expect(try await sharedGroceries.load() == list)

        // The source is untouched, and merging again copies nothing.
        #expect(try await mine.load(SearchIndexTests.pasta.id) == SearchIndexTests.pasta)
        #expect(try LibraryMerge.merge(from: local.url, into: shared.url).total == 0)
    }
}
