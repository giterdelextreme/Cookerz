import Foundation

/// Everything at home: products, each made of one or more batches (packs) with their own
/// amount and expiration date. Stored one product per file in `Pantry/` (see `PantryStore`).
///
/// Pure value type: the app keeps the whole pantry in memory and saves only changed products.
public struct Pantry: Sendable, Hashable {
    public var products: [PantryProduct]

    public init(products: [PantryProduct] = []) {
        self.products = products
    }

    // MARK: Reading

    public func product(id: PantryProduct.ID) -> PantryProduct? {
        products.first { $0.id == id }
    }

    /// The product a recipe ingredient or grocery line refers to: same name ignoring case,
    /// accents and simple plurals (like grocery merging). Prefers a product that has stock.
    public func product(matching name: String) -> PantryProduct? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let matches = products.filter { GroceryList.namesMatch($0.name, name) }
        return matches.first(where: \.hasStock) ?? matches.first
    }

    /// Products below their low-stock threshold, by name.
    public var lowStock: [PantryProduct] {
        products.filter(\.isLowStock).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Products with at least one batch expired or expiring within `warningDays`.
    public func expiring(today: PantryDay = .today(), warningDays: Int) -> [PantryProduct] {
        products.filter { $0.expiryStatus(today: today, warningDays: warningDays) != .fresh }
    }

    /// How much of the pantry covers one ingredient: `nil` when nothing matches or it's out of stock.
    public func stock(for ingredient: Ingredient) -> PantryStock? {
        guard let product = product(matching: ingredient.name), product.hasStock else { return nil }
        guard let needed = ingredient.quantity,
              let available = product.available(in: ingredient.unit) else { return .unknown }
        return available + 1e-9 >= needed ? .enough : .notEnough
    }

    // MARK: Cooking

    /// What cooking these ingredients would take from the pantry: one row per ingredient that
    /// matches a product. Rows whose amount can be subtracted (quantified, units comparable
    /// with a batch) are `isCompatible` and meant to be pre-selected.
    public func deductionPlan(for ingredients: [Ingredient]) -> [PantryDeduction] {
        ingredients.compactMap { ingredient in
            guard let product = product(matching: ingredient.name), product.hasStock else { return nil }
            let unit = ingredient.unit?.trimmingCharacters(in: .whitespacesAndNewlines)
            return PantryDeduction(
                ingredientName: ingredient.name, productID: product.id,
                quantity: ingredient.quantity, unit: unit?.isEmpty == true ? nil : unit
            )
        }
    }

    /// Subtracts each deduction from its product, taking from the batch that expires first
    /// (opened ones first on ties). Emptied batches are removed; the product stays ("out").
    /// Amounts that can't be compared with a batch's unit are skipped.
    /// - Returns: the products that changed, to be saved.
    @discardableResult
    public mutating func apply(_ deductions: [PantryDeduction]) -> [PantryProduct] {
        var changed: [PantryProduct.ID] = []
        for deduction in deductions {
            guard let quantity = deduction.quantity, quantity > 0,
                  let index = products.firstIndex(where: { $0.id == deduction.productID }) else { continue }
            if products[index].consume(quantity, unit: deduction.unit), !changed.contains(deduction.productID) {
                changed.append(deduction.productID)
            }
        }
        return changed.compactMap { product(id: $0) }
    }

    // MARK: Restocking

    /// Adds a batch to the product matching `name`, or to a new product with that name.
    /// - Returns: the changed or created product, or `nil` when the name is blank.
    @discardableResult
    public mutating func addBatch(
        name: String, quantity: Double?, unit: String?, expiresOn: PantryDay? = nil, now: Date = .now
    ) -> PantryProduct? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let unit = unit?.trimmingCharacters(in: .whitespacesAndNewlines)
        let batch = PantryBatch(
            quantity: quantity, unit: unit?.isEmpty == true ? nil : unit, expiresOn: expiresOn, addedAt: now
        )
        if let existing = product(matching: name), let index = products.firstIndex(where: { $0.id == existing.id }) {
            products[index].batches.append(batch)
            return products[index]
        }
        let product = PantryProduct(name: name, batches: [batch], createdAt: now)
        products.append(product)
        return product
    }

    // MARK: Editing

    /// Inserts or replaces a product (matched by id).
    public mutating func upsert(_ product: PantryProduct) {
        if let index = products.firstIndex(where: { $0.id == product.id }) {
            products[index] = product
        } else {
            products.append(product)
        }
    }

    public mutating func remove(_ id: PantryProduct.ID) {
        products.removeAll { $0.id == id }
    }

    // MARK: Syncing

    /// Applies products added, changed or removed on another device.
    public mutating func apply(_ changes: FolderChanges<PantryProduct>) {
        let removed = Set(changes.removed)
        products.removeAll { removed.contains($0.id) }
        for product in changes.upserted {
            upsert(product)
        }
    }

    /// Storage order: by name, then oldest first.
    static func storedOrder(_ a: PantryProduct, _ b: PantryProduct) -> Bool {
        switch a.name.compare(b.name, options: .caseInsensitive) {
        case .orderedAscending: true
        case .orderedDescending: false
        case .orderedSame: (a.createdAt, a.id.uuidString) < (b.createdAt, b.id.uuidString)
        }
    }
}

