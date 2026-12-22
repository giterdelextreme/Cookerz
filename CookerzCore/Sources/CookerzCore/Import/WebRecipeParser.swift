import Foundation

public enum WebRecipeError: Error, Equatable, LocalizedError {
    /// The page has no machine-readable recipe. `pageText` is its visible text, for the AI fallback.
    case noRecipeFound(pageText: String)
    /// The server answered with an HTTP error status.
    case httpStatus(Int)
    /// The response isn't a text page (PDF, image…) or can't be decoded.
    case unreadablePage

    public var errorDescription: String? {
        switch self {
        case .noRecipeFound: String(localized: "No recipe found on this page.")
        case .httpStatus(let code): String(localized: "The website answered with error \(code).")
        case .unreadablePage: String(localized: "This link doesn't lead to a readable web page.")
        }
    }
}

/// A recipe found on a web page, plus the address of its main photo.
public struct WebRecipe: Sendable {
    public var recipe: Recipe
    public var imageURL: URL?
}

/// Reads the schema.org `Recipe` that most recipe websites embed as JSON-LD
/// (`<script type="application/ld+json">`, required for Google's recipe results).
///
/// Ingredient lines are split with `IngredientLineParser`; steps are kept as plain text
/// (Cookerz detects ingredient names and durations in steps on its own).
public enum WebRecipeParser {

    public static func parse(html: String, pageURL: URL, now: Date = .now) throws -> WebRecipe {
        guard let node = jsonLDObjects(in: html).lazy.compactMap(findRecipe).first else {
            throw WebRecipeError.noRecipeFound(pageText: pageText(fromHTML: html))
        }

        let ingredientLines = stringList(node["recipeIngredient"] ?? node["ingredients"])
        let ingredients = ingredientLines.map(IngredientLineParser.parse)
        let steps = instructions(node["recipeInstructions"])
        guard !ingredients.isEmpty || !steps.isEmpty else {
            throw WebRecipeError.noRecipeFound(pageText: pageText(fromHTML: html))
        }

        var title = text(node["name"]) ?? ""
        if title.isEmpty { title = pageTitle(in: html) ?? "" }

        let prep = minutes(fromISODuration: text(node["prepTime"]))
        var cook = minutes(fromISODuration: text(node["cookTime"]))
        if prep == nil && cook == nil { cook = minutes(fromISODuration: text(node["totalTime"])) }

        let stamp = Recipe.timestamp(now)
        let recipe = Recipe(
            title: title,
            summary: text(node["description"]) ?? "",
            ingredients: ingredients,
            steps: steps,
            prepMinutes: prep,
            cookMinutes: cook,
            servings: servings(node["recipeYield"] ?? node["yield"]),
            tags: tags(node),
            sourceURL: pageURL,
            createdAt: stamp,
            updatedAt: stamp
        )
        return WebRecipe(
            recipe: try RecipeImport.cleaned(recipe),
            imageURL: imageURL(node["image"], relativeTo: pageURL)
        )
    }

    // MARK: Finding the recipe

