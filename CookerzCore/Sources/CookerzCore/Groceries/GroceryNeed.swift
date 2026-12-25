import Foundation

/// How much of a grocery line still has to be bought once the pantry is taken into account.
///
/// Worked out live from the line's full need (all recipes summed) minus what the pantry holds,
/// so two recipes needing the same ingredient share the pantry instead of each counting it,
/// and the result follows pantry changes without touching the stored list.
public enum GroceryNeed: Sendable, Hashable {
    /// No matching product in stock (or a line typed by hand): buy the whole amount.
    case notInPantry
    /// The pantry covers part of it; `toBuy` is what's left (one amount per unit family).
    case partly(toBuy: [Ingredient], have: String?)
    /// The pantry covers all of it: nothing to buy.
    case covered(have: String?)
    /// In stock, but the amounts can't be compared (e.g. "2 cups" vs "1 kg"): buy the whole amount, check at home.
    case checkAmount(have: String?)

    public var isCovered: Bool {
        if case .covered = self { true } else { false }
    }

    /// The reduced amounts, or `nil` when the line's own totals apply.
    public var toBuy: [Ingredient]? {
        if case .partly(let toBuy, _) = self { toBuy } else { nil }
    }

    /// What the pantry holds ("1.2 kg"), for the captions; `nil` when not in the pantry or unquantified.
    public var have: String? {
        switch self {
        case .notInPantry: nil
        case .partly(_, let have), .covered(let have), .checkAmount(let have): have
        }
    }
}

extension GroceryItem {
    /// This line's need after subtracting `pantry`. Lines typed by hand are never reduced: they were
    /// added on purpose (e.g. a low-stock product sent from the pantry).
    public func need(given pantry: Pantry, locale: Locale = .current) -> GroceryNeed {
        guard !isManual, let product = pantry.product(matching: name), product.hasStock else { return .notInPantry }
        let have = product.amount(locale: locale)
        let needed = totals
        // Nothing quantified ("salt") and some at home: assume it's enough.
        guard !needed.isEmpty else { return .covered(have: have) }

        // Taken from a copy so each amount only uses stock not already counted.
        var stock = product
        var toBuy: [Ingredient] = []
        var reduced = false
        for total in needed {
            guard let quantity = total.quantity else { continue }
            guard let available = stock.available(in: total.unit) else {
                toBuy.append(total) // can't compare with any pack: buy it all
                continue
            }
            let taken = min(available, quantity)
            if taken > 1e-9 {
                _ = stock.consume(taken, unit: total.unit)
                reduced = true
            }
            let missing = quantity - taken
            if missing > 1e-9 {
                toBuy.append(Self.purchasable(missing, unit: total.unit, name: name))
            }
        }
        if toBuy.isEmpty { return .covered(have: have) }
        return reduced ? .partly(toBuy: toBuy, have: have) : .checkAmount(have: have)
    }

    /// The amount to buy as text ("1", "300 g"), given this line's `need`; `nil` when unquantified.
    public func amountToBuy(_ need: GroceryNeed, locale: Locale = .current) -> String? {
        guard let toBuy = need.toBuy else { return amount(locale: locale) }
        let parts = toBuy.compactMap { QuantityFormatter.amount(for: $0, locale: locale) }
        return parts.isEmpty ? nil : parts.joined(separator: " + ")
    }

    /// The whole line as shown in the list, given this line's `need`: counted items name first
    /// ("onion ×2"), weights and volumes amount first ("500 g flour"), and just the name when
    /// nothing is quantified ("salt").
    public func label(_ need: GroceryNeed, locale: Locale = .current) -> String {
        let amounts = need.toBuy ?? totals
        if amounts.count == 1, amounts[0].unit == nil,
           let count = QuantityFormatter.amount(for: amounts[0], locale: locale) {
            return "\(Self.singular(name)) ×\(count)"
        }
        guard let amount = amountToBuy(need, locale: locale) else { return name }
        return amount + " " + name
    }

    /// Simple singular of the last word, for "onion ×2" rather than "onions ×2"
    /// ("tomatoes" → "tomato", "berries" → "berry", "oignons" → "oignon", "choux" → "chou").
    static func singular(_ name: String) -> String {
        let lower = name.lowercased()
        guard let last = lower.split(separator: " ").last, last.count > 3 else { return name }
        let drop: Int
        var suffix = ""
        if last.hasSuffix("ies") {
            drop = 3; suffix = "y"
        } else if ["oes", "ches", "shes", "xes", "sses"].contains(where: last.hasSuffix) {
            drop = 2
        } else if last.hasSuffix("s"), !last.hasSuffix("ss"), !last.hasSuffix("us"), !last.hasSuffix("is") {
            drop = 1
        } else if last.hasSuffix("aux") || last.hasSuffix("eux") || last.hasSuffix("oux") {
            drop = 1
        } else {
            return name
        }
        return String(name.dropLast(drop)) + suffix
    }

    /// A shortfall in a buyable form: pieces rounded up (no half onions), mass and volume in a usable unit.
    static func purchasable(_ quantity: Double, unit: String?, name: String) -> Ingredient {
        if let known = unit.flatMap(KitchenUnit.init(recognizing:)) {
            let (value, outUnit) = IngredientScaler.usableAmount(base: quantity * known.baseAmount, from: known)
            return Ingredient(quantity: value, unit: outUnit.rawValue, name: name)
        }
        if unit == nil {
            return Ingredient(quantity: (quantity - 1e-9).rounded(.up), unit: nil, name: name)
        }
        return Ingredient(quantity: IngredientScaler.round(quantity, step: 0.01), unit: unit, name: name)
    }
}

extension GroceryList {
    /// Unchecked lines with something left to buy once the pantry is subtracted (the tab badge).
    public func toBuyCount(given pantry: Pantry) -> Int {
        items.count { !$0.isChecked && !$0.need(given: pantry).isCovered }
    }
}
