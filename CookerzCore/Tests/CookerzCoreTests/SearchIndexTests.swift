import Foundation
import Testing
@testable import CookerzCore

@Suite("SearchIndex")
struct SearchIndexTests {
    let temp: TemporaryDirectory
    let index: SearchIndex

    init() throws {
        temp = try TemporaryDirectory()
        index = try SearchIndex(fileURL: temp.appending("Index/index.sqlite"))
    }

    static let pasta = Recipe(
        title: "Tomato pasta",
        summary: "Quick weeknight dinner",
        ingredients: [Ingredient(quantity: 200, unit: "g", name: "spaghetti"),
                      Ingredient(quantity: 4, name: "tomatoes", note: "ripe")],
        steps: ["Boil the water", "Simmer the sauce"],
        prepMinutes: 5, cookMinutes: 15, servings: 2,
        tags: ["Pasta", "quick", "vegetarian"]
    )
    static let soup = Recipe(
        title: "Crème de potiron",
        summary: "Velvety pumpkin soup",
        ingredients: [Ingredient(quantity: 1, unit: "kg", name: "potiron"),
                      Ingredient(quantity: 2, unit: "dl", name: "crème")],
        steps: ["Roast the pumpkin with tomato paste"],
        cookMinutes: 40,
        tags: ["soup", "vegetarian"]
    )
    static let steak = Recipe(
        title: "Steak frites",
        summary: "Bistro classic with a tomato salad",
        ingredients: [Ingredient(quantity: 2, name: "steaks"), Ingredient(quantity: 500, unit: "g", name: "potatoes")],
        tags: ["meat", "Quick"]
    )

    private func indexAll() async throws {
        for recipe in [Self.pasta, Self.soup, Self.steak] {
            try await index.index(recipe, modificationDate: recipe.updatedAt)
        }
    }

    private func titles(_ query: String, tags: Set<String> = []) async throws -> [String] {
        try await index.search(query, filters: SearchFilters(tags: tags)).map(\.title)
    }

    // MARK: Query parsing

    @Test func matchExpressionQuotesPrefixTerms() {
        #expect(SearchIndex.matchExpression(for: "tom pas") == #""tom"* "pas"*"#)
        #expect(SearchIndex.matchExpression(for: #"  "AND" (x) NEAR* -y  "#) == #""AND"* "x"* "NEAR"* "y"*"#)
        #expect(SearchIndex.matchExpression(for: "   ") == nil)
        #expect(SearchIndex.matchExpression(for: "*\"()") == nil)
    }

    // MARK: Search

    @Test func emptyQueryListsAlphabetically() async throws {
        try await indexAll()
        #expect(try await titles("") == ["Crème de potiron", "Steak frites", "Tomato pasta"])
    }

    @Test func prefixMatchingAsYouType() async throws {
        try await indexAll()
        #expect(try await titles("spag") == ["Tomato pasta"])
        // Pasta's title ranks first; the soup matches too ("tomato paste" in its steps).
        #expect(try await titles("tom pas") == ["Tomato pasta", "Crème de potiron"])
        #expect(try await titles("potir") == ["Crème de potiron"])
    }

    @Test func diacriticsAndCaseAreIgnored() async throws {
        try await indexAll()
        #expect(try await titles("CREME") == ["Crème de potiron"])
        #expect(try await titles("crè") == ["Crème de potiron"])
    }

    @Test func titleMatchesRankAboveOtherFields() async throws {
        try await indexAll()
        // "tomato" is in pasta's title, soup's steps, steak's summary.
        let results = try await titles("tomato")
        #expect(results.first == "Tomato pasta")
        #expect(Set(results) == ["Tomato pasta", "Crème de potiron", "Steak frites"])
        // Summary outranks steps.
        #expect(results == ["Tomato pasta", "Steak frites", "Crème de potiron"])
    }

    @Test func stepMarkupIsIndexedAsDisplayedText() async throws {
        let ribs = Recipe(
            title: "Ribs",
            ingredientGroups: [IngredientGroup(name: "Glaze", ingredients: [Ingredient(name: "honey")])],
            steps: ["Brush with @{Glaze/honey} and @{smoked paprika}"]
        )
        try await index.index(ribs, modificationDate: ribs.updatedAt)
        #expect(try await titles("honey") == ["Ribs"])
        #expect(try await titles("smoked paprika") == ["Ribs"])
        // The group prefix inside the markup is not shown, so it is not searchable.
        #expect(try await titles("glaze") == [])
    }

    @Test func punctuationNeverBreaksTheQuery() async throws {
        try await indexAll()
        #expect(try await titles(#"tomato" (pasta*"#).first == "Tomato pasta")
        #expect(try await titles("NEAR(") == [])
    }

