import CookerzCore
import SwiftUI

/// The recipe screen's toolbar. iPhone: groceries and Edit, Done Cooking once cooking has
/// started, the rest in the overflow menu. Mac: groceries and Edit together, Done Cooking once
/// cooking has started, keep-awake, then everything else in one ••• menu.
struct RecipeDetailToolbar: ToolbarContent {
    /// The recipe as stored.
    let recipe: Recipe
    /// Servings shown, when changed from the stored ones (what the grocery button adds).
    let targetServings: Int?
    @Binding var isEditing: Bool
    @Binding var isFinishingCooking: Bool
    @Binding var isConfirmingDelete: Bool
    /// Bumped when the recipe is added to or removed from the grocery list (drives the haptic).
    @Binding var groceryChangeCount: Int

    @Environment(AppModel.self) private var model

    private var isCooking: Bool { !model.progress(for: recipe.id).isEmpty }

    var body: some ToolbarContent {
        #if os(macOS)
        ToolbarItemGroup(placement: .primaryAction) {
            groceryButton
            Button("Edit", systemImage: "pencil") { isEditing = true }
                .help("Edit this recipe")
        }
        if isCooking {
            ToolbarItem(placement: .primaryAction) {
                doneCookingButton
                    .help("Finish cooking and update the pantry")
            }
        }
        KeepAwakeToolbarItem()
        ToolbarItem(placement: .primaryAction) {
            Menu("More", systemImage: "ellipsis") {
                if isCooking {
                    resetProgressButton
                } else {
                    doneCookingButton
                }
                pinButton
                Divider()
                deleteButton
            }
            .menuIndicator(.hidden)
        }
        #else
        ToolbarItem(placement: .primaryAction) {
            groceryButton
        }
        ToolbarItem(placement: .primaryAction) {
            Button("Edit") { isEditing = true }
        }
        // Prominent once cooking has started, otherwise tucked in the menu.
        ToolbarItem(placement: isCooking ? .primaryAction : .secondaryAction) {
            doneCookingButton
        }
        if isCooking {
            ToolbarItem(placement: .secondaryAction) {
                resetProgressButton
            }
        }
        ToolbarItem(placement: .secondaryAction) {
            pinButton
        }
        ToolbarItem(placement: .secondaryAction) {
            deleteButton
        }
        #endif
    }

    /// Cart toggle: adds every ingredient (at the servings shown) to the grocery list, or, when the
    /// recipe is already there with something left to buy, removes its lines. Never duplicates.
    private var groceryButton: some View {
        let isInList = model.groceries.containsRecipe(recipe.id)
        return Button(
            isInList ? "Remove from Grocery List" : "Add to Grocery List",
            systemImage: isInList ? "cart.fill" : "cart.badge.plus"
        ) {
            if isInList {
                model.removeGroceries(fromRecipe: recipe.id)
            } else if model.addToGroceries(targetServings.map { recipe.scaled(toServings: $0) } ?? recipe) == 0 {
                return
            }
            groceryChangeCount += 1
        }
        .contentTransition(.symbolEffect(.replace))
    }

    private var doneCookingButton: some View {
        Button("Done Cooking", systemImage: "fork.knife.circle") { isFinishingCooking = true }
    }

    private var resetProgressButton: some View {
        Button("Reset Progress", systemImage: "arrow.counterclockwise") {
            withAnimation { model.resetProgress(for: recipe.id) }
        }
    }

    private var pinButton: some View {
        let isPinned = model.isPinned(recipe.id)
        return Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") {
            model.setPinned(!isPinned, recipe.id)
        }
    }

    private var deleteButton: some View {
        Button("Delete", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
    }
}
