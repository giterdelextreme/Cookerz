# Cookerz features in detail

How each feature behaves. For the short overview, see the [README](../README.md); for the code and storage, see [ARCHITECTURE.md](ARCHITECTURE.md).

## Recipes

- **Content**: title, description, structured ingredients (quantity, unit, name, note), steps, prep and cook time, servings, tags and source URL.
- **Sub-recipes**: ingredients can be split into named groups ("Dish", "Sauce"). Steps stay one shared list in cooking order.
- **Ingredient links**: ingredients mentioned in steps are highlighted. Tapping one scrolls to it in the ingredient list, and tapping a highlighted ingredient name scrolls to the step(s) that use it. In step text, `@{flour}`, `@{olive oil}` and `@{Sauce/butter}` link explicitly (`@flour` also works). Other ingredient names are detected automatically, ignoring case, accents and simple plurals. The `@` button on each step in the editor inserts the markup.
- **Photos**: from the photo library or the camera. On save they're downscaled to a ~256 px thumbnail and a ~1024 px detail image, both HEIC.
- **Reorder and pin**: drag recipes to reorder them (long-press and drag on iPhone, drag on the Mac). Pinned recipes stay in a "Pinned" section at the top, which can be reordered too. Swipe right on iPhone, right-click on the Mac, or use Pin in the recipe's toolbar. New and imported recipes appear first, just below the pinned ones. Search results stay ranked by relevance (matching pinned recipes first) and can't be dragged.
- **Tag filter**: a recipe must have **all** selected tags.

## Importing

The **+** button on the recipe list offers New Recipe, Import from Link and Paste Recipe JSON.

- **Import from Link**: fetches the page and reads its schema.org `Recipe` JSON-LD, without AI. It takes the title, description, servings, times, tags, ingredients, steps and main photo. Ingredient lines are split into quantity, unit, name and note, in English and French. For pages without recipe data, Cookerz offers to copy the AI prompt along with the page's text.
- **Share sheet (iPhone)**: share a web page or text containing a link to **Cookerz**. The link is queued and imported when the app opens or comes back to the foreground. A single imported recipe opens on the Recipes tab. A link without a recipe opens Import from Link with the AI-prompt fallback.
- **Paste Recipe JSON**: creates a recipe from JSON produced by an AI assistant using the Cookerz prompt ([ai-recipe-prompt.md](ai-recipe-prompt.md), also copyable from the app) or the [cookerz-recipe skill](skills/cookerz-recipe/).
- **US units become metric**: recipes imported from a link or as JSON are saved in metric. Cups of common dry ingredients become grams (built-in weight table). Other cups and fl oz, pints, quarts and gallons become volumes. Oz, lb and sticks of butter become grams. °F, inches and ounce package sizes in steps and notes become °C, cm and g. Teaspoons and tablespoons are kept as they are.

## Search

Ranked full-text search (SQLite FTS5) with prefix matching as you type. It ignores accents and case, so "creme" finds "Crème".

## Cooking

