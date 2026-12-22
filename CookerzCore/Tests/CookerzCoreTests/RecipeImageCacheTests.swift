import Foundation
import Testing
@testable import CookerzCore

@Suite("RecipeImageCache")
struct RecipeImageCacheTests {
    let local: TemporaryDirectory
    let folder: TemporaryDirectory
    /// This device, with its data in `folder` (as with a picked iCloud folder).
    let library: RecipeLibrary

    init() throws {
        local = try TemporaryDirectory()
        folder = try TemporaryDirectory()
        library = try RecipeLibrary(dataRoot: folder.url, localRoot: local.url)
    }

    private static let images = RecipeImages(thumbnail: Data([1, 2]), photo: Data([3, 4]))

    private var cache: RecipeImageCache {
        get throws { try #require(library.images) }
    }

    private func contents(_ url: URL?) throws -> Data {
        try Data(contentsOf: try #require(url))
    }

    @Test func localDataIsNotCached() async throws {
        let root = try TemporaryDirectory()
        let localOnly = try RecipeLibrary(rootDirectory: root.url)
        #expect(localOnly.images == nil)

        let recipe = RecipeModelTests.sample()
        try await localOnly.save(recipe, photo: .replace(Self.images))
        #expect(await localOnly.imageURL(for: recipe.id, .thumbnail) == localOnly.store.thumbnailURL(for: recipe.id))
        #expect(!FileManager.default.fileExists(atPath: RecipeLibrary.imageCacheDirectory(localRoot: root.url).path(percentEncoded: false)))
    }

    @Test func cacheIsExcludedFromBackup() throws {
        let values = try cache.directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    @Test func savedImagesAreServedFromTheCache() async throws {
        let recipe = RecipeModelTests.sample()
        try await library.save(recipe, photo: .replace(Self.images))

        let thumbnail = await library.imageURL(for: recipe.id, .thumbnail)
        let photo = await library.imageURL(for: recipe.id, .photo)
        #expect(thumbnail == (try cache.cachedURL(for: recipe.id, .thumbnail)))
        #expect(try contents(thumbnail) == Self.images.thumbnail)
        #expect(try contents(photo) == Self.images.photo)
    }

    @Test func imagesFromTheFolderAreCopiedOnce() async throws {
        // Written by another device: straight into the folder, not through this library.
        let recipe = RecipeModelTests.sample()
        try await library.store.save(recipe, photo: .replace(Self.images))
        let cached = try cache.cachedURL(for: recipe.id, .thumbnail)
        #expect(!FileManager.default.fileExists(atPath: cached.path(percentEncoded: false)))

        #expect(await library.imageURL(for: recipe.id, .thumbnail) == cached)
        #expect(try contents(cached) == Self.images.thumbnail)

        // Later reads never touch the folder again.
        try FileManager.default.removeItem(at: library.store.thumbnailURL(for: recipe.id))
        #expect(await library.imageURL(for: recipe.id, .thumbnail) == cached)
    }

    @Test func missingImageIsNil() async throws {
        let recipe = RecipeModelTests.sample()
        try await library.save(recipe)
        #expect(await library.imageURL(for: recipe.id, .thumbnail) == nil)
        #expect(await library.imageURL(for: recipe.id, .photo) == nil)
    }

    @Test func removingOrDeletingDropsTheCopies() async throws {
        let recipe = RecipeModelTests.sample()
        try await library.save(recipe, photo: .replace(Self.images))
        try await library.save(recipe, photo: .remove)
        #expect(await library.imageURL(for: recipe.id, .thumbnail) == nil)

        try await library.save(recipe, photo: .replace(Self.images))
        try await library.delete(recipe.id)
        #expect(await library.imageURL(for: recipe.id, .photo) == nil)
    }

    @Test func syncDropsCopiesOfRecipesChangedElsewhere() async throws {
        let recipe = RecipeModelTests.sample()
        let other = SearchIndexTests.soup
        try await library.save(recipe, photo: .replace(Self.images))
        try await library.save(other, photo: .replace(Self.images))

        // Another device replaces the photo of `recipe` only.
        try await Task.sleep(for: .milliseconds(20))
        let newImages = RecipeImages(thumbnail: Data([9]), photo: Data([8]))
        try await library.store.save(recipe, photo: .replace(newImages))
        #expect(try await library.syncIndex().changed == [recipe.id])

        #expect(try contents(await library.imageURL(for: recipe.id, .thumbnail)) == newImages.thumbnail)
        #expect(try contents(await library.imageURL(for: recipe.id, .photo)) == newImages.photo)
        // Unchanged recipes keep their copies.
        #expect(await library.imageURL(for: other.id, .thumbnail) == (try cache.cachedURL(for: other.id, .thumbnail)))
    }

    @Test func removeAllEmptiesTheCache() async throws {
        let recipe = RecipeModelTests.sample()
        try await library.save(recipe, photo: .replace(Self.images))
        try await cache.removeAll()
        #expect(!FileManager.default.fileExists(atPath: try cache.cachedURL(for: recipe.id, .thumbnail).path(percentEncoded: false)))
        // Still readable: copied again from the folder.
        #expect(try contents(await library.imageURL(for: recipe.id, .thumbnail)) == Self.images.thumbnail)
    }
}
