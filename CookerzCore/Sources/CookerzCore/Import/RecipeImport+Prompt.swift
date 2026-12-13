import Foundation

extension RecipeImport {
    /// Prompt to paste into an AI assistant, followed by the recipe text. The assistant answers
    /// with JSON that `recipe(fromPasted:)` imports. Kept identical to `docs/ai-recipe-prompt.md`
    /// and `docs/skills/cookerz-recipe/` (checked by `RecipeImportTests`).
    public static let aiPrompt = """
        You convert recipes into clean JSON for the Cookerz recipe app.

        I will paste a recipe below (copied from a website, a book, a photo transcription, or my own notes). Rewrite it as ONE JSON object following these rules, and reply with only that object in a ```json code block.

        ## Fields
        - "title" (string, required): short recipe name, no marketing words.
        - "description" (string): one or two sentences describing the dish. Omit if nothing useful.
        - "servings" (integer): number of servings. Omit if unknown.
        - "prepMinutes", "cookMinutes" (integers, minutes). Omit if unknown.
        - "tags" (array of strings): 1 to 4 short lowercase tags (e.g. "vegetarian", "dessert", "quick").
        - "sourceURL" (string): only if a web address of the original recipe is given.
        - "notes" (string): tips, variations or storage advice worth keeping. Omit if none.
        - "ingredientGroups" (array, required): the ingredients, grouped by sub-recipe. See below.
        - "steps" (array of strings, required): see below.
        Do not add any other field (no "id", "version" or dates).

        ## Sub-recipes (ingredient groups)
        A sub-recipe is a part of the dish that has its own ingredients: a sauce, a dough, a filling, a marinade, a dressing, a topping, an icing...
        - Each group is { "name": string, "ingredients": [ ... ] }. Groups appear in the order the parts are first needed.
        - No distinct parts: use exactly ONE group with "name": "" (empty string).
        - Distinct parts: one group per part, and EVERY group gets a short name in the recipe's language, without "for the" ("Sauce", "Dough", "Filling"). Do not mix a named group with an unnamed one: ingredients of the main dish go in a group named after it ("Chicken", "Cake", "Salad").
        - Signs of a sub-recipe in the source: ingredient headings such as "For the sauce:", or a part prepared separately and combined later. Do not create groups for things that are only steps (e.g. "to serve").
        - Put each ingredient in the group of the part that uses it. If the same ingredient is used in two parts, list it in each group with the quantity for that part (e.g. butter in "Chicken" and in "Sauce").
        - Never list a sub-recipe itself as an ingredient of another group (no "sauce" ingredient in "Chicken").
        - Keep two separate groups even when a part is small (e.g. 3 ingredients for a dressing).

        ## Ingredients
        Each ingredient is { "quantity": number, "unit": string, "name": string, "note": string }:
        - "quantity": a JSON number (0.5, not "1/2" or "½"). Omit it for amounts like "to taste" or "a pinch", and say so in "note".
        - "unit": a short unit: g, kg, ml, cl, dl, l, tsp, tbsp, or a plain word such as "cup", "pinch", "can". Omit it for countable items ("3 eggs" -> quantity 3, name "eggs").
        - "name": the ingredient only, lowercase, without quantity or preparation ("onion", "olive oil").
        - "note": optional preparation or detail ("finely chopped", "at room temperature").
        - Keep the units of the source. Do not convert between metric and imperial.

        ## Steps
        - Steps follow the order in which you actually cook, NOT one block per sub-recipe: if the sauce simmers while the pasta cooks, the steps interleave. One step per action or small set of actions. No numbering.
        - Mark every mention of an ingredient, ALWAYS with braces, whatever the length of the name:
          - @{flour}, @{eggs}, @{olive oil}: the text inside the braces is the ingredient's "name", exactly (a plural form is fine).
          - When the same name exists in more than one group, add the group name and a slash: @{Sauce/butter}, @{Chicken/butter}. Use this only for names that appear in several groups.
        - Write the markup where the ingredient's name would naturally be in the sentence. Do not add quantities in the steps unless the source splits an ingredient ("half of the @{sugar}").
        - A finished sub-recipe mentioned in a step ("pour the sauce over the chicken") is plain text, not markup.
        - Mark every duration of a cooking action (cooking, simmering, baking, resting, chilling...) with a tilde and braces, keeping the words of the source: ~{3 minutes}, ~{1 h 30}, ~{10 to 15 minutes}, ~{une demi-heure}. The app turns each one into a timer. Do not mark times of day, ages, dates, or temperatures.

        ## General
        - Keep the language of the source recipe.
        - Remove ads, life stories and other text that is not part of the recipe. Fix obvious typos.
        - Do not invent ingredients, quantities or times. Omit what is unknown.

        ## Example
        ```json
        {
          "title": "Chicken with mushroom cream sauce",
          "description": "Pan-fried chicken breasts with a creamy mushroom and white wine sauce.",
          "servings": 2,
          "prepMinutes": 15,
          "cookMinutes": 25,
          "tags": ["chicken", "weeknight"],
          "ingredientGroups": [
            {
              "name": "Chicken",
              "ingredients": [
                { "quantity": 2, "name": "chicken breasts" },
                { "quantity": 1, "unit": "tbsp", "name": "olive oil" },
                { "quantity": 10, "unit": "g", "name": "butter" },
                { "name": "salt", "note": "to taste" },
                { "name": "pepper", "note": "to taste" }
              ]
            },
            {
              "name": "Sauce",
              "ingredients": [
                { "quantity": 20, "unit": "g", "name": "butter" },
                { "quantity": 1, "name": "shallot", "note": "finely chopped" },
                { "quantity": 250, "unit": "g", "name": "mushrooms", "note": "sliced" },
                { "quantity": 5, "unit": "cl", "name": "white wine" },
                { "quantity": 2, "unit": "dl", "name": "cream" },
                { "quantity": 2, "unit": "tbsp", "name": "parsley", "note": "chopped" }
              ]
            }
          ],
          "steps": [
            "Season the @{chicken breasts} with @{salt} and @{pepper}.",
            "Heat the @{olive oil} and the @{Chicken/butter} in a large pan and cook the @{chicken breasts} for ~{6 to 7 minutes} per side. Keep warm.",
            "In the same pan, melt the @{Sauce/butter} and soften the @{shallot} for ~{2 minutes}.",
            "Add the @{mushrooms} and cook until golden, about ~{5 minutes}.",
            "Deglaze with the @{white wine}, stir in the @{cream} and simmer for ~{3 minutes}.",
            "Slice the chicken, pour the sauce over it and sprinkle with @{parsley}."
          ]
        }
        ```

        ## Recipe to convert

        """

