# Cookerz architecture

How the app is built and where it stores things. For what each feature does, see [FEATURES.md](FEATURES.md).

Design goals: native, lightweight, as few resources as possible, no server and no third-party dependencies. Sync goes through a folder in the user's own iCloud Drive.

## Requirements

- Xcode 27.2+
- iOS 27.0+ / macOS 26.6+

## Build and test

Open `cookerz.xcodeproj` in Xcode and run the `cookerz` scheme (iPhone or Mac).

Package tests (Swift Testing):

```sh
cd CookerzCore
swift test
```

## Code layout

```
CookerzCore/              Local Swift package: all platform-neutral logic, shared by the iOS and macOS app
  Models/                 Recipe, IngredientGroup, Ingredient (Codable, Sendable, schema `version` 2);
                          IngredientMentions (step ↔ ingredient links); StepDurations (timers found in steps)
  Import/
    RecipeImport          Pasted AI JSON → new Recipe; the AI prompt text (RecipeImport+Prompt)
    WebRecipeImporter     Downloads a page and its main photo
    WebRecipeParser       schema.org Recipe JSON-LD → Recipe (or the page text for the AI fallback)
    IngredientLineParser  Free-text ingredient line → quantity, unit, name, note (English and French)
    PendingLinks          Links queued by the share extension in the App Group container
  Scaling/                IngredientScaler, KitchenUnit (unit recognition), QuantityFormatter,
                          USUnitConverter (US customary → metric on import)
  Groceries/              GroceryList (merging, ordering), GroceryNeed (pantry subtraction), GroceryStore
  Pantry/                 Pantry model, PantryStore, LegacyPantryDatabase (one-time migration)
  Ordering/               RecipeOrder (pinned + custom order) and RecipeOrderStore (RecipeOrder.json)
  Search/                 SearchIndex actor: SQLite FTS5 over the system SQLite C API (rebuildable cache)
  Images/ImageProcessor   ImageIO downsampling + HEIC encoding (never decodes the full bitmap)
  Storage/
    RecipeStore           Actor; one folder per recipe is the source of truth
    FileAccess            Coordinated file I/O for iCloud, manifest diff
    ItemFolder            One JSON file per item (groceries, pantry)
    LibraryMerge          Copies one data root into another when switching storage
    RecipeImageCache      On-device copies of recipe images when using an iCloud folder
  RecipeLibrary           Coordinates store + index (incremental sync, rebuild)
  Debug/                  Fake recipe generator (DEBUG only)
cookerz/                  iOS and macOS app, one multiplatform target (SwiftUI, @Observable, Liquid Glass): UI only
  Model/                  AppModel, cooking timers, keep awake, pantry reminders, storage location
  Views/                  All screens
    RecipeDetail/         The recipe screen, split by part (toolbar, rows, iPhone list, Mac layout)
CookerzSharz/             iPhone share extension (shown as "Cookerz"): queues shared links for the app
Config/                   Info.plist and entitlements
docs/                     These docs, the AI prompt and the cookerz-recipe skill
.swiftlint.yml            SwiftLint rules, checked on every build of the app and the share extension
```

## Storage and sync

The data lives in `Application Support/Cookerz/` until the user picks an iCloud Drive folder (Settings → Choose iCloud Folder…). That folder can be shared with other people from the Files app. The choice is per device and stored as a security-scoped bookmark.

```
<data root>/Recipes/<uuid>/recipe.json, thumb.heic, photo.heic
<data root>/Groceries/<uuid>.json      # one grocery line per file
<data root>/Pantry/<uuid>.json         # one pantry product (with its packs) per file
<data root>/RecipeOrder.json           # pinned recipes and custom order
Application Support/Cookerz/Index/index.sqlite   # local only, never synced, safe to delete
Application Support/Cookerz/ImageCache/<uuid>/thumb.heic, photo.heic   # iCloud folder only: on-device image copies, not backed up, safe to delete
<App Group container>/PendingLinks.json          # iPhone only: links shared from other apps, waiting to be imported
```

- No file is shared between items, so two devices editing different items never conflict. Editing the same item on two devices is last-writer-wins for that item only. `RecipeOrder.json` is also last-writer-wins.
- In iCloud, every read and write goes through `NSFileCoordinator`.
- Each device keeps its own manifest (item id → file modification date), which is never synced. For recipes, the index stores it; for groceries and pantry, the stores keep it in memory. Pull-to-refresh, launch and returning to the foreground check every file's date, then read only the files that changed. Items iCloud hasn't downloaded yet are requested and picked up on a later refresh.
- With an iCloud folder, recipe images are copied to this device the first time they're shown (photos also when a recipe is prefetched), so the list and recipes never read them from iCloud again, even if iCloud evicts its local copies. Saving or deleting a recipe updates its copies, a refresh drops the copies of recipes changed elsewhere, and switching storage clears them.
- Picking a folder copies this device's data into it, and going back to local copies the folder back (`LibraryMerge`). Either way, an item is copied only when it's missing or older at the destination, and nothing is deleted.
- The recipe index is never emptied because of an unreadable or empty iCloud listing.
- Grocery lines store each recipe's full need. What the pantry covers is subtracted only when the list is shown (`GroceryNeed`), so the list follows pantry changes without being rewritten.
- The old `GroceryList.json` and `Pantry.sqlite` are migrated once and kept as `*.migrated`.

## Share extension

`CookerzSharz` (iOS only) accepts a web link, or text containing one, and appends it to `PendingLinks.json` in the `group.alan.cookerz` App Group. The app drains the queue at launch and when it returns to the foreground, then imports each link with `WebRecipeImporter`.

## Performance (debug build, Apple-silicon Mac)

| | 1,000 recipes | 10,000 recipes |
|---|---|---|
| Search while typing (avg / worst) | 1.5 / 3.3 ms | 10.8 / 22 ms |
| Launch, index up to date | 63 ms | 344 ms |
| Launch after deleting `Index/` | 0.26 s | 2.5 s |

In Instruments, the app's signposts appear under the subsystem `alan.cookerz` ("Search", "Index check", "Sync").
