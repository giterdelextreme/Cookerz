import Foundation

public enum RecipeImportError: Error, Equatable, LocalizedError {
    /// The text contains no `{ … }` JSON object.
    case noJSONObject
    /// The JSON is malformed or has a wrongly typed value; the payload describes where.
    case invalidJSON(String)
    case missingTitle

    public var errorDescription: String? {
        switch self {
        case .noJSONObject: String(localized: "The pasted text contains no recipe JSON object.")
        case .invalidJSON(let detail): String(localized: "The recipe JSON is not valid: \(detail)")
        case .missingTitle: String(localized: "The recipe has no title.")
        }
    }
}

/// Turns recipe JSON produced by an AI assistant (see `docs/ai-recipe-prompt.md`) into a new `Recipe`.
///
/// Tolerant of what chat assistants typically add: Markdown code fences or prose around the
/// JSON, missing `id`/dates/`version`, and both the version-2 `ingredientGroups` and the
/// version-1 `ingredients` layouts. The result always gets a **new id** and fresh
/// timestamps, so an import never overwrites an existing recipe.
public enum RecipeImport {

    public static func recipe(fromPasted text: String, now: Date = .now) throws -> Recipe {
        guard let json = extractJSONObject(from: text) else { throw RecipeImportError.noJSONObject }

        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: Data(json.utf8), options: [.json5Allowed])
        } catch {
            throw RecipeImportError.invalidJSON(String(localized: "it could not be parsed."))
        }
        guard var dictionary = object as? [String: Any] else { throw RecipeImportError.noJSONObject }

        // Identity and dates are ours to assign.
        let stamp = Recipe.timestamp(now)
        dictionary["id"] = UUID().uuidString
        dictionary["version"] = Recipe.currentVersion
        dictionary["createdAt"] = ISO8601DateFormatter().string(from: stamp)
        dictionary["updatedAt"] = ISO8601DateFormatter().string(from: stamp)
        // Ignore an unusable source URL rather than failing the whole import.
        if let source = dictionary["sourceURL"] as? String, URL(string: source)?.scheme == nil {
            dictionary["sourceURL"] = nil
        }

        var recipe: Recipe
        do {
            let data = try JSONSerialization.data(withJSONObject: dictionary)
            recipe = try Recipe.makeDecoder().decode(Recipe.self, from: data)
        } catch let error as DecodingError {
            throw RecipeImportError.invalidJSON(describe(error))
        }
        return try cleaned(recipe)
    }

    /// The outermost `{ … }` in `text`: skips code fences and any prose around the JSON.
    static func extractJSONObject(from text: String) -> String? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else { return nil }
        return String(text[start...end])
    }

    /// Trims every text, drops empty ingredients/groups/steps/tags, rejects a missing title,
    /// and converts US units to metric (`USUnitConverter`).
    static func cleaned(_ recipe: Recipe) throws -> Recipe {
        var recipe = recipe
        recipe.title = recipe.title.trimmed
        guard !recipe.title.isEmpty else { throw RecipeImportError.missingTitle }
        recipe.summary = recipe.summary.trimmed
        recipe.ingredientGroups = recipe.ingredientGroups.compactMap { group in
            let ingredients = group.ingredients.compactMap { ingredient -> Ingredient? in
                let name = ingredient.name.trimmed
                guard !name.isEmpty else { return nil }
                return Ingredient(
                    quantity: ingredient.quantity.flatMap { $0 > 0 ? $0 : nil },
                    unit: ingredient.unit?.trimmed.nilIfEmpty,
                    name: name,
                    note: ingredient.note?.trimmed.nilIfEmpty
                )
            }
            return ingredients.isEmpty ? nil : IngredientGroup(name: group.name.trimmed, ingredients: ingredients)
        }
        recipe.steps = recipe.steps.map(\.trimmed).filter { !$0.isEmpty }
        var seenTags = Set<String>()
        recipe.tags = recipe.tags.map(\.trimmed).filter { !$0.isEmpty && seenTags.insert($0.lowercased()).inserted }
        recipe.notes = recipe.notes?.trimmed.nilIfEmpty
        recipe.prepMinutes = recipe.prepMinutes.flatMap { $0 > 0 ? $0 : nil }
        recipe.cookMinutes = recipe.cookMinutes.flatMap { $0 > 0 ? $0 : nil }
        recipe.servings = recipe.servings.flatMap { $0 > 0 ? $0 : nil }
        // Cups, ounces, °F, inches… become metric, like the rest of Cookerz.
        return USUnitConverter.metricated(recipe)
    }

    /// "ingredientGroups[0].ingredients[2].quantity: expected a number" style message.
    private static func describe(_ error: DecodingError) -> String {
        func path(_ context: DecodingError.Context, appending key: CodingKey? = nil) -> String {
            let keys = context.codingPath + (key.map { [$0] } ?? [])
            let text = keys.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined()
            return text.hasPrefix(".") ? String(text.dropFirst()) : text
        }
        switch error {
        case let .typeMismatch(type, context):
            return "\(path(context)): expected \(type)"
        case let .valueNotFound(type, context):
            return "\(path(context)): missing \(type)"
        case let .keyNotFound(key, context):
            return "\(path(context, appending: key)) is missing"
        case let .dataCorrupted(context):
            return "\(path(context)): \(context.debugDescription)"
        @unknown default:
            return error.localizedDescription
        }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
