import Foundation

/// Converts US customary units to metric when a recipe is imported, so every saved recipe
/// works with metric scaling, groceries and the pantry.
///
/// - Ingredients: cups → grams for common dry ingredients (`gramsPerCup`), otherwise a metric
///   volume; oz / lb / sticks of butter → grams (oz of a liquid → ml); fl oz, pints, quarts,
///   gallons → metric volume. Teaspoons and tablespoons are already metric-sized and stay.
/// - Steps, ingredient notes and recipe notes: °F → °C (nearest 5), inches → cm, ounces → g
///   (package sizes such as "(28 ounce)").
public enum USUnitConverter {

    public static func metricated(_ recipe: Recipe) -> Recipe {
        var recipe = recipe
        recipe.ingredientGroups = recipe.ingredientGroups.map { group in
            var group = group
            group.ingredients = group.ingredients.map { ingredient in
                var converted = convert(ingredient)
                converted.note = converted.note.map(convertText)
                return converted
            }
            return group
        }
        recipe.steps = recipe.steps.map(convertText)
        recipe.notes = recipe.notes.map(convertText)
        return recipe
    }

    // MARK: Ingredients

    private static let mlPerCup = 236.588
    private static let mlPerFluidOunce = 29.5735
    private static let mlPerUnit: [String: Double] = [
        "cup": mlPerCup, "fl oz": mlPerFluidOunce, "pint": 473.176, "qt": 946.353, "gallon": 3785.41,
    ]
    private static let gramsPerUnit: [String: Double] = [
        "oz": 28.3495, "lb": 453.592, "stick": 113.4,
    ]

    public static func convert(_ ingredient: Ingredient) -> Ingredient {
        guard let quantity = ingredient.quantity, let written = ingredient.unit,
              let unit = IngredientLineParser.canonicalUnit(written) else { return ingredient }
        var result = ingredient

        if let grams = gramsPerUnit[unit].map({ quantity * $0 }) {
            // "8 oz milk" means fluid ounces.
            if unit == "oz", case .liquid = kind(of: ingredient.name) {
                return withVolume(ml: quantity * mlPerFluidOunce, of: ingredient)
            }
            let (value, metric) = IngredientScaler.usableAmount(base: grams, from: .g)
            result.quantity = value
            result.unit = metric.rawValue
            return result
        }

        guard let ml = mlPerUnit[unit].map({ quantity * $0 }) else {
            // Already metric (or a spoon, piece, pinch…): only the spelling is normalised.
            if KitchenUnit(recognizing: written) != nil { result.unit = unit }
            return result
        }
        if unit == "cup", case .dry(let gramsPerCup) = kind(of: ingredient.name) {
            let (value, metric) = IngredientScaler.usableAmount(base: quantity * gramsPerCup, from: .g)
            result.quantity = value
            result.unit = metric.rawValue
            return result
        }
        return withVolume(ml: ml, of: ingredient)
    }

    private static func withVolume(ml: Double, of ingredient: Ingredient) -> Ingredient {
        var result = ingredient
        let (value, metric) = IngredientScaler.usableAmount(base: ml, from: .dl)
        result.quantity = value
        result.unit = metric.rawValue
        return result
    }

    enum Kind: Equatable {
        case dry(gramsPerCup: Double)
        case liquid
        case unknown
    }

