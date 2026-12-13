#if DEBUG
import Foundation
import Testing
@testable import CookerzCore

@Suite("RecipeGenerator")
struct RecipeGeneratorTests {

    @Test func isDeterministicPerSeed() {
        let a = RecipeGenerator(seed: 7).recipe(3)
        let b = RecipeGenerator(seed: 7).recipe(3)
        #expect(a.title == b.title)
        #expect(a.ingredients == b.ingredients)
        #expect(a.tags == b.tags)
        #expect(a.id != b.id)
    }

    @Test func generatesPlausibleRecipes() {
        let generator = RecipeGenerator()
        for index in 0..<200 {
            let recipe = generator.recipe(index)
            #expect(!recipe.title.isEmpty)
            #expect((4...12).contains(recipe.ingredients.count))
            #expect((3...8).contains(recipe.steps.count))
            #expect((1...4).contains(recipe.tags.count))
            #expect(recipe.servings != nil)
        }
    }

    @Test func seedsStoreAndIndex() async throws {
        let temp = try TemporaryDirectory()
        let library = try RecipeLibrary(rootDirectory: temp.url)
        try await RecipeGenerator().seed(count: 120, into: library)

        #expect(await library.store.fingerprint().count == 120)
        #expect(try await library.search("").count == 120)
        #expect(try await library.rebuildIndexIfStale() == false)

        let first = try #require(try await library.search("").first)
        #expect(FileManager.default.fileExists(atPath: library.store.thumbnailURL(for: first.id).path(percentEncoded: false)))
    }
}
#endif
