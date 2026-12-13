# Cookerz

A native, lightweight cooking app for iPhone (macOS later). This repository is the **proof of concept**: store, index, search and scale recipes, each with a small photo, using as few resources as possible.

No subscription, no server, no third-party dependencies.

## Features (POC)

- **Recipes**: title, description, structured ingredients (quantity, unit, name, note), steps, prep and cook time, servings, tags, source URL.
- **Sub-recipes**: ingredients can be split into named groups ("Dish", "Sauce"). Steps stay one shared list in cooking order.
- **Ingredient links**: ingredients mentioned in steps are shown in blue. Tapping one scrolls to it in the ingredient list, and tapping a blue ingredient name scrolls to the step(s) that use it. In step text, `@{flour}`, `@{olive oil}` and `@{Sauce/butter}` link explicitly (`@flour` is also accepted); other ingredient names are detected automatically (ignoring case, accents and simple plurals). The `@` button on each step in the editor inserts the markup.
- **AI import**: "Paste Recipe JSON" creates a recipe from JSON produced by an AI assistant using the Cookerz prompt (`docs/ai-recipe-prompt.md`, also copyable from the app) or the skill in `docs/skills/cookerz-recipe/`.
- **Photos**: from the photo library or the camera. They are downscaled on save to a ~256 px thumbnail and a ~1024 px detail image, both HEIC.
- **Search**: ranked full-text search (SQLite FTS5) with prefix matching as you type. It ignores accents and case ("creme" finds "Crème").
- **Tag filter**: a recipe must have **all** selected tags.
- **Scaling**: change the servings in the detail view and quantities are recalculated and converted to practical kitchen units. "Save as N Servings" rewrites the stored recipe.
- **Debug tools** (debug builds only): seed 1,000 or 10,000 fake recipes and time index rebuilds and searches.

### Scaling rules

At the original servings, quantities are shown exactly as entered. When scaled, only metric units are converted (1 tsp = 5 ml, 1 tbsp = 15 ml). There are no US units: `cup`/`tasse` and other unknown units are only multiplied.

| Input | Result |
|---|---|
| Spoons (tsp, tbsp) | < 1 tbsp → tsp (nearest ¼) · 1–8 tbsp → tbsp (nearest ½) · > 8 tbsp → dl, or l from 1 l |
| Metric volume (ml, cl, dl, l) | < 15 ml → tsp · 15–45 ml → tbsp · up to 1 l → original unit (l falls back to ml) · ≥ 1 l → l |
| Mass (g, kg) | < 1000 g → g (0.5 g steps under 10 g, otherwise 5 g) · ≥ 1000 g → kg |

Output always uses the short English labels (tsp, tbsp, g, kg, ml, cl, dl, l). English and French unit names are recognised on input (e.g. `c. à c.`, `cuillère à soupe`, `grammes`).

## Architecture

```
CookerzCore/            Local Swift package: all platform-neutral logic (shared with the future macOS app)
  Models/               Recipe, IngredientGroup, Ingredient (Codable, Sendable, schema `version` 2); IngredientMentions (step links)
  Import/               RecipeImport: pasted AI JSON → new Recipe; the AI prompt text
  Storage/RecipeStore   actor; one folder per recipe = source of truth
  Search/SearchIndex    actor; SQLite FTS5 over the system SQLite C API (rebuildable cache)
  Images/ImageProcessor ImageIO downsampling + HEIC encoding (never decodes the full bitmap)
  Scaling/              Ingredient scaling, unit recognition, quantity formatting
  RecipeLibrary         Coordinates store + index (staleness check, rebuild)
  Debug/                Fake recipe generator (DEBUG only)
cookerz/                iOS app (SwiftUI, @Observable, Liquid Glass): UI only
```

### On-disk layout

Default location: `Application Support/Cookerz/`. The folder is injected, so it can move to an iCloud container later.

```
Recipes/<uuid>/recipe.json
Recipes/<uuid>/thumb.heic
Recipes/<uuid>/photo.heic
Index/index.sqlite        # local only, never synced, safe to delete
```

- Each recipe lives in its own folder, and no file is shared between recipes. This keeps future folder sync conflict-free.
- `updatedAt` (whole seconds) allows last-writer-wins merging later.
- On launch, the index is compared to the folders (recipe count + newest `recipe.json` modification date). It is rebuilt only when missing or stale.

## Requirements

- Xcode 27.2+
- iOS 26.0+ (the project also builds for macOS and visionOS)

## Build and test

Open `cookerz.xcodeproj` in Xcode and run the `cookerz` scheme.

Package tests (Swift Testing):

```sh
cd CookerzCore
swift test
```

## Performance (debug build, Apple-silicon Mac)

| | 1,000 recipes | 10,000 recipes |
|---|---|---|
| Search while typing (avg / worst) | 1.5 / 3.3 ms | 10.8 / 22 ms |
| Launch, index up to date | 63 ms | 344 ms |
| Launch after deleting `Index/` | 0.26 s | 2.5 s |

In Instruments, the app's signposts appear under the subsystem `alan.cookerz` ("Search", "Index check").

## Roadmap

Not part of the POC, but the design leaves room for:

- iCloud folder sync (no subscription)
- Pantry with expiry dates and buy links
- Meal calendar tied to the pantry and a grocery list
- Share-sheet import using a language model, website parsing
- Personal notes UI (the `notes` field already exists)
- macOS app reusing `CookerzCore`
- AltStore re-signing
