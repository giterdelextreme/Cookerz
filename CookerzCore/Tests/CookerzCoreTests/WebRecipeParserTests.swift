import Foundation
import Testing
@testable import CookerzCore

@Suite("Web recipe parser")
struct WebRecipeParserTests {
    let page = URL(string: "https://example.com/recipes/lasagna")!

    private func html(jsonLD: String, body: String = "<p>Hello</p>") -> String {
        """
        <!doctype html><html><head><title>Lasagna | Example</title>
        <script type="application/ld+json">{"@type": "Organization", "name": "Example"}</script>
        <script type='application/ld+json' class="yoast">\(jsonLD)</script>
        </head><body>\(body)</body></html>
        """
    }

    @Test func plainRecipeObject() throws {
        let json = """
        {
          "@context": "https://schema.org",
          "@type": "Recipe",
          "name": "Lasagne &amp; b&eacute;chamel",
          "description": "<p>Classic   lasagna.</p>",
          "image": ["/img/lasagna.jpg", "https://cdn.example.com/other.jpg"],
          "recipeYield": ["6", "6 servings"],
          "prepTime": "PT30M",
          "cookTime": "PT1H15M",
          "recipeCategory": "Main course",
          "recipeCuisine": "Italian",
          "keywords": "pasta, oven, Italian",
          "recipeIngredient": ["500 g de bœuf haché", "2 onions, chopped", "Salt"],
          "recipeInstructions": [
            {"@type": "HowToStep", "text": "1. Brown the beef for 10 minutes."},
            {"@type": "HowToStep", "text": "Bake for 45 minutes."}
          ]
        }
        """
        let found = try WebRecipeParser.parse(html: html(jsonLD: json), pageURL: page)
        let recipe = found.recipe
        #expect(recipe.title == "Lasagne & béchamel")
        #expect(recipe.summary == "Classic lasagna.")
        #expect(recipe.servings == 6)
        #expect(recipe.prepMinutes == 30)
        #expect(recipe.cookMinutes == 75)
        #expect(recipe.tags == ["main course", "italian", "pasta", "oven"])
        #expect(recipe.sourceURL == page)
        #expect(recipe.ingredients == [
            Ingredient(quantity: 500, unit: "g", name: "bœuf haché"),
            Ingredient(quantity: 2, name: "onions", note: "chopped"),
            Ingredient(name: "salt"),
        ])
        #expect(recipe.steps == ["Brown the beef for 10 minutes.", "Bake for 45 minutes."])
        #expect(found.imageURL == URL(string: "https://example.com/img/lasagna.jpg"))
    }

    @Test func recipeInsideGraphWithTypeArrayAndSections() throws {
        let json = """
        {"@context": "https://schema.org", "@graph": [
          {"@type": "WebPage", "name": "Page"},
          {"@type": ["Recipe", "NewsArticle"], "name": "Soup",
           "image": {"@type": "ImageObject", "url": "https://example.com/soup.webp"},
           "recipeYield": "Pour 4 personnes",
           "totalTime": "P0DT1H",
           "recipeIngredient": ["1 kg tomates"],
           "recipeInstructions": [
             {"@type": "HowToSection", "name": "Base", "itemListElement": [
               {"@type": "HowToStep", "text": "Chop."}, {"@type": "HowToStep", "text": "Cook."}]},
             {"@type": "HowToSection", "name": "Serve", "itemListElement": [
               {"@type": "HowToStep", "text": "Blend."}]}
           ]}
        ]}
        """
        let found = try WebRecipeParser.parse(html: html(jsonLD: json), pageURL: page)
        #expect(found.recipe.title == "Soup")
        #expect(found.recipe.servings == 4)
        #expect(found.recipe.prepMinutes == nil)
        #expect(found.recipe.cookMinutes == 60)
        #expect(found.recipe.steps == ["Chop.", "Cook.", "Blend."])
        #expect(found.imageURL == URL(string: "https://example.com/soup.webp"))
    }

    @Test func instructionsAsHTMLStringAndRawNewlinesInJSON() throws {
        let json = """
        [{"@type": "Recipe", "name": "Toast",
          "recipeIngredient": ["1 slice bread"],
          "recipeInstructions": "<ol><li>Toast the bread.</li><li>Butter it.
        Eat.</li></ol>"}]
        """
        let recipe = try WebRecipeParser.parse(html: html(jsonLD: json), pageURL: page).recipe
        #expect(recipe.steps == ["Toast the bread.", "Butter it. Eat."])
    }

    @Test func missingNameFallsBackToPageTitle() throws {
        let json = #"{"@type": "Recipe", "recipeIngredient": ["1 egg"], "recipeInstructions": "Boil."}"#
        let recipe = try WebRecipeParser.parse(html: html(jsonLD: json), pageURL: page).recipe
        #expect(recipe.title == "Lasagna | Example")
    }

    @Test func noRecipeGivesVisibleText() {
        let body = """
        <nav>Menu Home</nav>
        <h1>My grandmother&#39;s cake</h1>
        <script>var x = 1;</script>
        <p>Mix 200 g flour<br>and 3 eggs.</p>
        <footer>Copyright</footer>
        """
        #expect(throws: WebRecipeError.noRecipeFound(pageText: "Hello")) {
            _ = try WebRecipeParser.parse(html: html(jsonLD: "{}", body: "<p>Hello</p>"), pageURL: page)
        }
        do {
            _ = try WebRecipeParser.parse(html: html(jsonLD: "{}", body: body), pageURL: page)
            Issue.record("Expected noRecipeFound")
        } catch WebRecipeError.noRecipeFound(let text) {
            #expect(text == "My grandmother's cake\nMix 200 g flour\nand 3 eggs.")
        } catch {
            Issue.record("Unexpected \(error)")
        }
    }

    @Test func isoDurations() {
        #expect(WebRecipeParser.minutes(fromISODuration: "PT1H30M") == 90)
        #expect(WebRecipeParser.minutes(fromISODuration: "PT90M") == 90)
        #expect(WebRecipeParser.minutes(fromISODuration: "P1DT2H") == 1_560)
        #expect(WebRecipeParser.minutes(fromISODuration: "PT0S") == nil)
        #expect(WebRecipeParser.minutes(fromISODuration: "30 min") == nil)
    }

    @Test func firstWebURLInSharedText() {
        #expect(WebRecipeImporter.firstWebURL(in: "Best lasagna https://example.com/a?b=1 via app")
                == URL(string: "https://example.com/a?b=1"))
        #expect(WebRecipeImporter.firstWebURL(in: " https://example.com/x \n") == URL(string: "https://example.com/x"))
        #expect(WebRecipeImporter.firstWebURL(in: "no link here") == nil)
    }
}

@Suite("Pending links")
struct PendingLinksTests {
    @Test func appendAndTakeAll() throws {
        let folder = try TemporaryDirectory()
        let queue = PendingLinks(fileURL: folder.appending("PendingLinks.json"))
        let a = URL(string: "https://example.com/a")!
        let b = URL(string: "https://example.com/b")!
        #expect(queue.isEmpty)
        try queue.append(a)
        try queue.append(b)
        try queue.append(a)
        #expect(!queue.isEmpty)
        #expect(queue.takeAll() == [a, b])
        #expect(queue.takeAll().isEmpty)
    }
}
