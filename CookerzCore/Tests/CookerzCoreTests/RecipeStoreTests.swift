import Foundation
import Testing
@testable import CookerzCore

@Suite("RecipeStore")
struct RecipeStoreTests {
    let temp: TemporaryDirectory
    let store: RecipeStore

    init() throws {
        temp = try TemporaryDirectory()
        store = try RecipeStore(directory: temp.appending("Recipes"))
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    @Test func saveAndLoadRoundTrip() async throws {
        let recipe = RecipeModelTests.sample()
        try await store.save(recipe)
        let loaded = try await store.load(recipe.id)
        #expect(loaded == recipe)
        #expect(exists(store.recipeURL(for: recipe.id)))
    }

    @Test func folderLayout() async throws {
        let recipe = RecipeModelTests.sample()
        let images = RecipeImages(thumbnail: Data([1, 2, 3]), photo: Data([4, 5, 6]))
        try await store.save(recipe, photo: .replace(images))

        let folder = store.folderURL(for: recipe.id)
        #expect(folder.lastPathComponent == recipe.id.uuidString)
        #expect(folder.deletingLastPathComponent().lastPathComponent == "Recipes")
        #expect(try Data(contentsOf: folder.appending(path: "thumb.heic")) == images.thumbnail)
        #expect(try Data(contentsOf: folder.appending(path: "photo.heic")) == images.photo)
    }

    @Test func keepAndRemovePhoto() async throws {
        var recipe = RecipeModelTests.sample()
        try await store.save(recipe, photo: .replace(RecipeImages(thumbnail: Data([1]), photo: Data([2]))))

        recipe.title = "Renamed"
        try await store.save(recipe, photo: .keep)
        #expect(exists(store.thumbnailURL(for: recipe.id)))
        #expect(try await store.load(recipe.id).title == "Renamed")

        try await store.save(recipe, photo: .remove)
        #expect(!exists(store.thumbnailURL(for: recipe.id)))
        #expect(!exists(store.photoURL(for: recipe.id)))
        // Removing again is not an error.
        try await store.save(recipe, photo: .remove)
    }

    @Test func deleteRemovesFolder() async throws {
        let recipe = RecipeModelTests.sample()
        try await store.save(recipe)
        try await store.delete(recipe.id)
        #expect(!exists(store.folderURL(for: recipe.id)))
        await #expect(throws: RecipeStoreError.notFound(recipe.id)) {
            try await store.load(recipe.id)
        }
        // Deleting a missing recipe is not an error.
        try await store.delete(recipe.id)
    }

    @Test func loadAllSkipsCorruptAndForeignEntries() async throws {
        let good = RecipeModelTests.sample()
        try await store.save(good)

        // Corrupt recipe.json.
        let badID = UUID()
        let badFolder = store.folderURL(for: badID)
        try FileManager.default.createDirectory(at: badFolder, withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: badFolder.appending(path: "recipe.json"))

        // Folder without recipe.json (interrupted write) and a non-UUID folder.
        try FileManager.default.createDirectory(at: store.folderURL(for: UUID()), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: store.directory.appending(path: "notes"), withIntermediateDirectories: true)

        let (recipes, failures) = await store.loadAll()
        #expect(recipes.map(\.recipe) == [good])
        #expect(failures.count == 2)
    }

    @Test func folderNameWinsOverJSONIdentifier() async throws {
        let recipe = RecipeModelTests.sample()
        try await store.save(recipe)
        let copyID = UUID()
        try FileManager.default.copyItem(at: store.folderURL(for: recipe.id), to: store.folderURL(for: copyID))
        #expect(try await store.load(copyID).id == copyID)
    }

    @Test func fingerprintTracksCountAndModification() async throws {
        #expect(await store.fingerprint() == StoreFingerprint(count: 0, latestModification: nil))

        var recipe = RecipeModelTests.sample()
        let first = try await store.save(recipe)
        try await store.save(Recipe(title: "Other"))
        let afterTwo = await store.fingerprint()
        #expect(afterTwo.count == 2)
        #expect(afterTwo.latestModification.map { $0 >= first } == true)

        try await Task.sleep(for: .milliseconds(20))
        recipe.title = "Edited"
        let edited = try await store.save(recipe)
        #expect(await store.fingerprint() == StoreFingerprint(count: 2, latestModification: edited))
    }

    @Test func deleteAll() async throws {
        try await store.save(Recipe(title: "A"))
        try await store.save(Recipe(title: "B"))
        try await store.deleteAll()
        #expect(await store.fingerprint().count == 0)
    }
}
