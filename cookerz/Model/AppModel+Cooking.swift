import CookerzCore
import Foundation

extension AppModel {
    func progress(for recipeID: UUID) -> CookingProgress {
        progress[recipeID] ?? CookingProgress()
    }

    /// Toggles a step, auto-checking ingredients once every step using them is done,
    /// and unchecking the step's ingredients when it's unchecked (they're needed again).
    /// - Parameter usages: ingredient → steps mentioning it (`IngredientMentions.usages(in:)`).
    func toggleStep(_ step: Int, recipeID: UUID, usages: [IngredientRef: [Int]]) {
        var current = progress(for: recipeID)
        let ingredientsInStep = usages.filter { $0.value.contains(step) }
        if current.doneSteps.contains(step) {
            current.doneSteps.remove(step)
            current.doneIngredients.subtract(ingredientsInStep.keys)
        } else {
            current.doneSteps.insert(step)
            for (ref, steps) in ingredientsInStep where steps.allSatisfy(current.doneSteps.contains) {
                current.doneIngredients.insert(ref)
            }
        }
        progress[recipeID] = current.isEmpty ? nil : current
    }

    func toggleIngredient(_ ref: IngredientRef, recipeID: UUID) {
        var current = progress(for: recipeID)
        if current.doneIngredients.remove(ref) == nil {
            current.doneIngredients.insert(ref)
        }
        progress[recipeID] = current.isEmpty ? nil : current
    }

    func resetProgress(for recipeID: UUID) {
        progress[recipeID] = nil
    }
}

/// What the cook has checked off in one recipe: steps done, ingredients no longer needed.
/// Indices refer to the recipe as stored (scaling doesn't change them; editing may).
struct CookingProgress: Equatable {
    var doneSteps: Set<Int> = []
    var doneIngredients: Set<IngredientRef> = []

    var isEmpty: Bool { doneSteps.isEmpty && doneIngredients.isEmpty }
}
