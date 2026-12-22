# Cookerz

A native, lightweight cooking app for iPhone and Mac. This repository is the **proof of concept**: store, index, search and scale recipes, each with a small photo, using as few resources as possible.

No subscription, no server (sync goes through your own iCloud Drive), no third-party dependencies.

## Features (POC)

- **Recipes**: title, description, structured ingredients (quantity, unit, name, note), steps, prep and cook time, servings, tags, source URL.
- **Sub-recipes**: ingredients can be split into named groups ("Dish", "Sauce"). Steps stay one shared list in cooking order.
- **Ingredient links**: ingredients mentioned in steps are shown in blue. Tapping one scrolls to it in the ingredient list, and tapping a blue ingredient name scrolls to the step(s) that use it. In step text, `@{flour}`, `@{olive oil}` and `@{Sauce/butter}` link explicitly (`@flour` is also accepted); other ingredient names are detected automatically (ignoring case, accents and simple plurals). The `@` button on each step in the editor inserts the markup.
- **AI import**: "Paste Recipe JSON" creates a recipe from JSON produced by an AI assistant using the Cookerz prompt (`docs/ai-recipe-prompt.md`, also copyable from the app) or the skill in `docs/skills/cookerz-recipe/`.
- **Photos**: from the photo library or the camera. They are downscaled on save to a ~256 px thumbnail and a ~1024 px detail image, both HEIC.
- **Search**: ranked full-text search (SQLite FTS5) with prefix matching as you type. It ignores accents and case ("creme" finds "Crème").
- **Reorder and pin**: drag recipes to reorder them (long-press and drag on iPhone, drag on the Mac). Pin a recipe to keep it in a "Pinned" section at the top, which can be reordered too: swipe right on iPhone, right-click on the Mac, or use Pin in the recipe's toolbar. New and imported recipes appear first, just below the pinned ones. Search results stay ranked by relevance (matching pinned recipes first) and can't be dragged. The arrangement is saved in `RecipeOrder.json` in the data folder, so it syncs with the iCloud folder; if two devices change it, the last one wins.
- **Tag filter**: a recipe must have **all** selected tags.
- **Scaling**: change the servings in the detail view and quantities are recalculated and converted to practical kitchen units. "Save as N Servings" rewrites the stored recipe.
- **Step timers**: durations in steps ("3 minutes") get a clock button that starts a timer. Several timers can run at once and are shown in a tray at the bottom of the screen, with an alarm when they finish.
- **Checking off while cooking**: tap an ingredient's circle or a step's number to cross it out. Checking a step also checks its ingredients once every step using them is done. Progress is kept in memory only.
- **Grocery list** (Groceries tab): the cart button on a recipe adds all its ingredients at the servings shown; while the recipe is on the list, the button is a filled cart and tapping it removes them again (a recipe is never added twice). Each ingredient gets one line, even when it appears several times in a recipe or in several recipes (names match ignoring case, accents and simple plurals). Amounts are added when their units allow it (g with kg, spoons with ml/cl/dl/l, identical other units, counts) and otherwise shown side by side ("100 g + 2 tbsp butter"). The recipes that need a line are listed under it, with each one's share. Tap a line to cross it off; checked lines move to the bottom and are never merged into again. Lines can also be typed by hand, swiped away, cleared once checked, removed per recipe, or all cleared at once.
- **Pantry** (Pantry tab): everything at home, each item made of packs with their own amount, unit, and optional expiry and opened dates. Items also have notes, a buy link and a low-stock threshold. The list is sorted by expiry and colour-coded, and the tab badge counts expiring items. "Add Pack" is prefilled from the last pack. "Put Away" on the grocery list moves checked lines into the pantry. Recipes mark ingredients that are at home, and "Done Cooking" subtracts what was used, earliest-expiring packs first. Expiry reminders are sent daily at 9:00, a chosen number of days ahead.
- **iCloud folder sync** (••• → Settings): pick a folder in iCloud Drive to use the same recipes, grocery list and pantry on all your devices. To share with someone, share the folder from the Files app and pick it in Cookerz on their device. Pull down on any list, or come back to the app, to pick up changes; only the items that changed are read. Without a folder, everything stays on the device.
- **Keep awake**: the cup button in each tab's toolbar keeps the screen on (iPhone) or stops the Mac and its display from going to sleep (Mac) until you tap it again or quit the app. On the Mac it's also View → Keep Mac Awake (⇧⌘K).
- **Mac app**: the same three tabs as a sidebar. Recipes shows the list and the open recipe side by side; pages are centred at a readable width, and text is slightly larger than the Mac default. Settings opens from the gear button or Cookerz → Settings… (⌘,), and View → Refresh (⌘R) replaces pull-to-refresh.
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
CookerzCore/            Local Swift package: all platform-neutral logic (shared by the iOS and macOS app)
  Models/               Recipe, IngredientGroup, Ingredient (Codable, Sendable, schema `version` 2); IngredientMentions (step links)
  Import/               RecipeImport: pasted AI JSON → new Recipe; the AI prompt text
  Storage/RecipeStore   actor; one folder per recipe = source of truth
  Storage/FileAccess    Coordinated file I/O for iCloud, per-item JSON folders, manifest diff, merge between roots
  Groceries/            GroceryList (merging, ordering) and GroceryStore (one JSON per line)
  Pantry/               Pantry model and PantryStore (one JSON per product)
  Ordering/             RecipeOrder (pinned + custom order) and RecipeOrderStore (RecipeOrder.json)
  Search/SearchIndex    actor; SQLite FTS5 over the system SQLite C API (rebuildable cache)
  Images/ImageProcessor ImageIO downsampling + HEIC encoding (never decodes the full bitmap)
  Scaling/              Ingredient scaling, unit recognition, quantity formatting
  RecipeLibrary         Coordinates store + index (incremental sync, rebuild)
  Debug/                Fake recipe generator (DEBUG only)
