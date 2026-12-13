import Foundation
import Testing
@testable import CookerzCore

@Suite("Recipe model")
struct RecipeModelTests {

    static func sample() -> Recipe {
        Recipe(
            title: "Tomato pasta",
            summary: "Quick weeknight pasta",
            ingredients: [
                Ingredient(quantity: 200, unit: "g", name: "spaghetti"),
                Ingredient(quantity: 1.5, unit: "tbsp", name: "olive oil", note: "extra virgin"),
                Ingredient(name: "salt"),
            ],
            steps: ["Boil water", "Cook pasta"],
            prepMinutes: 5,
            cookMinutes: 12,
            servings: 2,
            tags: ["pasta", "quick"],
            sourceURL: URL(string: "https://example.com/pasta"),
            notes: "Add chili",
            createdAt: Date(timeIntervalSince1970: 1_765_000_000)
        )
    }

    @Test func jsonRoundTripPreservesEverything() throws {
        let recipe = Self.sample()
        let data = try Recipe.makeEncoder().encode(recipe)
        let decoded = try Recipe.makeDecoder().decode(Recipe.self, from: data)
        #expect(decoded == recipe)
    }

    @Test func descriptionIsStoredUnderDescriptionKey() throws {
        let data = try Recipe.makeEncoder().encode(Self.sample())
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["description"] as? String == "Quick weeknight pasta")
        #expect(json["summary"] == nil)
        #expect(json["version"] as? Int == Recipe.currentVersion)
    }

    @Test func lenientDecodingFillsDefaults() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","title":"Bare"}"#
        let recipe = try Recipe.makeDecoder().decode(Recipe.self, from: Data(json.utf8))
        #expect(recipe.title == "Bare")
        #expect(recipe.ingredients.isEmpty)
        #expect(recipe.tags.isEmpty)
        #expect(recipe.version == 1)
        #expect(recipe.updatedAt == recipe.createdAt)
    }

    @Test func unknownKeysFromNewerSchemaAreIgnored() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","title":"Future","version":7,"pantry":{"x":1}}"#
        let recipe = try Recipe.makeDecoder().decode(Recipe.self, from: Data(json.utf8))
        #expect(recipe.version == 7)
    }

    @Test func totalMinutes() {
        var recipe = Self.sample()
        #expect(recipe.totalMinutes == 17)
        recipe.prepMinutes = nil
        #expect(recipe.totalMinutes == 12)
        recipe.cookMinutes = nil
        #expect(recipe.totalMinutes == nil)
    }

    @Test func timestampHasWholeSeconds() {
        let stamp = Recipe.timestamp(Date(timeIntervalSince1970: 100.987))
        #expect(stamp.timeIntervalSince1970 == 100)
    }
}