    // MARK: Filters

    @Test func tagFilterRequiresAllTagsCaseInsensitively() async throws {
        try await indexAll()
        #expect(try await titles("", tags: ["vegetarian"]) == ["Crème de potiron", "Tomato pasta"])
        #expect(try await titles("", tags: ["vegetarian", "QUICK"]) == ["Tomato pasta"])
        #expect(try await titles("", tags: ["quick"]) == ["Steak frites", "Tomato pasta"])
        #expect(try await titles("", tags: ["quick", "Quick"]) == ["Steak frites", "Tomato pasta"])
        #expect(try await titles("", tags: ["soup", "meat"]) == [])
    }

    @Test func tagFilterCombinesWithQuery() async throws {
        try await indexAll()
        #expect(try await titles("tomato", tags: ["vegetarian"]) == ["Tomato pasta", "Crème de potiron"])
    }

    @Test func allTagsAreDeduplicated() async throws {
        try await indexAll()
        let tags = try await index.allTags().map { $0.lowercased() }
        #expect(tags == ["meat", "pasta", "quick", "soup", "vegetarian"])
    }

    @Test func summaryRowsCarryListData() async throws {
        try await indexAll()
        let row = try #require(try await index.search("pasta").first)
        #expect(row.id == Self.pasta.id)
        #expect(row.totalMinutes == 20)
        #expect(row.updatedAt == Self.pasta.updatedAt)
        #expect(try await index.search("steak").first?.totalMinutes == nil)
    }

    // MARK: Updates

    @Test func reindexReplacesOldContent() async throws {
        try await indexAll()
        var edited = Self.pasta
        edited.title = "Pesto linguine"
        edited.tags = ["pasta"]
        try await index.index(edited, modificationDate: .now)

        #expect(try await titles("weeknight") == ["Pesto linguine"])
        #expect(!(try await titles("tomato pasta")).contains("Tomato pasta"))
        #expect(try await titles("pesto") == ["Pesto linguine"])
        #expect(try await titles("", tags: ["vegetarian"]) == ["Crème de potiron"])
        #expect(try await index.fingerprint().count == 3)
    }

    @Test func removeDeletesEverywhere() async throws {
        try await indexAll()
        try await index.remove(Self.pasta.id)
        #expect(try await titles("spaghetti") == [])
        #expect(try await titles("", tags: ["pasta"]) == [])
        #expect(try await index.fingerprint().count == 2)
        try await index.remove(UUID()) // unknown id is a no-op
    }

    @Test func rebuildEqualsIncrementalIndex() async throws {
        let recipes = [Self.pasta, Self.soup, Self.steak]
        try await indexAll()

        let other = try SearchIndex(fileURL: temp.appending("Other/index.sqlite"))
        try await other.rebuild(from: recipes.map { StoredRecipe(recipe: $0, modificationDate: $0.updatedAt) })

        for query in ["", "tomato", "tom", "vegetarian", "crème", "potatoes", "zzz"] {
            for tags: Set<String> in [[], ["vegetarian"], ["quick"]] {
                let filters = SearchFilters(tags: tags)
                #expect(try await other.search(query, filters: filters) == index.search(query, filters: filters))
            }
        }
        #expect(try await other.allTags() == index.allTags())
        #expect(try await other.fingerprint() == index.fingerprint())
    }

    // MARK: Robustness

    @Test func corruptFileIsRecreated() async throws {
        let url = temp.appending("Broken/index.sqlite")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: 4096).write(to: url)

        let recovered = try SearchIndex(fileURL: url)
        #expect(try await recovered.fingerprint().count == 0)
        try await recovered.index(Self.pasta, modificationDate: .now)
        #expect(try await recovered.search("pasta").count == 1)
    }

    @Test func persistsAcrossReopen() async throws {
        try await indexAll()
        let reopened = try SearchIndex(fileURL: index.fileURL)
        #expect(try await reopened.search("").count == 3)
    }
}

@Suite("RecipeLibrary")
struct RecipeLibraryTests {
    let temp: TemporaryDirectory
    let library: RecipeLibrary

    init() throws {
        temp = try TemporaryDirectory()
        library = try RecipeLibrary(rootDirectory: temp.url)
    }

    @Test func layoutMatchesPlan() {
        #expect(library.store.directory.lastPathComponent == "Recipes")
        #expect(library.index.fileURL.path().hasSuffix("/Index/index.sqlite"))
    }

