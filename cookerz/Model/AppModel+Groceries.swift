import CookerzCore
import Foundation

extension AppModel {
    /// Sends every ingredient of `recipe` (as shown, i.e. already scaled) to the grocery list.
    /// This is the single entry point for recipes. Lines store the full need; what the pantry
    /// already covers is subtracted when the list is shown (`GroceryItem.need(given:)`).
    /// - Returns: the number of ingredients added.
    @discardableResult
    func addToGroceries(_ recipe: Recipe) -> Int {
        let ingredients = recipe.ingredients
        return updateGroceries { $0.add(ingredients, fromRecipe: recipe.id, title: recipe.title) }
    }

    /// Adds a line typed by hand. Returns `false` when the text is blank.
    @discardableResult
    func addGroceryItem(_ text: String) -> Bool {
        updateGroceries { $0.addManual(text) }
    }

    func toggleGrocery(_ id: GroceryItem.ID) {
        updateGroceries { $0.toggle(id, now: Recipe.timestamp()) }
    }

    func removeGrocery(_ id: GroceryItem.ID) {
        updateGroceries { $0.remove(id) }
    }

    func removeCheckedGroceries() {
        updateGroceries { $0.removeChecked() }
    }

    func removeGroceries(fromRecipe recipeID: UUID) {
        updateGroceries { $0.removeItems(fromRecipe: recipeID) }
    }

    func removeAllGroceries() {
        updateGroceries { $0.removeAll() }
    }

    func loadGroceries() async {
        guard let groceryStore else { return }
        do {
            groceries = try await groceryStore.load()
        } catch {
            errorMessage = "Could not open the grocery list: \(error.localizedDescription)"
        }
    }

    /// Applies a change, then saves the whole list in the background, after any earlier save.
    func updateGroceries<Result>(_ change: (inout GroceryList) -> Result) -> Result {
        let result = change(&groceries)
        if let groceryStore {
            let snapshot = groceries
            grocerySave = Task { [previous = grocerySave] in
                await previous?.value
                do {
                    try await groceryStore.save(snapshot)
                } catch {
                    errorMessage = "Could not save the grocery list: \(error.localizedDescription)"
                }
            }
        }
        return result
    }
}