    /// Weight of one US cup (236.6 ml) of common ingredients, in grams. English and French names.
    static let gramsPerCup: [(names: [String], grams: Double)] = [
        (["flour", "all-purpose flour", "all purpose flour", "plain flour", "self-rising flour",
          "self-raising flour", "farine"], 125),
        (["bread flour"], 130),
        (["whole wheat flour", "wholemeal flour", "farine complete"], 120),
        (["cake flour"], 115),
        (["almond flour", "almond meal", "ground almonds", "poudre d'amande", "amandes moulues"], 96),
        (["cornstarch", "corn starch", "cornflour", "maizena", "fecule de mais"], 128),
        (["cocoa", "cocoa powder", "cacao", "cacao en poudre"], 85),
        (["sugar", "granulated sugar", "white sugar", "caster sugar", "sucre", "sucre en poudre"], 200),
        (["brown sugar", "light brown sugar", "dark brown sugar", "cassonade", "sucre brun", "sucre roux"], 213),
        (["powdered sugar", "confectioners sugar", "confectioners' sugar", "icing sugar", "sucre glace"], 120),
        (["butter", "beurre"], 227),
        (["peanut butter", "beurre de cacahuete", "beurre de cacahuetes"], 258),
        (["rice", "riz"], 185),
        (["oats", "rolled oats", "old-fashioned oats", "quick oats", "flocons d'avoine"], 90),
        (["breadcrumbs", "bread crumbs", "chapelure"], 108),
        (["panko", "panko breadcrumbs"], 60),
        (["cheese", "shredded cheese", "grated cheese", "cheddar", "mozzarella", "gruyere", "fromage rape"], 113),
        (["parmesan", "parmesan cheese", "parmigiano"], 100),
        (["cream cheese"], 232),
        (["chocolate chips", "chocolate chunks", "pepites de chocolat"], 170),
        (["walnuts", "noix"], 120),
        (["pecans", "noix de pecan"], 110),
        (["almonds", "sliced almonds", "amandes"], 143),
        (["hazelnuts", "noisettes"], 135),
        (["peanuts", "cacahuetes"], 146),
        (["raisins", "raisins secs"], 150),
        (["honey", "miel"], 340),
        (["shredded coconut", "coconut flakes", "desiccated coconut", "noix de coco rapee"], 85),
        (["semolina", "semoule"], 167),
        (["cornmeal", "polenta"], 160),
        (["quinoa"], 170),
        (["lentils", "lentilles"], 192),
        (["blueberries", "myrtilles"], 148),
        (["raspberries", "framboises"], 123),
        (["strawberries", "fraises"], 152),
        (["salt", "sel"], 288),
    ]

    /// Liquids: measured by volume even when their name contains a dry ingredient ("rice vinegar").
    static let liquids: [String] = [
        "milk", "water", "oil", "vinegar", "juice", "broth", "stock", "cream", "heavy cream",
        "sour cream", "yogurt", "buttermilk", "wine", "sauce", "syrup", "coffee", "beer", "liquor",
        "coconut milk", "almond milk", "half-and-half",
        "lait", "eau", "huile", "vinaigre", "jus", "bouillon", "creme", "yaourt", "vin", "sirop", "cafe",
        "biere", "lait de coco", "lait d'amande", "vinaigre de riz", "vin de riz",
    ]

    /// What an ingredient is, from its name. The match closest to the end of the name wins
    /// (English puts the main word last: "rice vinegar", "peanut oil", "milk chocolate chips"),
    /// then the longest one ("cream cheese" over "cream").
    static func kind(of name: String) -> Kind {
        let text = normalize(name)
        var best: (end: Int, length: Int, kind: Kind)?
        func consider(_ pattern: String, _ kind: Kind) {
            for form in forms(of: normalize(pattern)) {
                for end in wholeWordEnds(of: form, in: text) {
                    let candidate = (end, form.count, kind)
                    if let current = best, (current.end, current.length) >= (candidate.0, candidate.1) { continue }
                    best = candidate
                }
            }
        }
        for entry in gramsPerCup {
            for pattern in entry.names { consider(pattern, .dry(gramsPerCup: entry.grams)) }
        }
        for pattern in liquids { consider(pattern, .liquid) }
        return best?.kind ?? .unknown
    }

