import CookerzCore
import Foundation

extension AppModel {
    /// Inserts or replaces a product (after editing it).
    func savePantryProduct(_ product: PantryProduct) {
        pantry.upsert(product)
        persistPantry(saving: [product])
    }

    func deletePantryProduct(_ id: PantryProduct.ID) {
        pantry.remove(id)
        persistPantry(deleting: id)
    }

    /// Adds a pack to the product matching `name` (or a new product).
    func addPantryBatch(name: String, quantity: Double?, unit: String?, expiresOn: PantryDay?) {
        guard let product = pantry.addBatch(
            name: name,
            quantity: quantity,
            unit: unit,
            expiresOn: expiresOn,
            now: Recipe.timestamp()
        ) else { return }
        persistPantry(saving: [product])
    }

    /// Puts products on the grocery list, skipping those already there (unchecked).
    /// - Returns: how many were added.
    @discardableResult
    func addToGroceries(_ products: [PantryProduct]) -> Int {
        updateGroceries { list in
            products.reduce(0) { count, product in
                guard !list.containsUnchecked(named: product.name), list.addManual(product.name) else { return count }
                return count + 1
            }
        }
    }

    /// Moves bought grocery lines into the pantry: each becomes a pack, then leaves the list.
    func putAway(_ lines: [PutAwayLine]) {
        var changed: [PantryProduct.ID] = []
        let now = Recipe.timestamp()
        for line in lines {
            guard let product = pantry.addBatch(
                name: line.name,
                quantity: line.quantity,
                unit: line.unit,
                expiresOn: line.expiresOn,
                now: now
            ) else { continue }
            if !changed.contains(product.id) { changed.append(product.id) }
        }
        persistPantry(saving: changed.compactMap { pantry.product(id: $0) })
        updateGroceries { list in
            for line in lines { list.remove(line.groceryID) }
        }
    }

    /// Subtracts what was used from the pantry and clears the recipe's checkmarks.
    func finishCooking(recipeID: UUID, deductions: [PantryDeduction]) {
        persistPantry(saving: pantry.apply(deductions))
        resetProgress(for: recipeID)
    }

    func loadPantry() async {
        guard let pantryStore else { return }
        do {
            pantry = Pantry(products: try await pantryStore.loadAll())
        } catch {
            errorMessage = "Could not open the pantry: \(error.localizedDescription)"
        }
        pantryReminders.reschedule(for: pantry)
    }

    /// Writes changed products in the background, after any earlier write, and refreshes reminders.
    private func persistPantry(saving products: [PantryProduct] = [], deleting id: PantryProduct.ID? = nil) {
        pantryReminders.reschedule(for: pantry)
        guard let pantryStore, !products.isEmpty || id != nil else { return }
        pantrySave = Task { [previous = pantrySave] in
            await previous?.value
            do {
                try await pantryStore.save(products)
                if let id { try await pantryStore.delete(id) }
            } catch {
                errorMessage = "Could not save the pantry: \(error.localizedDescription)"
            }
        }
    }
}

/// A bought grocery line on its way to the pantry (edited in the Put Away sheet).
struct PutAwayLine {
    var groceryID: GroceryItem.ID
    var name: String
    var quantity: Double?
    var unit: String?
    var expiresOn: PantryDay?
}
