import Foundation

/// The shopping list, stored one line per file in `Groceries/` (see `GroceryStore`).
///
/// Ingredients sent from recipes, and lines typed by hand, are merged into one line when their
/// names match (ignoring case, accents and simple plurals), also within one recipe. Amounts are summed
/// when their units can be added (mass with mass, spoons with metric volumes, identical
/// free-text units, counts with counts) and otherwise listed side by side ("100 g + 2 tbsp").
/// Each line keeps every contribution, so removing a recipe subtracts exactly its share.
public struct GroceryList: Codable, Sendable, Hashable {
    /// Schema version written by this build.
    public static let currentVersion = 1

    public var version: Int
    /// In the order they were added (see `displayOrder` for what the UI shows).
    public var items: [GroceryItem]

    public init(items: [GroceryItem] = []) {
        self.version = Self.currentVersion
        self.items = items
    }

    // MARK: Adding

    /// Adds a recipe's ingredients, merging each into the first matching **unchecked** line.
    /// A checked line is never merged into: it was already bought, so more is needed.
    /// Adding a recipe that's already on the list replaces its earlier unchecked share (no duplicates).
    /// - Returns: the number of ingredients added.
    @discardableResult
    public mutating func add(_ ingredients: [Ingredient], fromRecipe recipeID: UUID, title: String) -> Int {
        removeUncheckedShare(of: recipeID)
        var added = 0
        for ingredient in ingredients {
            let name = ingredient.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            let unit = ingredient.unit?.trimmingCharacters(in: .whitespacesAndNewlines)
            let contribution = GroceryContribution(
                recipeID: recipeID, recipeTitle: title,
                quantity: ingredient.quantity, unit: unit?.isEmpty == true ? nil : unit
            )
            merge(contribution, named: name)
            added += 1
        }
        return added
    }

    /// Adds a line typed by hand ("dish soap", "2 lemons", "500 g flour"). A leading amount is
    /// split off like an ingredient line, so "2 onions" joins an existing onion line (adding 2)
    /// or starts one that reads "onion ×2". Text without an amount is kept as typed.
    /// - Returns: `false` when the text is blank.
    @discardableResult
    public mutating func addManual(_ text: String) -> Bool {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return false }
        let parsed = IngredientLineParser.parse(typed)
        if let quantity = parsed.quantity, !parsed.name.isEmpty {
            let name = parsed.note.map { "\(parsed.name) (\($0))" } ?? parsed.name
            merge(GroceryContribution(quantity: quantity, unit: parsed.unit), named: name)
        } else {
            merge(GroceryContribution(), named: typed)
        }
        return true
    }

    /// Adds to the first matching **unchecked** line, else starts a new one. One line per name,
    /// whatever the units: incompatible amounts are listed side by side.
    /// A checked line is never merged into: it was already bought, so more is needed.
    private mutating func merge(_ contribution: GroceryContribution, named name: String) {
        if let index = items.firstIndex(where: { !$0.isChecked && Self.namesMatch($0.name, name) }) {
            items[index].contributions.append(contribution)
        } else {
            items.append(GroceryItem(name: name, contributions: [contribution], position: nextPosition))
        }
    }

    /// Position for a line appended now.
    private var nextPosition: Int {
        (items.map(\.position).max() ?? 0) + 1
    }

    // MARK: Syncing

    /// Builds a list from stored lines, in the order they were added.
    public init(storedItems: [GroceryItem]) {
        self.init(items: storedItems.sorted(by: GroceryItem.addedBefore))
    }

    /// Applies lines added, changed or removed on another device.
    public mutating func apply(_ changes: FolderChanges<GroceryItem>) {
        let removed = Set(changes.removed)
        items.removeAll { removed.contains($0.id) }
        for item in changes.upserted {
            if let index = items.firstIndex(where: { $0.id == item.id }) {
                items[index] = item
            } else {
                items.append(item)
            }
        }
        items.sort(by: GroceryItem.addedBefore)
    }

    // MARK: Editing

    public mutating func toggle(_ id: GroceryItem.ID, now: Date = .now) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].checkedAt = items[index].isChecked ? nil : now
    }

    public mutating func remove(_ id: GroceryItem.ID) {
        items.removeAll { $0.id == id }
    }

    public mutating func removeChecked() {
        items.removeAll(where: \.isChecked)
    }

    /// Drops one recipe's contributions; lines left without any are removed.
    public mutating func removeItems(fromRecipe recipeID: UUID) {
        for index in items.indices {
            items[index].contributions.removeAll { $0.recipeID == recipeID }
        }
        items.removeAll { $0.contributions.isEmpty }
    }

    /// Empties the list.
    public mutating func removeAll() {
        items.removeAll()
    }

    /// Drops a recipe's contributions from unchecked lines only (checked ones were already bought).
    private mutating func removeUncheckedShare(of recipeID: UUID) {
        for index in items.indices where !items[index].isChecked {
            items[index].contributions.removeAll { $0.recipeID == recipeID }
        }
        items.removeAll { $0.contributions.isEmpty }
    }

    // MARK: Reading

    /// Whether the recipe still has something to buy (an unchecked line it contributed to).
    public func containsRecipe(_ recipeID: UUID) -> Bool {
        items.contains { !$0.isChecked && $0.contributions.contains { $0.recipeID == recipeID } }
    }

    /// Whether an unchecked line already covers this name (same matching as merging).
    public func containsUnchecked(named name: String) -> Bool {
        items.contains { !$0.isChecked && Self.namesMatch($0.name, name) }
    }

    /// Unchecked lines in the order added, then checked lines in the order they were checked.
    public var displayOrder: [GroceryItem] {
        let unchecked = items.filter { !$0.isChecked }
        // Stable: lines checked at the same instant keep their insertion order.
        let checked = items.enumerated()
            .compactMap { offset, item in item.checkedAt.map { (date: $0, offset: offset, item: item) } }
            .sorted { ($0.date, $0.offset) < ($1.date, $1.offset) }
            .map(\.item)
        return unchecked + checked
    }

    public var uncheckedCount: Int {
        items.count { !$0.isChecked }
    }

    /// Recipes that contributed to the list, in the order first added.
    public var sourceRecipes: [(id: UUID, title: String)] {
        var seen: Set<UUID> = []
        var result: [(id: UUID, title: String)] = []
        for contribution in items.flatMap(\.contributions) {
            guard let id = contribution.recipeID, seen.insert(id).inserted else { continue }
            result.append((id, contribution.recipeTitle ?? ""))
        }
        return result
    }

    /// Same ingredient, ignoring case, accents and simple plurals ("Egg" ↔ "eggs", "crème" ↔ "creme").
    static func namesMatch(_ a: String, _ b: String) -> Bool {
        IngredientMentions.variants(of: a).contains(IngredientMentions.normalized(b))
            || IngredientMentions.variants(of: b).contains(IngredientMentions.normalized(a))
    }
}

