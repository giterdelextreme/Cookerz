import Foundation
import Testing
@testable import CookerzCore

@Suite("Recipe import")
struct RecipeImportTests {
    let now = Date(timeIntervalSince1970: 1_765_000_000.7)

    @Test func importsFencedJSONWithProseAndAssignsIdentity() throws {
        let pasted = """
        Here is your recipe:
        ```json
        {
          "id": "6F9619FF-8B86-D011-B42D-00C04FC964FF",
          "title": "  Steak au poivre ",
          "description": "Bistro classic",
          "servings": 2,
          "ingredientGroups": [
            { "name": "", "ingredients": [ { "quantity": 2, "name": "steaks" } ] },
            { "name": "Sauce", "ingredients": [
                { "quantity": 20, "unit": "g", "name": "butter" },
                { "quantity": 1, "unit": "dl", "name": "cream", "note": "  " },
                { "name": "   " },
            ] },
            { "name": "Empty", "ingredients": [] },
          ],
          "steps": ["Sear the @steaks.", "  ", "Melt the @{Sauce/butter}, add the @cream."],
          "tags": ["french", "French", " meat "],
          "sourceURL": "not a url",
        }
        ```
        Enjoy!
        """
        let recipe = try RecipeImport.recipe(fromPasted: pasted, now: now)
        #expect(recipe.id != UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF"))
        #expect(recipe.version == Recipe.currentVersion)
        #expect(recipe.createdAt == Recipe.timestamp(now))
        #expect(recipe.updatedAt == Recipe.timestamp(now))
        #expect(recipe.title == "Steak au poivre")
        #expect(recipe.summary == "Bistro classic")
        #expect(recipe.ingredientGroups == [
            IngredientGroup(name: "", ingredients: [Ingredient(quantity: 2, name: "steaks")]),
            IngredientGroup(name: "Sauce", ingredients: [
                Ingredient(quantity: 20, unit: "g", name: "butter"),
                Ingredient(quantity: 1, unit: "dl", name: "cream"),
            ]),
        ])
        #expect(recipe.steps == ["Sear the @steaks.", "Melt the @{Sauce/butter}, add the @cream."])
        #expect(recipe.tags == ["french", "meat"])
        #expect(recipe.sourceURL == nil)
    }

    @Test func importsVersion1FlatIngredients() throws {
        let recipe = try RecipeImport.recipe(fromPasted: #"{"title":"Toast","ingredients":[{"name":"bread"}]}"#, now: now)
        #expect(recipe.ingredientGroups == [IngredientGroup(ingredients: [Ingredient(name: "bread")])])
    }

    @Test func eachImportGetsANewID() throws {
        let json = #"{"title":"Toast"}"#
        #expect(try RecipeImport.recipe(fromPasted: json).id != RecipeImport.recipe(fromPasted: json).id)
    }

    @Test func rejectsTextWithoutJSON() {
        #expect(throws: RecipeImportError.noJSONObject) { try RecipeImport.recipe(fromPasted: "Just some text") }
    }

    @Test func rejectsMalformedJSON() {
        #expect(throws: RecipeImportError.self) { try RecipeImport.recipe(fromPasted: #"{"title": "x", "#) }
    }

    @Test func rejectsMissingTitle() {
        #expect(throws: RecipeImportError.missingTitle) { try RecipeImport.recipe(fromPasted: #"{"title": "  "}"#) }
    }

    @Test func wrongTypeNamesTheField() {
        let json = #"{"title":"x","ingredientGroups":[{"name":"","ingredients":[{"quantity":"200","name":"flour"}]}]}"#
        #expect {
            try RecipeImport.recipe(fromPasted: json)
        } throws: { error in
            guard case .invalidJSON(let detail)? = error as? RecipeImportError else { return false }
            return detail.contains("ingredientGroups[0].ingredients[0].quantity")
        }
    }

    /// The example in the AI prompt must import cleanly, so the prompt and the app never drift apart.
    @Test func promptExampleImports() throws {
        let recipe = try RecipeImport.recipe(fromPasted: RecipeImport.exampleJSON)
        #expect(recipe.title == "Chicken with mushroom cream sauce")
        #expect(recipe.ingredientGroups.map(\.name) == ["Chicken", "Sauce"])
        // The prompt asks for braces on every mention; the example must follow its own rule.
        for step in recipe.steps {
            #expect(step.firstRange(of: /@[^{]/) == nil, "\(step)")
        }
        let usages = IngredientMentions.usages(in: recipe)
        // Every ingredient of the example is mentioned in at least one step.
        for (g, group) in recipe.ingredientGroups.enumerated() {
            for i in group.ingredients.indices {
                #expect(usages[IngredientRef(group: g, index: i)] != nil, "\(group.ingredients[i].name)")
            }
        }
    }

    /// The prompt and skill files in `docs/` are copies of `aiPrompt` / `exampleJSON`.
    @Test func docsMatchThePromptInCode() throws {
        let repo = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let docs = repo.appending(path: "docs")
        let promptDoc = try String(contentsOf: docs.appending(path: "ai-recipe-prompt.md"), encoding: .utf8)
        #expect(promptDoc.contains(RecipeImport.aiPrompt))
        let skill = try String(contentsOf: docs.appending(path: "skills/cookerz-recipe/SKILL.md"), encoding: .utf8)
        #expect(skill.contains(RecipeImport.exampleJSON))
        let example = try String(contentsOf: docs.appending(path: "skills/cookerz-recipe/example-recipe.json"), encoding: .utf8)
        #expect(example.trimmingCharacters(in: .whitespacesAndNewlines) == RecipeImport.exampleJSON)
        #expect(RecipeImport.aiPrompt.contains(RecipeImport.exampleJSON))
    }
}
