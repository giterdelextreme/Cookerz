import CookerzCore
import SwiftUI

/// Editable copy of a recipe. Ingredients and steps get stable identities for the form.
struct RecipeDraft {
    var title: String
    var summary: String
    var prepMinutes: Int?
    var cookMinutes: Int?
    var servings: Int?
    var tagsText: String
    var sourceURLText: String
    /// Sub-recipes; always at least one (possibly unnamed) group while editing.
    var groups: [IngredientGroupDraft]
    var steps: [StepDraft]

    init(_ recipe: Recipe) {
        title = recipe.title
        summary = recipe.summary
        prepMinutes = recipe.prepMinutes
        cookMinutes = recipe.cookMinutes
        servings = recipe.servings
        tagsText = recipe.tags.joined(separator: ", ")
        sourceURLText = recipe.sourceURL?.absoluteString ?? ""
        groups = recipe.ingredientGroups.isEmpty
            ? [IngredientGroupDraft()]
            : recipe.ingredientGroups.map { IngredientGroupDraft($0) }
        steps = recipe.steps.map { StepDraft(text: $0) }
    }

    /// Groups as they will be saved: empty rows and empty groups dropped.
    var ingredientGroups: [IngredientGroup] {
        groups.compactMap(\.group)
    }

    /// Header for a group in a multi-group form: its name, or "Sub-recipe 2" while unnamed.
    func title(ofGroup id: IngredientGroupDraft.ID) -> String {
        guard let position = groups.firstIndex(where: { $0.id == id }) else { return "" }
        let name = groups[position].name.trimmed
        return name.isEmpty ? String(localized: "Sub-recipe \(position + 1)") : name
    }

    var isValid: Bool {
        !title.trimmed.isEmpty
    }

    /// Builds the recipe to save, keeping identity, creation date and fields the form doesn't edit (notes).
    func makeRecipe(basedOn original: Recipe?) -> Recipe {
        var recipe = original ?? Recipe(title: "")
        recipe.title = title.trimmed
        recipe.summary = summary.trimmed
        recipe.prepMinutes = prepMinutes.flatMap { $0 > 0 ? $0 : nil }
        recipe.cookMinutes = cookMinutes.flatMap { $0 > 0 ? $0 : nil }
        recipe.servings = servings.flatMap { $0 > 0 ? $0 : nil }
        recipe.tags = Self.uniqueTags(from: tagsText)
        recipe.sourceURL = URL(string: sourceURLText.trimmed).flatMap { $0.scheme == nil ? nil : $0 }
        recipe.ingredientGroups = ingredientGroups
        recipe.steps = steps.map(\.text.trimmed).filter { !$0.isEmpty }
        recipe.updatedAt = Recipe.timestamp()
        return recipe
    }

    /// Comma-separated input, trimmed, de-duplicated case-insensitively, order kept.
    static func uniqueTags(from text: String) -> [String] {
        var seen = Set<String>()
        return text.split(separator: ",")
            .map { String($0).trimmed }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
}

struct IngredientGroupDraft: Identifiable {
    let id = UUID()
    var name = ""
    var ingredients: [IngredientDraft] = []

    init() {}

    init(_ group: IngredientGroup) {
        name = group.name
        ingredients = group.ingredients.map { IngredientDraft($0) }
    }

    /// `nil` when no ingredient row is filled in.
    var group: IngredientGroup? {
        let ingredients = ingredients.compactMap(\.ingredient)
        guard !ingredients.isEmpty else { return nil }
        return IngredientGroup(name: name.trimmed, ingredients: ingredients)
    }
}

struct IngredientDraft: Identifiable {
    let id = UUID()
    var quantity: Double?
    var unit = ""
    var name = ""
    var note = ""

    init() {}

    init(_ ingredient: Ingredient) {
        quantity = ingredient.quantity
        unit = ingredient.unit ?? ""
        name = ingredient.name
        note = ingredient.note ?? ""
    }

    /// `nil` for rows left empty.
    var ingredient: Ingredient? {
        let name = name.trimmed
        guard !name.isEmpty else { return nil }
        return Ingredient(
            quantity: quantity,
            unit: unit.trimmed.isEmpty ? nil : unit.trimmed,
            name: name,
            note: note.trimmed.isEmpty ? nil : note.trimmed
        )
    }
}

struct StepDraft: Identifiable {
    let id = UUID()
    var text = ""
    /// Cursor / selection in the step's text field, used to insert ingredient markup.
    var selection: TextSelection?

    /// Replaces the selection (or appends, when there is none) with `markup`, adding
    /// spaces so it doesn't stick to neighbouring words, and puts the cursor after it.
    mutating func insert(_ markup: String) {
        var range = text.endIndex..<text.endIndex
        if case .selection(let selected)? = selection?.indices,
           selected.lowerBound >= text.startIndex, selected.upperBound <= text.endIndex {
            range = selected
        }
        var insertion = markup
        if range.lowerBound > text.startIndex, !text[text.index(before: range.lowerBound)].isWhitespace {
            insertion = " " + insertion
        }
        // A space after the mention, unless whitespace or punctuation already follows it.
        let needsTrailingSpace = range.upperBound == text.endIndex
            || !(text[range.upperBound].isWhitespace || text[range.upperBound].isPunctuation)
        if needsTrailingSpace {
            insertion += " "
        }
        let offset = text.distance(from: text.startIndex, to: range.lowerBound) + insertion.count
        text.replaceSubrange(range, with: insertion)
        selection = TextSelection(insertionPoint: text.index(text.startIndex, offsetBy: offset))
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