/// One line of the grocery list.
public struct GroceryItem: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    /// Spelling of the first ingredient added to this line.
    public var name: String
    /// What each recipe (or the user, for manual lines) asked for. Never empty.
    public var contributions: [GroceryContribution]
    /// When the line was crossed off; `nil` while still to buy.
    public var checkedAt: Date?
    /// Order in which lines were added (each line is its own file, so the order is stored
    /// per line). Two devices adding at once may pick the same value; the id breaks the tie.
    public var position: Int

    public init(
        id: UUID = UUID(), name: String, contributions: [GroceryContribution],
        checkedAt: Date? = nil, position: Int = 0
    ) {
        self.id = id
        self.name = name
        self.contributions = contributions
        self.checkedAt = checkedAt
        self.position = position
    }

    enum CodingKeys: String, CodingKey {
        case id, name, contributions, checkedAt, position
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        contributions = try container.decode([GroceryContribution].self, forKey: .contributions)
        checkedAt = try container.decodeIfPresent(Date.self, forKey: .checkedAt)
        // Lines saved inside the old single-file list have no position (their array order is used).
        position = try container.decodeIfPresent(Int.self, forKey: .position) ?? 0
    }

    static func addedBefore(_ a: GroceryItem, _ b: GroceryItem) -> Bool {
        (a.position, a.id.uuidString) < (b.position, b.id.uuidString)
    }

    public var isChecked: Bool { checkedAt != nil }

    /// Typed by hand rather than sent from a recipe.
    public var isManual: Bool { contributions.allSatisfy { $0.recipeID == nil } }

    /// Distinct titles of the recipes that need this line, in the order added.
    public var recipeTitles: [String] {
        var seen: Set<UUID> = []
        return contributions.compactMap { c in
            guard let id = c.recipeID, seen.insert(id).inserted else { return nil }
            return c.recipeTitle
        }
    }

    /// The amounts to buy, one per unit family, in the order first added
    /// (e.g. `[100 g, 2 tbsp]` when one recipe uses butter by weight and another by the spoon).
    ///
    /// Within a family, a single quantified contribution is shown exactly as entered. Several are
    /// summed: mass and volume in base units, then converted to a usable unit (like scaling);
    /// other units and counts are added and rounded to 0.01. Unquantified contributions
    /// ("salt") don't count; if none is quantified, the array is empty.
    public var totals: [Ingredient] {
        AmountSum.totals(contributions.map { ($0.quantity, $0.unit) }, name: name)
    }

    /// The amount part of the line, e.g. "500 g" or "100 g + 2 tbsp"; `nil` when nothing is quantified.
    public func amount(locale: Locale = .current) -> String? {
        let parts = totals.compactMap { QuantityFormatter.amount(for: $0, locale: locale) }
        return parts.isEmpty ? nil : parts.joined(separator: " + ")
    }
}