/// Whether the pantry covers an ingredient's amount.
public enum PantryStock: Sendable, Hashable {
    case enough
    case notEnough
    /// In stock, but the amounts can't be compared (no quantity, or incompatible units).
    case unknown
}

/// One thing at home ("Flour"), made of batches.
public struct PantryProduct: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    /// Where to buy it again (e.g. an Amazon page).
    public var buyURL: URL?
    /// Free text: brand, pack size, where it's kept…
    public var notes: String?
    /// "Running low" below this amount (in `lowStockUnit`); `nil` for no threshold.
    public var lowStockQuantity: Double?
    public var lowStockUnit: String?
    /// Packs at home, in the order added. Empty means out of stock.
    public var batches: [PantryBatch]
    public var createdAt: Date

    public init(
        id: UUID = UUID(), name: String, buyURL: URL? = nil, notes: String? = nil,
        lowStockQuantity: Double? = nil, lowStockUnit: String? = nil,
        batches: [PantryBatch] = [], createdAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.buyURL = buyURL
        self.notes = notes
        self.lowStockQuantity = lowStockQuantity
        self.lowStockUnit = lowStockUnit
        self.batches = batches
        self.createdAt = createdAt
    }

    /// The amount at home, one total per unit family (summed like grocery lines).
    public var totals: [Ingredient] {
        AmountSum.totals(batches.map { ($0.quantity, $0.unit) }, name: name)
    }

    /// "1.2 kg" or "500 g + 2 jar"; `nil` when no batch is quantified.
    public func amount(locale: Locale = .current) -> String? {
        let parts = totals.compactMap { QuantityFormatter.amount(for: $0, locale: locale) }
        return parts.isEmpty ? nil : parts.joined(separator: " + ")
    }

    /// Has at least one batch that isn't known to be empty.
    public var hasStock: Bool {
        batches.contains { ($0.quantity ?? 1) > 0 }
    }

    public var earliestExpiry: PantryDay? {
        batches.compactMap(\.expiresOn).min()
    }

    /// The most urgent status among the batches.
    public func expiryStatus(today: PantryDay = .today(), warningDays: Int) -> PantryExpiryStatus {
        earliestExpiry?.status(today: today, warningDays: warningDays) ?? .fresh
    }

    /// The packs behind `expiryStatus`: all expired ones, or else all expiring soon; empty when fresh.
    public func urgentBatches(today: PantryDay = .today(), warningDays: Int) -> [PantryBatch] {
        let status = expiryStatus(today: today, warningDays: warningDays)
        guard status != .fresh else { return [] }
        return batches.filter { $0.expiresOn?.status(today: today, warningDays: warningDays) == status }
    }

    /// How much of the product is expired or expiring soon ("300 g"); `nil` when fresh or unquantified.
    public func urgentAmount(today: PantryDay = .today(), warningDays: Int, locale: Locale = .current) -> String? {
        let urgent = urgentBatches(today: today, warningDays: warningDays)
        let parts = AmountSum.totals(urgent.map { ($0.quantity, $0.unit) }, name: name)
            .compactMap { QuantityFormatter.amount(for: $0, locale: locale) }
        return parts.isEmpty ? nil : parts.joined(separator: " + ")
    }

    /// Total in `unit`, summing only batches whose unit is comparable; `nil` when none is.
    public func available(in unit: String?) -> Double? {
        let amounts = batches.compactMap { batch in
            batch.quantity.flatMap { AmountSum.convert($0, from: batch.unit, to: unit) }
        }
        return amounts.isEmpty ? nil : amounts.reduce(0, +)
    }

    /// Below the threshold. Out of stock counts as low; stock in units that can't be compared
    /// with the threshold's doesn't.
    public var isLowStock: Bool {
        guard let threshold = lowStockQuantity else { return false }
        guard hasStock else { return true }
        guard let available = available(in: lowStockUnit) else { return false }
        return available < threshold - 1e-9
    }

    /// Batches in the order they should be used: earliest expiry first (undated last),
    /// opened before unopened, then oldest first.
    public var batchesInUseOrder: [PantryBatch] {
        batches.sorted { a, b in
            switch (a.expiresOn, b.expiresOn) {
            case let (x?, y?) where x != y: return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            default: break
            }
            if (a.openedOn != nil) != (b.openedOn != nil) { return a.openedOn != nil }
            return a.addedAt < b.addedAt
        }
    }

    /// Takes `quantity` of `unit` out of the batches in use order.
    /// - Returns: whether anything changed.
    mutating func consume(_ quantity: Double, unit: String?) -> Bool {
        var remaining = quantity // in `unit`
        var changed = false
        for batch in batchesInUseOrder where remaining > 1e-9 {
            guard let index = batches.firstIndex(where: { $0.id == batch.id }),
                  let inBatch = batches[index].quantity,
                  let wanted = AmountSum.convert(remaining, from: unit, to: batches[index].unit),
                  let inUnit = AmountSum.convert(inBatch, from: batches[index].unit, to: unit) else { continue }
            changed = true
            if wanted >= inBatch - 1e-9 {
                remaining -= inUnit
                batches.remove(at: index)
            } else {
                batches[index].quantity = IngredientScaler.round(inBatch - wanted, step: 0.01)
                remaining = 0
            }
        }
        return changed
    }
}

