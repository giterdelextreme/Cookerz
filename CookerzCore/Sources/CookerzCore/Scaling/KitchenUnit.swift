import Foundation

/// Units Cookerz knows how to convert. Everything else (pieces, "cup", "tasse",
/// "pinch"…) is free text and only multiplied when scaling.
///
/// Only metric units are converted (spoons are metric: 1 tsp = 5 ml, 1 tbsp = 15 ml).
/// Output labels are always the short English forms (`rawValue`).
public enum KitchenUnit: String, Sendable, CaseIterable {
    case tsp, tbsp, ml, cl, dl, l, g, kg

    public enum Kind: Sendable {
        case spoon, metricVolume, mass
    }

    public var kind: Kind {
        switch self {
        case .tsp, .tbsp: .spoon
        case .ml, .cl, .dl, .l: .metricVolume
        case .g, .kg: .mass
        }
    }

    /// Size of one unit in its base quantity (ml for volumes, g for mass).
    public var baseAmount: Double {
        switch self {
        case .tsp: 5
        case .tbsp: 15
        case .ml: 1
        case .cl: 10
        case .dl: 100
        case .l: 1000
        case .g: 1
        case .kg: 1000
        }
    }

    /// Recognises English and French spellings, case- and accent-insensitively,
    /// ignoring dots and spaces ("c. à c.", "Cuillère à soupe", "tbsp.", "Grammes").
    public init?(recognizing text: String) {
        let key = Self.normalize(text)
        guard let unit = Self.aliases[key] else { return nil }
        self = unit
    }

    static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { !$0.isWhitespace && $0 != "." }
    }

    private static let aliases: [String: KitchenUnit] = {
        let table: [KitchenUnit: [String]] = [
            .tsp: ["tsp", "tsps", "teaspoon", "teaspoons",
                   "cac", "cacafe", "cuillereacafe", "cuilleresacafe"],
            .tbsp: ["tbsp", "tbsps", "tbs", "tablespoon", "tablespoons",
                    "cas", "casoupe", "cuillereasoupe", "cuilleresasoupe"],
            .ml: ["ml", "milliliter", "milliliters", "millilitre", "millilitres"],
            .cl: ["cl", "centiliter", "centiliters", "centilitre", "centilitres"],
            .dl: ["dl", "deciliter", "deciliters", "decilitre", "decilitres"],
            .l: ["l", "liter", "liters", "litre", "litres"],
            .g: ["g", "gr", "gram", "grams", "gramme", "grammes"],
            .kg: ["kg", "kgs", "kilo", "kilos", "kilogram", "kilograms", "kilogramme", "kilogrammes"],
        ]
        var result: [String: KitchenUnit] = [:]
        for (unit, names) in table {
            for name in names { result[name] = unit }
        }
        return result
    }()
}