    /// Every parsable JSON-LD block of the page.
    static func jsonLDObjects(in html: String) -> [Any] {
        let pattern = #"<script\b[^>]*type\s*=\s*["']?application/ld\+json["']?[^>]*>(.*?)</script\s*>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        let range = NSRange(html.startIndex..., in: html)
        return regex.matches(in: html, range: range).compactMap { match in
            guard let body = Range(match.range(at: 1), in: html) else { return nil }
            var json = String(html[body]).trimmingCharacters(in: .whitespacesAndNewlines)
            // Some sites wrap the JSON in a CDATA section or an HTML comment.
            for wrapper in ["/*<![CDATA[*/", "/*]]>*/", "<![CDATA[", "]]>", "<!--", "-->"] {
                json = json.replacingOccurrences(of: wrapper, with: "")
            }
            if let object = try? JSONSerialization.jsonObject(with: Data(json.utf8), options: [.json5Allowed]) {
                return object
            }
            // Raw line breaks inside strings are invalid JSON but common.
            let flattened = json.replacingOccurrences(of: "\r", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\t", with: " ")
            return try? JSONSerialization.jsonObject(with: Data(flattened.utf8), options: [.json5Allowed])
        }
    }

    /// The first object typed `Recipe`, searched through arrays, `@graph` and nested values.
    static func findRecipe(in object: Any) -> [String: Any]? {
        if let array = object as? [Any] {
            return array.lazy.compactMap(findRecipe).first
        }
        guard let dictionary = object as? [String: Any] else { return nil }
        if isRecipe(dictionary["@type"]) { return dictionary }
        if let graph = dictionary["@graph"], let found = findRecipe(in: graph) { return found }
        // e.g. a WebPage whose `mainEntity` is the recipe.
        for key in ["mainEntity", "mainEntityOfPage", "itemListElement", "item"] {
            if let value = dictionary[key], let found = findRecipe(in: value) { return found }
        }
        return nil
    }

    private static func isRecipe(_ type: Any?) -> Bool {
        let types = (type as? [Any])?.compactMap { $0 as? String } ?? [(type as? String) ?? ""]
        return types.contains { type in
            let name = type.split(separator: "/").last.map(String.init) ?? type
            return name.replacingOccurrences(of: "schema:", with: "").caseInsensitiveCompare("Recipe") == .orderedSame
        }
    }

    // MARK: Fields

    /// A cleaned single string (HTML tags removed, entities decoded); `nil` when empty.
    static func text(_ value: Any?) -> String? {
        switch value {
        case let string as String:
            let cleaned = cleanInline(string)
            return cleaned.isEmpty ? nil : cleaned
        case let number as NSNumber:
            return number.stringValue
        case let array as [Any]:
            return array.lazy.compactMap { text($0) }.first
        case let dictionary as [String: Any]:
            return text(dictionary["text"] ?? dictionary["name"] ?? dictionary["@value"])
        default:
            return nil
        }
    }

    private static func stringList(_ value: Any?) -> [String] {
        switch value {
        case let array as [Any]: array.compactMap { text($0) }
        case let string as String: lines(ofHTML: string)
        default: []
        }
    }

    /// Steps from a string, a list of strings, `HowToStep`s and `HowToSection`s (flattened).
    static func instructions(_ value: Any?) -> [String] {
        switch value {
        case let string as String:
            return lines(ofHTML: string).map(removingStepNumber).filter { !$0.isEmpty }
        case let array as [Any]:
            return array.flatMap { instructions($0) }
        case let dictionary as [String: Any]:
            if let items = dictionary["itemListElement"] {
                return instructions(items)
            }
            guard let step = text(dictionary["text"] ?? dictionary["name"]) else { return [] }
            return [removingStepNumber(step)].filter { !$0.isEmpty }
        default:
            return []
        }
    }

    /// "1. Preheat…", "Step 2: Mix…", "Étape 3 - …" → the text alone.
    private static func removingStepNumber(_ step: String) -> String {
        let pattern = #"^\s*(?:(?:step|étape|etape)\s*)?\d+\s*[.):\-–]?\s+"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return step }
        let range = NSRange(step.startIndex..., in: step)
        return regex.stringByReplacingMatches(in: step, range: range, withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The first whole number of the yield: `4`, `"4"`, `"4 servings"`, `"Pour 6 personnes"`, `["4", "4 servings"]`.
    static func servings(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber:
            return number.intValue > 0 ? number.intValue : nil
        case let array as [Any]:
            return array.lazy.compactMap { servings($0) }.first
        case let string as String:
            let digits = string.drop { !($0.isASCII && $0.isNumber) }.prefix { $0.isASCII && $0.isNumber }
            return Int(digits).flatMap { $0 > 0 ? $0 : nil }
        default:
            return nil
        }
    }

    /// Minutes of an ISO-8601 duration (`PT1H30M`, `PT90M`, `P0DT1H`); `nil` when absent or zero.
    static func minutes(fromISODuration text: String?) -> Int? {
        guard let text = text?.uppercased(), text.hasPrefix("P") else { return nil }
        var seconds = 0.0
        var number = ""
        var inTime = false
        for character in text.dropFirst() {
            switch character {
            case "T": inTime = true; number = ""
            case "0"..."9", ".", ",": number.append(character == "," ? "." : character)
            default:
                let value = Double(number) ?? 0
                number = ""
                switch (character, inTime) {
                case ("D", false): seconds += value * 86_400
                case ("W", false): seconds += value * 604_800
                case ("H", true): seconds += value * 3_600
                case ("M", true): seconds += value * 60
                case ("S", true): seconds += value
                default: break
                }
            }
        }
        let minutes = Int((seconds / 60).rounded())
        return minutes > 0 ? minutes : nil
    }

    /// Up to 4 short lowercase tags: category and cuisine first, then keywords.
    static func tags(_ node: [String: Any]) -> [String] {
        func values(_ value: Any?) -> [String] {
            switch value {
            case let string as String: string.split(separator: ",").map(String.init)
            case let array as [Any]: array.flatMap { values($0) }
            default: []
            }
        }
        let candidates = values(node["recipeCategory"]) + values(node["recipeCuisine"]) + values(node["keywords"])
        var seen = Set<String>()
        var result: [String] = []
        for candidate in candidates {
            let tag = cleanInline(candidate).lowercased()
            guard !tag.isEmpty, tag.count <= 25, seen.insert(tag).inserted else { continue }
            result.append(tag)
            if result.count == 4 { break }
        }
        return result
    }

    /// The main image: a URL string, an `ImageObject`, or a list of either (first one wins).
    static func imageURL(_ value: Any?, relativeTo pageURL: URL) -> URL? {
        switch value {
        case let string as String:
            let trimmed = decodeEntities(string).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: trimmed, relativeTo: pageURL)?.absoluteURL,
                  url.scheme == "http" || url.scheme == "https" else { return nil }
            return url
        case let array as [Any]:
            return array.lazy.compactMap { imageURL($0, relativeTo: pageURL) }.first
        case let dictionary as [String: Any]:
            return imageURL(dictionary["url"] ?? dictionary["contentUrl"] ?? dictionary["@id"], relativeTo: pageURL)
        default:
            return nil
        }
    }

    private static func pageTitle(in html: String) -> String? {
        guard let start = html.range(of: "<title", options: .caseInsensitive),
              let open = html[start.upperBound...].firstIndex(of: ">"),
              let end = html.range(of: "</title", options: .caseInsensitive, range: open..<html.endIndex)
        else { return nil }
        let title = cleanInline(String(html[html.index(after: open)..<end.lowerBound]))
        return title.isEmpty ? nil : title
    }

    // MARK: HTML text

    /// Visible text of a page, one block per line, for pasting into an AI assistant.
    /// Scripts, styles and navigation are dropped; capped to `limit` characters.
    public static func pageText(fromHTML html: String, limit: Int = 20_000) -> String {
        var text = html
        for element in ["script", "style", "noscript", "svg", "head", "nav", "footer", "iframe", "template"] {
            text = replacing(#"<\#(element)\b[^>]*>.*?</\#(element)\s*>"#, in: text, with: " ")
        }
        text = replacing(#"<!--.*?-->"#, in: text, with: " ")
        var lines: [String] = []
        for line in Self.lines(ofHTML: text) where lines.last != line {
            lines.append(line)
        }
        let joined = lines.joined(separator: "\n")
        return joined.count > limit ? String(joined.prefix(limit)) : joined
    }

    /// Splits HTML (or plain text) into cleaned, non-empty lines at block elements and line breaks.
    static func lines(ofHTML html: String) -> [String] {
        let blocks = replacing(#"<\s*(?:br|/?p|/?div|/?li|/?ul|/?ol|/?h[1-6]|/?tr|/?section|/?article)\b[^>]*>"#, in: html, with: "\n")
        return blocks.components(separatedBy: .newlines)
            .map(cleanInline)
            .filter { !$0.isEmpty }
    }

    /// Tags removed, entities decoded, whitespace collapsed.
    static func cleanInline(_ text: String) -> String {
        let withoutTags = text.contains("<") ? replacing(#"<[^>]*>"#, in: text, with: " ") : text
        let decoded = decodeEntities(withoutTags)
        return decoded.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func replacing(_ pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“", "laquo": "«", "raquo": "»",
        "ndash": "–", "mdash": "—", "hellip": "…", "deg": "°", "times": "×", "middot": "·",
        "frac12": "½", "frac14": "¼", "frac34": "¾",
        "eacute": "é", "egrave": "è", "ecirc": "ê", "euml": "ë", "Eacute": "É", "Egrave": "È", "Ecirc": "Ê",
        "agrave": "à", "acirc": "â", "auml": "ä", "Agrave": "À", "Acirc": "Â", "Auml": "Ä",
        "ccedil": "ç", "Ccedil": "Ç", "icirc": "î", "iuml": "ï", "Icirc": "Î",
        "ocirc": "ô", "ouml": "ö", "Ocirc": "Ô", "Ouml": "Ö", "oelig": "œ", "OElig": "Œ",
        "ugrave": "ù", "ucirc": "û", "uuml": "ü", "Ugrave": "Ù", "Ucirc": "Û", "Uuml": "Ü",
        "ntilde": "ñ", "szlig": "ß", "aacute": "á", "iacute": "í", "oacute": "ó", "uacute": "ú",
    ]

    /// `&amp;`, `&#39;`, `&#x27;` and the common named entities.
    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = ""
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if character == "&", let semicolon = text[index...].prefix(12).firstIndex(of: ";") {
                let entity = text[text.index(after: index)..<semicolon]
                var replacement: String?
                if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                    replacement = UInt32(entity.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                } else if entity.hasPrefix("#") {
                    replacement = UInt32(entity.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                } else {
                    replacement = namedEntities[String(entity)]
                }
                if let replacement {
                    result += replacement
                    index = text.index(after: semicolon)
                    continue
                }
            }
            result.append(character)
            index = text.index(after: index)
        }
        return result
    }
}
