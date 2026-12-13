import Foundation

/// Position of an ingredient inside `Recipe.ingredientGroups`.
public struct IngredientRef: Hashable, Sendable, Codable {
    public var group: Int
    public var index: Int

    public init(group: Int, index: Int) {
        self.group = group
        self.index = index
    }
}

/// A piece of a step's text: plain text, an ingredient mention, or a cooking duration.
public enum StepSegment: Hashable, Sendable {
    case text(String)
    /// `text` is what the step shows. `refs` lists every ingredient the mention can mean,
    /// several when the same name exists in more than one group ("butter" in Dish and Sauce).
    case mention(text: String, refs: [IngredientRef])
    /// A duration the reader can start a timer for ("3 minutes", "1 h 30"); `text` is what the step shows.
    case timer(text: String, duration: StepDuration)
}

/// Finds ingredient mentions and cooking durations in step text.
///
/// Durations: `~{3 minutes}` marks one explicitly (`~~` is a literal `~`; markup that is not a
/// duration shows as plain text), and durations in the rest of the text are detected
/// automatically, see `StepDurations`.
///
/// Ingredients come from two sources, both always active:
/// 1. **Markup** written by the user:
///    - `@flour`: a single word (letters, digits, `-`).
///    - `@{olive oil}`: any name, including spaces.
///    - `@{Sauce/butter}`: the ingredient named "butter" in the group "Sauce".
///    - `@@` is a literal `@`. An `@` right after a letter or digit (e.g. `a@b.ch`) is not markup.
///    Markup that matches no ingredient shows as plain text (without the `@`).
/// 2. **Automatic matching** of ingredient names in the rest of the text: case- and
///    accent-insensitive, whole words, simple plurals, longest names first.
public enum IngredientMentions {

    // MARK: Public API

    /// Splits `step` into text and mentions, resolved against `groups`.
    public static func segments(in step: String, groups: [IngredientGroup]) -> [StepSegment] {
        let candidates = automaticCandidates(for: groups)
        var result: [StepSegment] = []
        for token in tokenize(step) {
            switch token {
            case .text(let text):
                // Durations first; ingredient names are matched in the text around them.
                var cursor = text.startIndex
                for (range, duration) in StepDurations.matches(in: text) {
                    result += automaticSegments(in: String(text[cursor..<range.lowerBound]), candidates: candidates)
                    result.append(.timer(text: String(text[range]), duration: duration))
                    cursor = range.upperBound
                }
                result += automaticSegments(in: String(text[cursor...]), candidates: candidates)
            case let .markup(display, group, name):
                let refs = resolve(name: name, group: group, in: groups)
                result.append(refs.isEmpty ? .text(display) : .mention(text: display, refs: refs))
            case let .timer(display, duration):
                result.append(.timer(text: display, duration: duration))
            }
        }
        return merged(result)
    }

    /// The durations of a step, in order (each one gets a timer button).
    public static func durations(in step: String) -> [(text: String, duration: StepDuration)] {
        segments(in: step, groups: []).compactMap { segment in
            if case let .timer(text, duration) = segment { (text, duration) } else { nil }
        }
    }

    /// For every mentioned ingredient, the indices of the steps that mention it (ascending, no duplicates).
    public static func usages(in recipe: Recipe) -> [IngredientRef: [Int]] {
        var usages: [IngredientRef: [Int]] = [:]
        for (stepIndex, step) in recipe.steps.enumerated() {
            for case let .mention(_, refs) in segments(in: step, groups: recipe.ingredientGroups) {
                for ref in refs where usages[ref]?.last != stepIndex {
                    usages[ref, default: []].append(stepIndex)
                }
            }
        }
        return usages
    }

    /// The markup that links to `ref`, always braced: `@{flour}`, `@{olive oil}`, or
    /// `@{Sauce/butter}` when another group has an ingredient with the same name.
    public static func markup(for ref: IngredientRef, in groups: [IngredientGroup]) -> String {
        guard let ingredient = groups.ingredient(at: ref) else { return "" }
        let name = ingredient.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = normalized(name)
        let isAmbiguous = groups.enumerated().contains { groupIndex, group in
            group.ingredients.enumerated().contains { index, other in
                IngredientRef(group: groupIndex, index: index) != ref && normalized(other.name) == key
            }
        }
        if isAmbiguous {
            return "@{\(groups[ref.group].name.trimmingCharacters(in: .whitespacesAndNewlines))/\(name)}"
        }
        return "@{\(name)}"
    }

    /// The step as shown to the reader: markup replaced by its display text.
    /// Used for search indexing.
    public static func plainText(_ step: String) -> String {
        tokenize(step).map { token in
            switch token {
            case .text(let text): text
            case .markup(let display, _, _): display
            case .timer(let display, _): display
            }
        }.joined()
    }

