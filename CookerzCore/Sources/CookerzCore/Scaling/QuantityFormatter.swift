import Foundation

/// Formats ingredient quantities for display.
///
/// Metric units (g, kg, ml, cl, dl, l) use locale decimals ("1.2 kg" / "1,2 kg").
/// Spoons, pieces and unknown units use kitchen fractions where close ("1½ tsp", "⅔").
public enum QuantityFormatter {

    private static let fractions: [(value: Double, glyph: String)] = [
        (0.125, "⅛"), (0.25, "¼"), (1.0 / 3.0, "⅓"), (0.375, "⅜"), (0.5, "½"),
        (0.625, "⅝"), (2.0 / 3.0, "⅔"), (0.75, "¾"), (0.875, "⅞"),
    ]

    /// The number part only, e.g. "1½" or "1.2".
    public static func string(for quantity: Double, unit: String?, locale: Locale = .current) -> String {
        let isMetric = unit.flatMap(KitchenUnit.init(recognizing:)).map { $0.kind != .spoon } ?? false
        if !isMetric, let fraction = fractionString(quantity) { return fraction }
        return quantity.formatted(.number.precision(.fractionLength(0...2)).locale(locale))
    }

    /// Full ingredient line, e.g. "1½ tsp salt (fine)".
    public static func line(for ingredient: Ingredient, locale: Locale = .current) -> String {
        var text = [amount(for: ingredient, locale: locale), ingredient.name].compactMap { $0 }.joined(separator: " ")
        if let note = ingredient.note, !note.isEmpty { text += " (\(note))" }
        return text
    }

    /// Quantity and unit only, e.g. "1½ tsp"; `nil` when the ingredient has neither.
    public static func amount(for ingredient: Ingredient, locale: Locale = .current) -> String? {
        var parts: [String] = []
        if let quantity = ingredient.quantity {
            parts.append(string(for: quantity, unit: ingredient.unit, locale: locale))
        }
        if let unit = ingredient.unit, !unit.isEmpty { parts.append(unit) }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Whole number plus a fraction glyph when the fractional part is within 0.02 of one.
    static func fractionString(_ value: Double) -> String? {
        guard value > 0 else { return nil }
        let whole = value.rounded(.down)
        let rest = value - whole
        if rest < 0.02 { return String(Int(whole)) }
        if rest > 0.98 { return String(Int(whole) + 1) }
        guard let match = fractions.first(where: { abs($0.value - rest) < 0.02 }) else { return nil }
        return whole == 0 ? match.glyph : "\(Int(whole))\(match.glyph)"
    }
}