- **Scaling**: change the servings in the detail view to recalculate quantities and convert them to practical kitchen units (see [Scaling rules](#scaling-rules)). "Save as N Servings" rewrites the stored recipe.
- **Step timers**: durations in steps ("3 minutes") get a clock button that starts a timer. Several timers can run at once. They're shown in a tray at the bottom of the screen, with an alarm when they finish.
- **Checking off**: tap an ingredient's circle or a step's number to cross it out. When you check a step, an ingredient is also checked once every step that uses it is done. Progress is kept in memory only.
- **Keep awake**: the cup button in each tab's toolbar keeps the iPhone screen on, or keeps the Mac and its display awake, until you tap it again or quit the app. On the Mac it's also View → Keep Mac Awake (⇧⌘K).

## Grocery list

- The cart button on a recipe adds all its ingredients at the servings shown. While the recipe is on the list, the button is a filled cart, and tapping it removes them again. A recipe is never added twice.
- Each ingredient gets one line, even when it appears several times in a recipe or in several recipes. Names match ignoring case, accents and simple plurals. Amounts are added up when their units allow it (g with kg, spoons with ml/cl/dl/l, identical other units, counts). Otherwise they're shown side by side ("100 g + 2 tbsp butter"). Each line lists the recipes that need it, with each one's share.
- **Pantry-aware**: the pantry is subtracted when the list is shown. Two recipes needing the same ingredient share what's at home instead of each counting it in full. Partly covered lines show what's left to buy ("Need 2 · you have 1"). Fully covered lines move to an "Already in Pantry" section. When the amounts can't be compared, the line keeps the full amount with a reminder to check at home. Pieces round up, and the tab badge counts only what's left to buy.
- **+** opens a quick-add sheet. Hand-typed lines are read like ingredient lines ("2 onions" → 2 onion) and merge with matching unchecked lines. Counted items read "onion ×2". Hand-typed lines are never reduced by the pantry.
- Tap a line to cross it off. Checked lines move to the bottom and are never merged into again. Lines can be swiped away or removed per recipe. Clear Checked, Put Away and clearing everything are in the ••• menu.

## Pantry

- Everything at home, each item made of packs with their own amount, unit and optional expiry and opened dates. Items also have notes, a buy link and a low-stock threshold.
- The list is sorted by expiry and colour-coded, and the tab badge counts expiring items. "Add Pack" is prefilled from the last pack.
- **Put Away** on the grocery list moves checked lines into the pantry. Hand-typed lines that match no pantry item (dish soap, detergent…) start unselected.
- Recipes mark the ingredients you have at home. "Done Cooking" subtracts what was used, earliest-expiring packs first.
- Expiry reminders are sent daily at 9:00, a chosen number of days ahead.

## iCloud folder sync

In ••• → Settings, pick a folder in iCloud Drive to use the same recipes, grocery list and pantry on all your devices. To share with someone, share the folder from the Files app and pick it in Cookerz on their device. Pull down on any list, or come back to the app, to pick up changes; only the items that changed are read. Without a folder, everything stays on the device. [ARCHITECTURE.md](ARCHITECTURE.md#storage-and-sync) explains how sync works.

## Mac app

A three-column window: sidebar (Recipes, Groceries, Pantry), recipe list and the open recipe. Each column has its own toolbar buttons. A recipe page has a photo header with the title over it, and the ingredients are in a card beside the steps (stacked when the window is narrow). Groceries and Pantry fill the window. Settings is Cookerz → Settings… (⌘,), and View → Refresh (⌘R) replaces pull-to-refresh.

## Debug tools

Debug builds only: seed 1,000 or 10,000 fake recipes and time index rebuilds and searches. On the Mac they're in the sidebar.

## Scaling rules

At the original servings, quantities are shown exactly as entered. When scaled, metric units are converted to practical ones (1 tsp = 5 ml, 1 tbsp = 15 ml). Imported US units have already been converted to metric (see [Importing](#importing)). Units Cookerz doesn't recognise, such as cups typed by hand, are only multiplied.

| Input | Result |
|---|---|
| Spoons (tsp, tbsp) | < 1 tbsp → tsp (nearest ¼) · 1–8 tbsp → tbsp (nearest ½) · > 8 tbsp → dl, or l from 1 l |
| Metric volume (ml, cl, dl, l) | < 15 ml → tsp · 15–45 ml → tbsp · up to 1 l → original unit (l falls back to ml) · ≥ 1 l → l |
| Mass (g, kg) | < 1000 g → g (0.5 g steps under 10 g, otherwise 5 g) · ≥ 1000 g → kg |

Output always uses the short English labels (tsp, tbsp, g, kg, ml, cl, dl, l). English and French unit names are recognised on input (e.g. `c. à c.`, `cuillère à soupe`, `grammes`).