    // MARK: Markup tokenizer

    enum Token: Equatable {
        case text(String)
        /// `group` is `nil` when the markup has no `Group/` prefix; `""` addresses the unnamed group.
        case markup(display: String, group: String?, name: String)
        /// `~{3 minutes}` whose content is a duration.
        case timer(display: String, duration: StepDuration)
    }

    static func tokenize(_ step: String) -> [Token] {
        var tokens: [Token] = []
        var buffer = ""
        var previous: Character?
        var i = step.startIndex

        func flush() {
            if !buffer.isEmpty { tokens.append(.text(buffer)) }
            buffer = ""
        }

        while i < step.endIndex {
            let character = step[i]
            let next = step.index(after: i)
            // "~~" → literal "~"; "~{3 minutes}" → timer (plain text when it is not a duration).
            if character == "~", next < step.endIndex {
                if step[next] == "~" {
                    buffer.append("~")
                    previous = "~"
                    i = step.index(after: next)
                    continue
                }
                if step[next] == "{", let close = step[next...].firstIndex(of: "}") {
                    let inner = String(step[step.index(after: next)..<close]).trimmingCharacters(in: .whitespaces)
                    if let duration = StepDurations.parse(inner) {
                        flush()
                        tokens.append(.timer(display: inner, duration: duration))
                    } else {
                        buffer += inner
                    }
                    previous = "}"
                    i = step.index(after: close)
                    continue
                }
            }
            guard character == "@", next < step.endIndex else {
                buffer.append(character)
                previous = character
                i = next
                continue
            }
            // "@@" → literal "@".
            if step[next] == "@" {
                buffer.append("@")
                previous = "@"
                i = step.index(after: next)
                continue
            }
            let isAtBoundary = previous.map { !($0.isLetter || $0.isNumber) } ?? true
            if isAtBoundary, step[next] == "{",
               let close = step[next...].firstIndex(of: "}") {
                let inner = String(step[step.index(after: next)..<close]).trimmingCharacters(in: .whitespaces)
                if !inner.isEmpty {
                    flush()
                    tokens.append(markupToken(braced: inner))
                    previous = "}"
                    i = step.index(after: close)
                    continue
                }
            }
            if isAtBoundary, step[next].isLetter || step[next].isNumber {
                var end = next
                while end < step.endIndex, isWordCharacter(step[end]) { end = step.index(after: end) }
                // A trailing "-" belongs to the sentence, not the name ("@flour-" → "flour").
                while end > next, let last = step[..<end].last, !(last.isLetter || last.isNumber) {
                    end = step.index(before: end)
                }
                let word = String(step[next..<end])
                flush()
                tokens.append(.markup(display: word, group: nil, name: word))
                previous = step[step.index(before: end)]
                i = end
                continue
            }
            buffer.append(character)
            previous = character
            i = next
        }
        flush()
        return tokens
    }