/// What one recipe (or the user) added to a grocery line.
public struct GroceryContribution: Codable, Sendable, Hashable {
    /// `nil` for lines typed by hand.
    public var recipeID: UUID?
    /// Title at the time it was added (shown under the line).
    public var recipeTitle: String?
    public var quantity: Double?
    public var unit: String?

    public init(recipeID: UUID? = nil, recipeTitle: String? = nil, quantity: Double? = nil, unit: String? = nil) {
        self.recipeID = recipeID
        self.recipeTitle = recipeTitle
        self.quantity = quantity
        self.unit = unit
    }
}

/// Units that can be added together (`Hashable`: groups a line's amounts). Spoons and metric volumes share `.volume` (all in ml).
enum UnitFamily: Hashable {
    case mass
    case volume
    /// Free-text unit ("cup", "pinch"), normalized.
    case other(String)
    /// No unit: pieces ("3 eggs").
    case count

    init(_ unit: String?) {
        guard let unit, !unit.isEmpty else { self = .count; return }
        switch KitchenUnit(recognizing: unit)?.kind {
        case .mass: self = .mass
        case .spoon, .metricVolume: self = .volume
        case nil: self = .other(KitchenUnit.normalize(unit))
        }
    }
}

/// Adds amounts up per unit family (shared by grocery lines and pantry products).
enum AmountSum {
    /// One total per unit family, in the order first seen. A family with a single amount keeps
    /// it exactly as entered; several are summed: mass and volume in base units, then converted
    /// to a usable unit (like scaling); other units and counts are added and rounded to 0.01.
    /// Unquantified amounts are ignored.
    static func totals(_ amounts: [(quantity: Double?, unit: String?)], name: String) -> [Ingredient] {
        var families: [UnitFamily] = []
        var byFamily: [UnitFamily: [(quantity: Double, unit: String?)]] = [:]
        for amount in amounts {
            guard let quantity = amount.quantity else { continue }
            let family = UnitFamily(amount.unit)
            if byFamily[family] == nil { families.append(family) }
            byFamily[family, default: []].append((quantity, amount.unit))
        }
        return families.compactMap { family in
            byFamily[family].flatMap { total(of: $0, name: name) }
        }
    }

    /// Sum of quantities that all belong to one unit family.
    private static func total(of quantified: [(quantity: Double, unit: String?)], name: String) -> Ingredient? {
        guard let first = quantified.first else { return nil }
        if quantified.count == 1 {
            return Ingredient(quantity: first.quantity, unit: first.unit, name: name)
        }
        if let unit = first.unit.flatMap(KitchenUnit.init(recognizing:)) {
            let (value, outUnit) = IngredientScaler.usableAmount(base: baseAmount(quantified), from: unit)
            return Ingredient(quantity: value, unit: outUnit.rawValue, name: name)
        }
        let sum = quantified.reduce(0.0) { $0 + $1.quantity }
        return Ingredient(quantity: IngredientScaler.round(sum, step: 0.01), unit: first.unit, name: name)
    }

    /// Amount in the family's base unit (ml or g); unrecognised units count as-is.
    static func baseAmount(_ quantified: [(quantity: Double, unit: String?)]) -> Double {
        quantified.reduce(0.0) { sum, c in
            sum + c.quantity * (c.unit.flatMap(KitchenUnit.init(recognizing:))?.baseAmount ?? 1)
        }
    }

    /// `quantity` of `unit` expressed in `target` (same family), or `nil` when they can't be compared.
    static func convert(_ quantity: Double, from unit: String?, to target: String?) -> Double? {
        guard UnitFamily(unit) == UnitFamily(target) else { return nil }
        guard let from = unit.flatMap(KitchenUnit.init(recognizing:)),
              let to = target.flatMap(KitchenUnit.init(recognizing:)) else { return quantity }
        return quantity * from.baseAmount / to.baseAmount
    }
}