/// One pack of a product.
public struct PantryBatch: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    /// Amount left; `nil` when not tracked ("some salt").
    public var quantity: Double?
    /// Free text like ingredient units ("g", "jar"); `nil` for pieces.
    public var unit: String?
    public var expiresOn: PantryDay?
    /// When the pack was opened. Stored for reference only.
    public var openedOn: PantryDay?
    public var addedAt: Date

    public init(
        id: UUID = UUID(), quantity: Double? = nil, unit: String? = nil,
        expiresOn: PantryDay? = nil, openedOn: PantryDay? = nil, addedAt: Date = .now
    ) {
        self.id = id
        self.quantity = quantity
        self.unit = unit
        self.expiresOn = expiresOn
        self.openedOn = openedOn
        self.addedAt = addedAt
    }
}

/// An amount to take out of the pantry after cooking.
public struct PantryDeduction: Sendable, Hashable, Identifiable {
    public var id: UUID
    /// The recipe's spelling, for display.
    public var ingredientName: String
    public var productID: PantryProduct.ID
    public var quantity: Double?
    public var unit: String?

    public init(id: UUID = UUID(), ingredientName: String, productID: PantryProduct.ID, quantity: Double?, unit: String?) {
        self.id = id
        self.ingredientName = ingredientName
        self.productID = productID
        self.quantity = quantity
        self.unit = unit
    }
}

public enum PantryExpiryStatus: Sendable, Hashable, Comparable {
    case expired
    case expiringSoon
    case fresh
}

/// A calendar day without time or time zone (expiration dates are printed as days).
/// Stored as `"yyyy-MM-dd"`, which sorts chronologically.
public struct PantryDay: Codable, Sendable, Hashable, Comparable, CustomStringConvertible {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// The day `date` falls on in `calendar`'s time zone.
    public init(_ date: Date, calendar: Calendar = .current) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 2001, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    /// Parses `"yyyy-MM-dd"`.
    public init?(string: String) {
        let parts = string.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        self.init(year: parts[0], month: parts[1], day: parts[2])
    }

    public static func today(calendar: Calendar = .current) -> PantryDay {
        PantryDay(.now, calendar: calendar)
    }

    public var string: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    public var description: String { string }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let day = PantryDay(string: text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected yyyy-MM-dd, got \(text)")
        }
        self = day
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(string)
    }

    /// The given time on this day in `calendar`'s time zone.
    public func date(hour: Int = 0, calendar: Calendar = .current) -> Date? {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))
    }

    public func adding(days: Int) -> PantryDay {
        let calendar = Self.utc
        guard let start = date(calendar: calendar),
              let moved = calendar.date(byAdding: .day, value: days, to: start) else { return self }
        return PantryDay(moved, calendar: calendar)
    }

    /// Whole days from `other` to this day (negative when this day is earlier).
    public func days(since other: PantryDay) -> Int {
        let calendar = Self.utc
        guard let a = other.date(calendar: calendar), let b = date(calendar: calendar) else { return 0 }
        return calendar.dateComponents([.day], from: a, to: b).day ?? 0
    }

    /// Expired the day after this one; "soon" from `warningDays` before, including the day itself.
    public func status(today: PantryDay, warningDays: Int) -> PantryExpiryStatus {
        if self < today { return .expired }
        return days(since: today) <= warningDays ? .expiringSoon : .fresh
    }

    public static func < (a: PantryDay, b: PantryDay) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }

    /// Gregorian in UTC: day arithmetic without daylight-saving surprises.
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }()
}