    @Test func saveUpdatesStoreAndIndex() async throws {
        try await library.save(SearchIndexTests.pasta)
        #expect(try await library.search("tomato").map(\.id) == [SearchIndexTests.pasta.id])
        #expect(try await library.load(SearchIndexTests.pasta.id) == SearchIndexTests.pasta)
        // The index already matches the folders: nothing to re-index.
        #expect(try await library.syncIndex().isEmpty)

        try await library.delete(SearchIndexTests.pasta.id)
        #expect(try await library.search("").isEmpty)
        #expect(try await library.syncIndex().isEmpty)
    }

    @Test func deletedIndexIsRebuiltFromFolders() async throws {
        try await library.save(SearchIndexTests.pasta)
        try await library.save(SearchIndexTests.soup)

        // Simulate the user deleting Index/: reopen from a clean directory.
        try FileManager.default.removeItem(at: temp.appending("Index"))
        let reopened = try RecipeLibrary(rootDirectory: temp.url)
        #expect(try await reopened.search("").isEmpty)
        #expect(try await reopened.syncIndex().changed.count == 2)
        #expect(try await reopened.search("").count == 2)
        #expect(try await reopened.syncIndex().isEmpty)
    }

    @Test func syncPicksUpOnlyExternalChanges() async throws {
        try await library.save(SearchIndexTests.pasta)
        try await library.save(SearchIndexTests.soup)
        // A recipe written directly to the store (e.g. arriving by sync) bypasses the index.
        try await library.store.save(SearchIndexTests.steak)
        #expect(try await library.syncIndex() == IndexSync(changed: [SearchIndexTests.steak.id]))
        #expect(try await library.search("steak").count == 1)

        // External edit to an existing recipe.
        try await Task.sleep(for: .milliseconds(20))
        var edited = SearchIndexTests.steak
        edited.title = "Steak au poivre"
        try await library.store.save(edited)
        #expect(try await library.syncIndex() == IndexSync(changed: [edited.id]))
        #expect(try await library.search("poivre").count == 1)

        // External delete.
        try await library.store.delete(SearchIndexTests.pasta.id)
        #expect(try await library.syncIndex() == IndexSync(removed: [SearchIndexTests.pasta.id]))
        #expect(try await library.search("").count == 2)
    }

    @Test func unreadableRecipeIsRetriedLater() async throws {
        let id = UUID()
        let folder = library.store.folderURL(for: id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{half written".utf8).write(to: library.store.recipeURL(for: id))
        #expect(try await library.syncIndex().isEmpty)

        var recipe = SearchIndexTests.pasta
        recipe.id = id
        try await library.store.save(recipe)
        #expect(try await library.syncIndex().changed == [id])
    }

    @Test func unlistableFolderNeverEmptiesTheIndex() async throws {
        try await library.save(SearchIndexTests.pasta)
        // The recipes folder disappears (e.g. iCloud Drive not reachable at launch).
        try FileManager.default.removeItem(at: library.store.directory)
        await #expect(throws: RecipeStoreError.unreadableDirectory) { try await library.syncIndex() }
        #expect(try await library.search("").count == 1)
    }

    @Test func emptyListingNeedsTwoRefreshesToRemoveEverything() async throws {
        try await library.save(SearchIndexTests.pasta)
        try await library.save(SearchIndexTests.soup)
        try await library.store.delete(SearchIndexTests.pasta.id)
        try await library.store.delete(SearchIndexTests.soup.id)

        // First empty listing: could be iCloud catching up, so nothing is removed.
        #expect(try await library.syncIndex() == IndexSync(pending: 2))
        #expect(try await library.search("").count == 2)
        // Second one agrees: the recipes really are gone.
        #expect(try await library.syncIndex().removed.count == 2)
        #expect(try await library.search("").isEmpty)
    }

    @Test func emptyListingCheckResetsWhenRecipesShowUp() async throws {
        try await library.save(SearchIndexTests.pasta)
        try await library.store.delete(SearchIndexTests.pasta.id)
        #expect(try await library.syncIndex() == IndexSync(pending: 1))
        // iCloud catches up: the recipe is back.
        try await library.store.save(SearchIndexTests.pasta)
        _ = try await library.syncIndex()
        try await library.store.delete(SearchIndexTests.pasta.id)
        // A new empty listing starts the count again.
        #expect(try await library.syncIndex() == IndexSync(pending: 1))
        #expect(try await library.search("").count == 1)
    }

    @Test func dataAndIndexCanLiveInDifferentRoots() throws {
        let data = try TemporaryDirectory()
        let split = try RecipeLibrary(dataRoot: data.url, localRoot: temp.url)
        #expect(split.store.directory.deletingLastPathComponent().lastPathComponent == data.url.lastPathComponent)
        #expect(split.index.fileURL.path().hasPrefix(temp.url.path()))
    }
}
