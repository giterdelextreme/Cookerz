# Cookerz: AI prompt for clean recipes

Use this prompt with any AI chat assistant (ChatGPT, Claude, Gemini, …) to turn a messy recipe
(web page, book scan, notes) into Cookerz recipe JSON:

1. Copy everything inside the box below (the app also has it: **Recipes → ⋯ → Paste Recipe JSON → Copy AI Prompt**).
2. Paste it into the assistant, then paste the recipe text right after it and send.
3. Copy the JSON the assistant returns, and in Cookerz choose **Paste Recipe JSON**.

The JSON is a version-2 `recipe.json` without `id` and dates: the app assigns those on import.

<!-- The block below must stay identical to RecipeImport.aiPrompt (CookerzCore tests check it). -->
````text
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
- "ingredientGroups" (array, required): see below.
- "steps" (array of strings, required): see below.
Do not add any other field (no "id", "version" or dates).

## Ingredients and sub-recipes
- Each group is { "name": string, "ingredients": [ ... ] }.
- If the recipe has distinct parts (dish and sauce, dough and filling, cake and icing, marinade...), make one group per part with a short name ("Sauce", "Dough"). Otherwise make a single group with "name": "".
- Put each ingredient in the group of the part that uses it. If an ingredient is used in two parts, list it in each group with the quantity for that part.
- Each ingredient is { "quantity": number, "unit": string, "name": string, "note": string }:
  - "quantity": a JSON number (0.5, not "1/2" or "½"). Omit it for amounts like "to taste" or "a pinch", and say so in "note".
  - "unit": a short unit: g, kg, ml, cl, dl, l, tsp, tbsp, or a plain word such as "cup", "pinch", "can". Omit it for countable items ("3 eggs" -> quantity 3, name "eggs").
  - "name": the ingredient only, lowercase, without quantity or preparation ("onion", "olive oil").
  - "note": optional preparation or detail ("finely chopped", "at room temperature").
- Keep the units of the source. Do not convert between metric and imperial.

## Steps
- Steps follow the order in which you actually cook, NOT one block per group. One step per action or small set of actions. No numbering.
- Mark every mention of an ingredient with markup that names it exactly as in its ingredient "name":
  - one word: @flour
  - several words: @{olive oil}
  - same name in more than one group: @{Sauce/butter} (group name, slash, ingredient name)
- Write the markup where the ingredient's name would naturally be in the sentence. Do not add quantities in the steps unless the source splits an ingredient ("half of the @sugar").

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
    "Season the @{chicken breasts} with @salt and @pepper.",
    "Heat the @{olive oil} and the @{Chicken/butter} in a large pan and cook the @{chicken breasts} for 6 to 7 minutes per side. Keep warm.",
    "In the same pan, melt the @{Sauce/butter} and soften the @shallot for 2 minutes.",
    "Add the @mushrooms and cook until golden, about 5 minutes.",
    "Deglaze with the @{white wine}, stir in the @cream and simmer for 3 minutes.",
    "Slice the chicken, pour the sauce over it and sprinkle with @parsley."
  ]
}
```

## Recipe to convert
````
