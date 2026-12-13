import Foundation

/// Scales ingredient quantities and picks a *usable* kitchen unit for the result.
///
/// Rules ("stay in own system"):
/// - **Spoons** (tsp/tbsp) stay spoons: below 1 tbsp → tsp (nearest ¼),
///   1–8 tbsp → tbsp (nearest ½), above 8 tbsp → dl (0.1) or l (0.01) from 1 l.
/// - **Metric volume** (ml/cl/dl/l) stays metric, except tiny amounts:
///   below 15 ml → tsp (nearest ¼), 15–45 ml → tbsp (nearest ½),
///   45 ml – 1 l → the original unit (ml: 5, cl: 0.5, dl: 0.1; l falls back to ml),
///   from 1 l → l (0.01).
/// - **Mass**: below 1000 g → g (0.5 g under 10 g, else 5 g), from 1000 g → kg (0.01).
/// - Unrecognised units (pieces, "cup", "pinch"…) are multiplied and rounded to 0.01.
/// - A factor of exactly 1 returns the ingredient unchanged ("as entered").
public enum IngredientScaler {

    public static func scale(_ ingredient: Ingredient, by factor: Double) -> Ingredient {
        guard factor != 1, let quantity = ingredient.quantity else { return ingredient }
        var result = ingredient
        let scaled = quantity * factor

        guard let unitText = ingredient.unit, let unit = KitchenUnit(recognizing: unitText) else {
            result.quantity = round(scaled, step: 0.01)
            return result
        }

        let (value, outUnit) = usableAmount(base: scaled * unit.baseAmount, from: unit)
        result.quantity = value
        result.unit = outUnit.rawValue
        return result
    }

    /// Converts an amount expressed in base units (ml or g) into a usable unit.
    static func usableAmount(base: Double, from unit: KitchenUnit) -> (Double, KitchenUnit) {
        switch unit.kind {
        case .mass:
            return mass(grams: base)
        case .spoon:
            if base > 8 * KitchenUnit.tbsp.baseAmount {
                return base >= 1000 ? liters(base) : (round(base / 100, step: 0.1), .dl)
            }
            return spoons(ml: base)
        case .metricVolume:
            if base < 45 { return spoons(ml: base) }
            if base >= 1000 { return liters(base) }
            switch unit {
            case .cl: return (round(base / 10, step: 0.5), .cl)
            case .dl: return (round(base / 100, step: 0.1), .dl)
            default: return (round(base, step: 5), .ml) // ml, and l below 1 l
            }
        }
    }

    private static func spoons(ml: Double) -> (Double, KitchenUnit) {
        let teaspoons = max(0.25, round(ml / 5, step: 0.25))
        // Anything that rounds to 3 tsp or more is shown as tablespoons.
        if teaspoons < 3 { return (teaspoons, .tsp) }
        return (max(1, round(ml / 15, step: 0.5)), .tbsp)
    }

    private static func liters(_ ml: Double) -> (Double, KitchenUnit) {
        (round(ml / 1000, step: 0.01), .l)
    }

    private static func mass(grams: Double) -> (Double, KitchenUnit) {
        let roundedGrams = grams < 10 ? max(0.5, round(grams, step: 0.5)) : round(grams, step: 5)
        if roundedGrams >= 1000 { return (round(grams / 1000, step: 0.01), .kg) }
        return (roundedGrams, .g)
    }

    /// Rounds to the nearest multiple of `step`. Divides by the reciprocal for
    /// sub-unit steps so results are the closest representable decimal (1.8, not 1.8000000000000003).
    static func round(_ value: Double, step: Double) -> Double {
        if step < 1 {
            let inverse = (1 / step).rounded()
            return (value * inverse).rounded() / inverse
        }
        return (value / step).rounded() * step
    }
}

extension Recipe {
    /// A copy scaled to `targetServings`, with ingredients converted to usable units.
    /// Returns `self` unchanged when the recipe has no servings or the target equals it.
    public func scaled(toServings targetServings: Int) -> Recipe {
        guard let servings, servings > 0, targetServings > 0, targetServings != servings else { return self }
        let factor = Double(targetServings) / Double(servings)
        var copy = self
        for g in copy.ingredientGroups.indices {
            copy.ingredientGroups[g].ingredients = copy.ingredientGroups[g].ingredients.map {
                IngredientScaler.scale($0, by: factor)
            }
        }
        copy.servings = targetServings
        return copy
    }
}