    /// The example recipe embedded in `aiPrompt`; also `docs/skills/cookerz-recipe/example-recipe.json`.
    public static let exampleJSON = """
        {
          "title": "Chicken with mushroom cream sauce",
          "description": "Pan-fried chicken breasts with a creamy mushroom and white wine sauce.",
          "servings": 2,
          "prepMinutes": 15,
          "cookMinutes": 25,
          "tags": ["chicken", "weeknight"],
          "ingredientGroups": [
            {
              "name": "Chicken",
              "ingredients": [
                { "quantity": 2, "name": "chicken breasts" },
                { "quantity": 1, "unit": "tbsp", "name": "olive oil" },
                { "quantity": 10, "unit": "g", "name": "butter" },
                { "name": "salt", "note": "to taste" },
                { "name": "pepper", "note": "to taste" }
              ]
            },
            {
              "name": "Sauce",
              "ingredients": [
                { "quantity": 20, "unit": "g", "name": "butter" },
                { "quantity": 1, "name": "shallot", "note": "finely chopped" },
                { "quantity": 250, "unit": "g", "name": "mushrooms", "note": "sliced" },
                { "quantity": 5, "unit": "cl", "name": "white wine" },
                { "quantity": 2, "unit": "dl", "name": "cream" },
                { "quantity": 2, "unit": "tbsp", "name": "parsley", "note": "chopped" }
              ]
            }
          ],
          "steps": [
            "Season the @{chicken breasts} with @{salt} and @{pepper}.",
            "Heat the @{olive oil} and the @{Chicken/butter} in a large pan and cook the @{chicken breasts} for ~{6 to 7 minutes} per side. Keep warm.",
            "In the same pan, melt the @{Sauce/butter} and soften the @{shallot} for ~{2 minutes}.",
            "Add the @{mushrooms} and cook until golden, about ~{5 minutes}.",
            "Deglaze with the @{white wine}, stir in the @{cream} and simmer for ~{3 minutes}.",
            "Slice the chicken, pour the sauce over it and sprinkle with @{parsley}."
          ]
        }
        """
}