    private static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "’", with: "'")
    }

    /// The name and its simple singular/plural forms.
    private static func forms(of pattern: String) -> Set<String> {
        var forms: Set<String> = [pattern, pattern + "s", pattern + "es"]
        if pattern.hasSuffix("ies") { forms.insert(String(pattern.dropLast(3)) + "y") }
        if pattern.hasSuffix("s") { forms.insert(String(pattern.dropLast())) }
        return forms
    }

    /// End offsets (in characters) of every whole-word occurrence of `word` in `text`.
    private static func wholeWordEnds(of word: String, in text: String) -> [Int] {
        var ends: [Int] = []
        var searchStart = text.startIndex
        while let range = text.range(of: word, range: searchStart..<text.endIndex) {
            let before = range.lowerBound == text.startIndex ? nil : text[text.index(before: range.lowerBound)]
            let after = range.upperBound == text.endIndex ? nil : text[range.upperBound]
            if !(before?.isLetter ?? false), !(after?.isLetter ?? false) {
                ends.append(text.distance(from: text.startIndex, to: range.upperBound))
            }
            searchStart = text.index(after: range.lowerBound)
        }
        return ends
    }

    // MARK: Text (steps and notes)

    /// "Bake at 350°F" → "Bake at 175 °C"; "a 9x13-inch pan" → "a 23×33 cm pan".
    public static func convertText(_ text: String) -> String {
        var text = text
        let number = #"(\d{2,3})"#
        let degreeF = #"\s*(?:°|º|(?i:degrees?)\s*|)\s*(?:F\b|(?i:fahrenheit))"#
        let degreeC = #"\s*(?:°|º|(?i:degrees?)\s*)\s*(?:C\b|(?i:celsius))"#
        // Both scales given: keep the Celsius one.
        text = replace(#"\#(number)\#(degreeF)\s*(?:\(\s*|/\s*|or\s+)\#(number)\#(degreeC)\s*\)?"#, in: text) { "\($0[2]) °C" }
        text = replace(#"\#(number)\#(degreeC)\s*(?:\(\s*\#(number)\#(degreeF)\s*\)|/\s*\#(number)\#(degreeF))"#, in: text) { "\($0[1]) °C" }
        // Ranges, then single temperatures.
        text = replace(#"\#(number)\s*(?:-|–|to)\s*\#(number)\#(degreeF)"#, in: text) {
            "\(celsius($0[1]))–\(celsius($0[2])) °C"
        }
        text = replace(#"\#(number)\#(degreeF)"#, in: text) { match in
            // A bare "350 F" (no degree sign or word) only counts for oven temperatures.
            let isExplicit = match[0].contains { $0 == "°" || $0 == "º" || ($0.isLetter && $0 != "F") }
            guard isExplicit || (Double(match[1]) ?? 0) >= 200 else { return match[0] }
            return "\(celsius(match[1])) °C"
        }

        let length = #"(\d+\s+\d/\d|\d/\d|\d*[½¼¾⅓⅔⅛]|\d+(?:\.\d+)?)"#
        let inch = #"\s*-?\s*(?:(?i:inch(?:es)?)\b|″)"#
        let by = #"\s*(?:x|×|(?i:by))\s*"#
        text = replace(#"\#(length)\#(by)\#(length)(?:\#(by)\#(length))?\#(inch)"#, in: text) { match in
            let sides = match[1...].filter { !$0.isEmpty }.map(centimeters)
            return sides.joined(separator: "×") + " cm"
        }
        text = replace(#"\#(length)\#(inch)"#, in: text) { "\(centimeters($0[1])) cm" }

        // Package sizes in notes: "(28 ounce)", "6-oz can".
        text = replace(#"(\d+(?:\.\d+)?)\s*-?\s*(?:(?i:ounces?)|oz)\b\.?"#, in: text) { match in
            let grams = (Double(match[1]) ?? 0) * 28.3495
            let (value, unit) = IngredientScaler.usableAmount(base: grams, from: .g)
            return "\(value.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "en_US_POSIX")))) \(unit.rawValue)"
        }
        return text
    }

    private static func celsius(_ fahrenheit: String) -> String {
        let f = Double(fahrenheit) ?? 0
        return String(Int(((f - 32) * 5 / 9 / 5).rounded() * 5))
    }

    private static func centimeters(_ inches: String) -> String {
        let value = (IngredientLineParser.parseQuantity(inches)?.value ?? 0) * 2.54
        if value < 1 { return "0.5" }
        return String(Int(value.rounded()))
    }

    /// Replaces every match of `pattern`; `transform` gets the whole match and its groups ("" when absent).
    private static func replace(_ pattern: String, in text: String, _ transform: ([String]) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            assertionFailure("Bad pattern \(pattern)")
            return text
        }
        var result = text
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches.reversed() {
            guard let whole = Range(match.range, in: text) else { continue }
            let groups = (0..<match.numberOfRanges).map { i in
                Range(match.range(at: i), in: text).map { String(text[$0]) } ?? ""
            }
            let replacement = transform(groups)
            result.replaceSubrange(Range(match.range, in: result) ?? whole, with: replacement)
        }
        return result
    }
}