cookerz/                iOS and macOS app, one multiplatform target (SwiftUI, @Observable, Liquid Glass): UI only
```

### On-disk layout

The data lives in `Application Support/Cookerz/` until the user picks an iCloud Drive folder (Settings → Choose iCloud Folder…). That folder can be shared with other people from the Files app. The choice is per device and stored as a security-scoped bookmark.

```
<data root>/Recipes/<uuid>/recipe.json, thumb.heic, photo.heic
<data root>/Groceries/<uuid>.json      # one grocery line per file
<data root>/Pantry/<uuid>.json         # one pantry product (with its packs) per file
Application Support/Cookerz/Index/index.sqlite   # local only, never synced, safe to delete
Application Support/Cookerz/ImageCache/<uuid>/thumb.heic, photo.heic   # iCloud folder only: on-device image copies, not backed up, safe to delete
```

- No file is shared between items, so two devices editing different items never conflict. Editing the same item on two devices is last-writer-wins for that item only.
- In iCloud, every read and write goes through `NSFileCoordinator`.
- With an iCloud folder, recipe images are copied to this device the first time they're shown (photos also when a recipe is prefetched), so the list and recipes never read them from iCloud again, even if iCloud evicts its local copies. Saving or deleting a recipe updates its copies, a refresh drops the copies of recipes changed elsewhere, and switching storage clears them.
- Each device keeps its own manifest (item id → file modification date), which is never synced. For recipes, the index stores it; for groceries and pantry, the stores keep it in memory. Pull-to-refresh, launch and returning to the foreground stat every file, then read only the files whose dates changed. Items iCloud hasn't downloaded yet are requested and picked up on a later refresh.
- Picking a folder copies this device's data into it; going back to local copies the folder back. Either way, an item is copied only when it's missing or older at the destination, and nothing is deleted.
- The old `GroceryList.json` and `Pantry.sqlite` are migrated once and kept as `*.migrated`.

## Requirements

- Xcode 27.2+
- iOS 26.0+ / macOS 26.6+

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

In Instruments, the app's signposts appear under the subsystem `alan.cookerz` ("Search", "Index check", "Sync").

## Roadmap

Not part of the POC, but the design leaves room for:

- Meal calendar tied to the pantry and the grocery list (recipes sent to the list will first be checked against the pantry)
- Share-sheet import using a language model, website parsing
- Personal notes UI (the `notes` field already exists)
- AltStore re-signing