    /// `"Sauce/butter"` → group "Sauce", name "butter"; `"olive oil"` → no group.
    private static func markupToken(braced inner: String) -> Token {
        guard let slash = inner.firstIndex(of: "/") else {
            return .markup(display: inner, group: nil, name: inner)
        }
        let group = inner[..<slash].trimmingCharacters(in: .whitespaces)
        let name = inner[inner.index(after: slash)...].trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return .markup(display: inner, group: nil, name: inner) }
        return .markup(display: name, group: group, name: name)
    }

    private static func isWordCharacter(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == "-"
    }

    // MARK: Markup resolution

    /// Ingredients matching an explicit markup name. Tries, in order: same name (or plural
    /// variant); then ingredients whose name contains the markup as a whole word
    /// (`@garlic` → "garlic cloves").
    ///
    /// A `group` that names no group (e.g. the group was renamed) falls back to the whole
    /// `Group/name` as a name (names containing "/"), then to `name` in every group.
    static func resolve(name: String, group: String?, in groups: [IngredientGroup]) -> [IngredientRef] {
        let groupIndices: [Int]
        if let group {
            let key = normalized(group)
            groupIndices = groups.indices.filter { normalized(groups[$0].name) == key }
            if groupIndices.isEmpty {
                let whole = resolve(name: "\(group)/\(name)", group: nil, in: groups)
                return whole.isEmpty ? resolve(name: name, group: nil, in: groups) : whole
            }
        } else {
            groupIndices = Array(groups.indices)
        }

        let forms = variants(of: name)
        let all = groupIndices.flatMap { g in
            groups[g].ingredients.indices.map { IngredientRef(group: g, index: $0) }
        }
        let exact = all.filter { ref in
            guard let ingredient = groups.ingredient(at: ref) else { return false }
            return !variants(of: ingredient.name).isDisjoint(with: forms)
        }
        if !exact.isEmpty { return exact }

        return all.filter { ref in
            guard let ingredient = groups.ingredient(at: ref) else { return false }
            let words = Set(normalized(ingredient.name).split(separator: " ").map(String.init))
            return !words.isDisjoint(with: forms)
        }
    }

    // MARK: Automatic matching

    /// A searchable form of one or more ingredient names (same normalized form → same candidate).
    struct Candidate {
        var pattern: String
        var refs: [IngredientRef]
    }

    /// Every ingredient name and its plural/singular variants, longest first.
    static func automaticCandidates(for groups: [IngredientGroup]) -> [Candidate] {
        var byForm: [String: Candidate] = [:]
        for (g, group) in groups.enumerated() {
            for (i, ingredient) in group.ingredients.enumerated() {
                let ref = IngredientRef(group: g, index: i)
                for form in variants(of: ingredient.name) where form.count >= 2 {
                    if byForm[form]?.refs.contains(ref) == true { continue }
                    byForm[form, default: Candidate(pattern: form, refs: [])].refs.append(ref)
                }
            }
        }
        return byForm.values.sorted {
            $0.pattern.count != $1.pattern.count ? $0.pattern.count > $1.pattern.count : $0.pattern < $1.pattern
        }
    }

    private static func automaticSegments(in text: String, candidates: [Candidate]) -> [StepSegment] {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var matches: [(range: Range<String.Index>, refs: [IngredientRef])] = []

        for candidate in candidates {
            var searchStart = text.startIndex
            while searchStart < text.endIndex,
                  let range = text.range(of: candidate.pattern, options: options, range: searchStart..<text.endIndex) {
                searchStart = range.upperBound
                guard !range.isEmpty, isWholeWord(range, in: text),
                      !matches.contains(where: { $0.range.overlaps(range) }) else { continue }
                matches.append((range, candidate.refs.sorted { ($0.group, $0.index) < ($1.group, $1.index) }))
            }
        }

        matches.sort { $0.range.lowerBound < $1.range.lowerBound }
        var segments: [StepSegment] = []
        var cursor = text.startIndex
        for match in matches {
            if cursor < match.range.lowerBound { segments.append(.text(String(text[cursor..<match.range.lowerBound]))) }
            segments.append(.mention(text: String(text[match.range]), refs: match.refs))
            cursor = match.range.upperBound
        }
        if cursor < text.endIndex { segments.append(.text(String(text[cursor...]))) }
        return segments
    }

    private static func isWholeWord(_ range: Range<String.Index>, in text: String) -> Bool {
        if range.lowerBound > text.startIndex {
            let before = text[text.index(before: range.lowerBound)]
            if before.isLetter || before.isNumber { return false }
        }
        if range.upperBound < text.endIndex {
            let after = text[range.upperBound]
            if after.isLetter || after.isNumber { return false }
        }
        return true
    }

    // MARK: Normalization

    /// Lowercased, accent-free, single-spaced.
    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    /// Normalized name plus simple plural/singular forms: "egg" ↔ "eggs",
    /// "tomato" ↔ "tomatoes", "gâteau" ↔ "gâteaux". Over-generation is harmless:
    /// a nonsense form simply never appears in a step.
    static func variants(of name: String) -> Set<String> {
        let base = normalized(name)
        guard !base.isEmpty else { return [] }
        var forms: Set<String> = [base, base + "s", base + "es"]
        if base.hasSuffix("au") || base.hasSuffix("eu") { forms.insert(base + "x") }
        if base.count > 3 {
            if base.hasSuffix("es") { forms.insert(String(base.dropLast(2))) }
            if base.hasSuffix("s") || base.hasSuffix("x") { forms.insert(String(base.dropLast())) }
        }
        return forms
    }

    /// Joins adjacent text segments (automatic matching splits text around each markup).
    private static func merged(_ segments: [StepSegment]) -> [StepSegment] {
        var result: [StepSegment] = []
        for segment in segments {
            if case .text(let new) = segment, case .text(let old)? = result.last {
                result[result.count - 1] = .text(old + new)
            } else if case .text(let new) = segment, new.isEmpty {
                continue
            } else {
                result.append(segment)
            }
        }
        return result
    }
}

extension Array where Element == IngredientGroup {
    /// The ingredient at `ref`, or `nil` when it is out of range.
    public func ingredient(at ref: IngredientRef) -> Ingredient? {
        guard indices.contains(ref.group), self[ref.group].ingredients.indices.contains(ref.index) else { return nil }
        return self[ref.group].ingredients[ref.index]
    }
}
