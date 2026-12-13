import Foundation

/// A single ingredient line, e.g. "200 g flour (sifted)".
public struct Ingredient: Codable, Sendable, Hashable {
    /// Amount, or `nil` for unquantified lines such as "a pinch of salt".
    public var quantity: Double?
    /// Free-text unit ("g", "tbsp", "c. à s.", "cup"…). `nil` for countable items ("3 eggs").
    public var unit: String?
    public var name: String
    public var note: String?

    public init(quantity: Double? = nil, unit: String? = nil, name: String, note: String? = nil) {
        self.quantity = quantity
        self.unit = unit
        self.name = name
        self.note = note
    }
}

/// A recipe as stored in `Recipes/<uuid>/recipe.json`.
///
/// Decoding is lenient (missing keys fall back to defaults) so older and newer
/// files keep loading while the schema evolves; `version` records which schema
/// wrote the file.
public struct Recipe: Codable, Sendable, Hashable, Identifiable {
    /// Schema version written by this build.
    public static let currentVersion = 1

    public var version: Int
    public var id: UUID
    public var title: String
    /// Short description. Stored under the JSON key `description`.
    public var summary: String
    public var ingredients: [Ingredient]
    public var steps: [String]
    public var prepMinutes: Int?
    public var cookMinutes: Int?
    public var servings: Int?
    public var tags: [String]
    public var sourceURL: URL?
    /// Personal notes (no UI in the POC yet).
    public var notes: String?
    public var createdAt: Date
    /// Used for last-writer-wins merging once sync arrives.
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        summary: String = "",
        ingredients: [Ingredient] = [],
        steps: [String] = [],
        prepMinutes: Int? = nil,
        cookMinutes: Int? = nil,
        servings: Int? = nil,
        tags: [String] = [],
        sourceURL: URL? = nil,
        notes: String? = nil,
        createdAt: Date = Recipe.timestamp(),
        updatedAt: Date? = nil
    ) {
        self.version = Recipe.currentVersion
        self.id = id
        self.title = title
        self.summary = summary
        self.ingredients = ingredients
        self.steps = steps
        self.prepMinutes = prepMinutes
        self.cookMinutes = cookMinutes
        self.servings = servings
        self.tags = tags
        self.sourceURL = sourceURL
        self.notes = notes
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }

    /// Prep + cook time, or `nil` when neither is set.
    public var totalMinutes: Int? {
        switch (prepMinutes, cookMinutes) {
        case (nil, nil): nil
        case let (prep, cook): (prep ?? 0) + (cook ?? 0)
        }
    }

    /// Current time truncated to whole seconds, so dates survive the ISO-8601
    /// JSON round trip exactly (sub-second precision is not needed for merging).
    public static func timestamp(_ date: Date = .now) -> Date {
        Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    }

    enum CodingKeys: String, CodingKey {
        case version, id, title
        case summary = "description"
        case ingredients, steps, prepMinutes, cookMinutes, servings, tags
        case sourceURL, notes, createdAt, updatedAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        ingredients = try c.decodeIfPresent([Ingredient].self, forKey: .ingredients) ?? []
        steps = try c.decodeIfPresent([String].self, forKey: .steps) ?? []
        prepMinutes = try c.decodeIfPresent(Int.self, forKey: .prepMinutes)
        cookMinutes = try c.decodeIfPresent(Int.self, forKey: .cookMinutes)
        servings = try c.decodeIfPresent(Int.self, forKey: .servings)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        sourceURL = try c.decodeIfPresent(URL.self, forKey: .sourceURL)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        let created = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(timeIntervalSince1970: 0)
        createdAt = created
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? created
    }
}

extension Recipe {
    /// JSON encoder used for `recipe.json` (pretty, sorted keys: diff- and sync-friendly).
    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
