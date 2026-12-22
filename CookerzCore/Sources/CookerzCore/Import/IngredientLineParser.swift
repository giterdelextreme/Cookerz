import Foundation

/// Splits a free-text ingredient line from a website ("200 g de farine, tamisée",
/// "1 1/2 cups flour (sifted)") into quantity, unit, name and note. English and French.
///
/// Never fails: a line it can't make sense of becomes an ingredient whose name is the line.
public enum IngredientLineParser {

    public static func parse(_ line: String) -> Ingredient {
        var rest = normalizedSpaces(line)
        guard !rest.isEmpty else { return Ingredient(name: "") }

        var notes: [String] = []

        // "(sifted)" anywhere → note.
        while let open = rest.firstIndex(of: "("), let close = rest[open...].firstIndex(of: ")") {
            let inner = rest[rest.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
            if !inner.isEmpty { notes.append(inner) }
            rest = normalizedSpaces(String(rest[..<open]) + " " + String(rest[rest.index(after: close)...]))
        }

        var quantity: Double?
        if let (value, upper, remainder) = parseQuantity(rest) {
            quantity = value
            rest = remainder
            if let upper { notes.insert("\(format(value))–\(format(upper))", at: 0) }
        }

        var unit: String?
        if quantity != nil || startsWithUnitlessUnit(rest) {
            if let (found, remainder) = parseUnit(rest) {
                unit = found
                rest = remainder
            }
        }

        // "de farine", "d'huile", "of flour".
        rest = droppingLeadingPreposition(rest)

        // "flour, sifted" → note after the first comma.
        if let comma = rest.firstIndex(of: ",") {
            let note = rest[rest.index(after: comma)...].trimmingCharacters(in: .whitespaces)
            if !note.isEmpty { notes.append(note) }
            rest = String(rest[..<comma])
        }

        var name = rest.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
        if name.isEmpty {
            // e.g. "2 (large)": keep the note as the name rather than losing it.
            name = notes.isEmpty ? normalizedSpaces(line) : notes.removeLast()
        }
        return Ingredient(
            quantity: quantity.flatMap { $0 > 0 ? $0 : nil },
            unit: unit,
            name: name.lowercased(),
            note: notes.isEmpty ? nil : notes.joined(separator: ", ")
        )
    }

    // MARK: Quantity

    private static let unicodeFractions: [Character: Double] = [
        "½": 0.5, "⅓": 1.0 / 3, "⅔": 2.0 / 3, "¼": 0.25, "¾": 0.75,
        "⅕": 0.2, "⅖": 0.4, "⅗": 0.6, "⅘": 0.8, "⅙": 1.0 / 6, "⅚": 5.0 / 6,
        "⅛": 0.125, "⅜": 0.375, "⅝": 0.625, "⅞": 0.875,
    ]

    /// Leading quantity: `3`, `1.5`, `1,5`, `½`, `1½`, `1 1/2`, `3/4`, and ranges `2-3`, `2 à 3`, `2 to 3`.
    static func parseQuantity(_ text: String) -> (value: Double, upper: Double?, rest: String)? {
        guard let (value, afterValue) = parseNumber(text) else { return nil }
        var rest = afterValue.trimmingCharacters(in: .whitespaces)
        var upper: Double?
        for connector in ["-", "–", "—", "à ", "a ", "to ", "or ", "ou "] where rest.lowercased().hasPrefix(connector) {
            let candidate = String(rest.dropFirst(connector.count))
            if let (second, afterSecond) = parseNumber(candidate.trimmingCharacters(in: .whitespaces)), second > value {
                upper = second
                rest = afterSecond.trimmingCharacters(in: .whitespaces)
            }
            break
        }
        return (value, upper, rest)
    }

    /// One number (with an optional following fraction), and the text after it.
    private static func parseNumber(_ text: String) -> (Double, String)? {
        var index = text.startIndex
        var digits = ""
        while index < text.endIndex, text[index].isASCII, text[index].isNumber || ((text[index] == "." || text[index] == ",") && !digits.isEmpty) {
            digits.append(text[index])
            index = text.index(after: index)
        }
        // A trailing separator belongs to the text ("2, chopped").
        while let last = digits.last, last == "." || last == "," {
            digits.removeLast()
            index = text.index(before: index)
        }

        var value: Double?
        if !digits.isEmpty {
            // "3/4"
            if index < text.endIndex, text[index] == "/" {
                let after = text[text.index(after: index)...]
                let denominator = after.prefix { $0.isASCII && $0.isNumber }
                if let n = Double(digits), let d = Double(denominator), d > 0 {
                    return (n / d, String(after.dropFirst(denominator.count)))
                }
            }
            value = Double(digits.replacingOccurrences(of: ",", with: "."))
        }

        // "½" or "1½" or "1 ½" or "1 1/2"
        var probe = index
        while probe < text.endIndex, text[probe] == " " { probe = text.index(after: probe) }
        if probe < text.endIndex, let fraction = unicodeFractions[text[probe]] {
            return ((value ?? 0) + fraction, String(text[text.index(after: probe)...]))
        }
        if let whole = value, probe > index, probe < text.endIndex {
            let after = text[probe...]
            let numerator = after.prefix { $0.isASCII && $0.isNumber }
            let slash = after.dropFirst(numerator.count)
            if !numerator.isEmpty, slash.first == "/" {
                let denominator = slash.dropFirst().prefix { $0.isASCII && $0.isNumber }
                if let n = Double(numerator), let d = Double(denominator), d > 0, n < d {
                    return (whole + n / d, String(slash.dropFirst(1 + denominator.count)))
                }
            }
        }
        guard let value else { return nil }
        return (value, String(text[index...]))
    }

    private static func format(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(value)
    }

    // MARK: Unit

    /// Units kept as written (normalised spelling); metric and spoon units come from `KitchenUnit`.
    private static let freeUnits: [String: String] = [
        "cup": "cup", "cups": "cup", "c": "cup",
        "oz": "oz", "ounce": "oz", "ounces": "oz",
        "lb": "lb", "lbs": "lb", "pound": "lb", "pounds": "lb",
        "pinch": "pinch", "pinches": "pinch", "pincee": "pinch", "pincees": "pinch",
        "can": "can", "cans": "can", "tin": "can", "tins": "can", "boite": "can", "boites": "can",
        "sachet": "sachet", "sachets": "sachet", "packet": "packet", "packets": "packet",
        "package": "packet", "packages": "packet", "paquet": "packet", "paquets": "packet",
        "bunch": "bunch", "bunches": "bunch", "botte": "bunch", "bottes": "bunch",
        "tasse": "tasse", "tasses": "tasse", "verre": "verre", "verres": "verre",
        "dash": "dash", "dashes": "dash", "trait": "dash", "traits": "dash",
        "slice": "slice", "slices": "slice", "tranche": "slice", "tranches": "slice",
        "clove": "clove", "cloves": "clove", "gousse": "clove", "gousses": "clove",
        "stick": "stick", "sticks": "stick",
        "qt": "qt", "quart": "qt", "quarts": "qt", "pint": "pint", "pints": "pint",
        "floz": "fl oz", "fluidounce": "fl oz", "fluidounces": "fl oz",
        "gal": "gallon", "gallon": "gallon", "gallons": "gallon",
    ]

    /// The canonical spelling of a unit ("Cups" → "cup", "c. à s." → "tbsp"); `nil` if unknown.
    static func canonicalUnit(_ text: String) -> String? {
        if let unit = KitchenUnit(recognizing: text) { return unit.rawValue }
        return freeUnits[KitchenUnit.normalize(text)]
    }

    /// Units that make sense without a quantity in front ("pinch of salt", "pincée de sel").
    private static let unitlessUnits: Set<String> = ["pinch", "dash"]

    private static func startsWithUnitlessUnit(_ text: String) -> Bool {
        guard let (unit, _) = parseUnit(text) else { return false }
        return unitlessUnits.contains(unit)
    }

    /// The longest unit (1 to 4 words, e.g. "cuillère à soupe", "c. à s.") at the start of `text`.
    static func parseUnit(_ text: String) -> (unit: String, rest: String)? {
        let words = text.split(separator: " ", omittingEmptySubsequences: true)
        guard !words.isEmpty else { return nil }
        for count in stride(from: min(4, words.count), through: 1, by: -1) {
            var candidate = words.prefix(count).joined(separator: " ")
            // "g." / "tbsp." — and "200g" was split already by `normalizedSpaces`.
            let rest = words.dropFirst(count).joined(separator: " ")
            if let unit = KitchenUnit(recognizing: candidate) {
                return (unit.rawValue, rest)
            }
            if candidate.hasSuffix(".") { candidate.removeLast() }
            let key = KitchenUnit.normalize(candidate)
            if let unit = freeUnits[key] {
                // "c" alone is too ambiguous unless followed by something ("1 c flour").
                if key == "c" && rest.isEmpty { continue }
                return (unit, rest)
            }
        }
        return nil
    }

    // MARK: Text helpers

    private static func droppingLeadingPreposition(_ text: String) -> String {
        let lower = text.lowercased()
        for prefix in ["d'", "d’"] where lower.hasPrefix(prefix) {
            return String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        for prefix in ["de ", "des ", "du ", "of "] where lower.hasPrefix(prefix) {
            return String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        return text
    }

    /// Single spaces, trimmed, and a space between a number and a glued unit ("200g" → "200 g").
    static func normalizedSpaces(_ text: String) -> String {
        var result = ""
        var previous: Character?
        for character in text {
            let c: Character = character.isWhitespace ? " " : character
            if c == " " && (previous == " " || previous == nil) { continue }
            if let previous, previous.isASCII, previous.isNumber, c.isLetter {
                result.append(" ")
            }
            result.append(c)
            previous = c
        }
        return result.trimmingCharacters(in: .whitespaces)
    }
}
