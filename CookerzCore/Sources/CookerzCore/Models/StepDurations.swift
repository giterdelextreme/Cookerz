import Foundation

/// A cooking duration found in a step ("3 minutes", "1 h 30", "10–15 min").
public struct StepDuration: Hashable, Sendable, Codable {
    /// Length of the timer, in seconds. For a range, the lower bound.
    public var seconds: Int
    /// Upper bound of a range ("10–15 min" → 900), `nil` for a single duration.
    public var upperSeconds: Int?

    public init(seconds: Int, upperSeconds: Int? = nil) {
        self.seconds = seconds
        self.upperSeconds = upperSeconds
    }
}

/// Finds durations in step text, in English and French.
///
/// Understands, case- and accent-insensitively:
/// - numbers: `3`, `1.5`, `1,5`, `½`, `1½`, `1 1/2`, `one`…`twelve`, `un`/`une`…`douze`,
///   articles before a full unit word (`an hour`, `une heure`), `half`/`demi`;
/// - units: `s`/`sec`/`second(s)`/`seconde(s)`, `min`/`mn`/`minute(s)`, `h`/`hr`/`hour(s)`/`heure(s)`;
/// - compounds: `1 h 30`, `1h30`, `2 hours and 15 minutes`, `1 heure et demie`, `an hour and a half`,
///   `half an hour`, `une demi-heure`, `un quart d'heure`, `three quarters of an hour`;
/// - ranges: `10-15 min`, `10–15 minutes`, `10 to 15 minutes`, `10 à 15 minutes`, `6 or 7 minutes`,
///   `between 10 and 15 minutes`, `1 h to 1 h 30`.
///
/// A number only counts when a time unit follows it, so "3 eggs" or "180°C" never match.
public enum StepDurations {

    /// Every duration in `text`, in order, with the range of text it covers.
    public static func matches(in text: String) -> [(range: Range<String.Index>, duration: StepDuration)] {
        let tokens = tokenize(text)
        var result: [(Range<String.Index>, StepDuration)] = []
        var i = 0
        while i < tokens.count {
            if let (duration, next) = parseDuration(tokens, at: i) {
                result.append((tokens[i].range.lowerBound..<tokens[next - 1].range.upperBound, duration))
                i = next
            } else {
                i += 1
            }
        }
        return result
    }

    /// The duration written in `text` (the content of `~{…}` markup); `nil` when there is none.
    public static func parse(_ text: String) -> StepDuration? {
        matches(in: text).first?.duration
    }

    /// Short label: "3 min", "1 h 30", "10–15 min", "45 s".
    public static func label(for duration: StepDuration) -> String {
        guard let upper = duration.upperSeconds else { return label(seconds: duration.seconds) }
        // "10–15 min" when both ends are whole minutes under an hour, otherwise "1 h–1 h 30".
        if duration.seconds % 60 == 0, upper % 60 == 0, upper < 3600 {
            return "\(duration.seconds / 60)–\(upper / 60) min"
        }
        return "\(label(seconds: duration.seconds))–\(label(seconds: upper))"
    }

    /// "45 s", "3 min", "2 min 30 s", "1 h", "1 h 30".
    public static func label(seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        if hours > 0 {
            return minutes == 0 ? "\(hours) h" : String(format: "%d h %02d", hours, minutes)
        }
        if minutes > 0 {
            return secs == 0 ? "\(minutes) min" : "\(minutes) min \(secs) s"
        }
        return "\(secs) s"
    }

    // MARK: Tokens

    struct Token {
        enum Kind: Equatable {
            /// A number; `isFraction` for `½`, `1/2`…
            case number(Double, isFraction: Bool)
            /// A run of letters, lowercased and accent-free.
            case word(String)
            case dash
            case apostrophe
            /// Any other punctuation.
            case other
        }

        var kind: Kind
        var range: Range<String.Index>
    }

    private static let vulgarFractions: [Character: Double] = [
        "½": 0.5, "¼": 0.25, "¾": 0.75, "⅓": 1.0 / 3, "⅔": 2.0 / 3,
    ]

    static func tokenize(_ text: String) -> [Token] {
        var tokens: [Token] = []
        var i = text.startIndex

        while i < text.endIndex {
            let c = text[i]
            let start = i
            if c.isWhitespace {
                i = text.index(after: i)
            } else if let fraction = vulgarFractions[c] {
                i = text.index(after: i)
                tokens.append(Token(kind: .number(fraction, isFraction: true), range: start..<i))
            } else if c.isASCII, c.isNumber {
                var digits = ""
                while i < text.endIndex, text[i].isASCII, text[i].isNumber {
                    digits.append(text[i])
                    i = text.index(after: i)
                }
                var value = Double(digits) ?? 0
                var isFraction = false
                // Decimal "1.5" / "1,5", or fraction "1/2".
                if i < text.endIndex, [".", ",", "/"].contains(text[i]) {
                    let separator = text[i]
                    var j = text.index(after: i)
                    var more = ""
                    while j < text.endIndex, text[j].isASCII, text[j].isNumber {
                        more.append(text[j])
                        j = text.index(after: j)
                    }
                    if let next = Double(more), !more.isEmpty {
                        if separator == "/" {
                            if next > 0 {
                                value /= next
                                isFraction = true
                                i = j
                            }
                        } else if let decimal = Double("\(digits).\(more)") {
                            value = decimal
                            i = j
                        }
                    }
                }
                // "1½"
                if i < text.endIndex, let fraction = vulgarFractions[text[i]] {
                    value += fraction
                    i = text.index(after: i)
                }
                tokens.append(Token(kind: .number(value, isFraction: isFraction), range: start..<i))
            } else if c.isLetter {
                while i < text.endIndex, text[i].isLetter { i = text.index(after: i) }
                let word = String(text[start..<i]).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                tokens.append(Token(kind: .word(word), range: start..<i))
            } else {
                i = text.index(after: i)
                let kind: Token.Kind = switch c {
                case "-", "–", "—": .dash
                case "'", "’": .apostrophe
                default: .other
                }
                tokens.append(Token(kind: kind, range: start..<i))
            }
        }
        return tokens
    }

    // MARK: Vocabulary

    private enum Unit {
        case second, minute, hour

        var seconds: Double {
            switch self {
            case .second: 1
            case .minute: 60
            case .hour: 3600
            }
        }
    }

    /// Unit words; `true` when the word is spelled out (an article may precede it: "an hour").
    private static let units: [String: (unit: Unit, isFullWord: Bool)] = [
        "s": (.second, false), "sec": (.second, false), "secs": (.second, false),
        "second": (.second, true), "seconds": (.second, true),
        "seconde": (.second, true), "secondes": (.second, true),
        "min": (.minute, false), "mins": (.minute, false), "mn": (.minute, false),
        "minute": (.minute, true), "minutes": (.minute, true),
        "h": (.hour, false), "hr": (.hour, false), "hrs": (.hour, false),
        "hour": (.hour, true), "hours": (.hour, true),
        "heure": (.hour, true), "heures": (.hour, true),
    ]

    private static let numberWords: [String: Double] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
        "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20, "thirty": 30,
        "forty": 40, "fifty": 50,
        "deux": 2, "trois": 3, "quatre": 4, "cinq": 5, "sept": 7, "huit": 8, "neuf": 9,
        "dix": 10, "onze": 11, "douze": 12, "quinze": 15, "vingt": 20, "trente": 30, "quarante": 40,
        "cinquante": 50,
    ]
    private static let articles: Set<String> = ["a", "an", "un", "une"]
    private static let halves: Set<String> = ["half", "demi", "demie"]
    private static let quarters: Set<String> = ["quarter", "quarters", "quart", "quarts"]
    private static let rangeWords: Set<String> = ["to", "a", "or", "ou", "and", "et"]
    private static let andWords: Set<String> = ["and", "et"]

    // MARK: Grammar

    private static func word(_ tokens: [Token], _ i: Int) -> String? {
        guard i < tokens.count, case .word(let word) = tokens[i].kind else { return nil }
        return word
    }

    /// A number: digits (with a following fraction, "1 1/2"), a number word, an article, or "half".
    /// `isArticle` is set for "a"/"an"/"un"/"une", which only count before a spelled-out unit.
    private static func parseNumber(_ tokens: [Token], at i: Int) -> (value: Double, next: Int, isArticle: Bool)? {
        guard i < tokens.count else { return nil }
        switch tokens[i].kind {
        case let .number(value, isFraction):
            if !isFraction, i + 1 < tokens.count, case let .number(fraction, true) = tokens[i + 1].kind, fraction < 1 {
                return (value + fraction, i + 2, false)
            }
            return (value, i + 1, false)
        case .word(let word):
            if let value = numberWords[word] { return (value, i + 1, false) }
            if articles.contains(word) {
                // "a half hour", "une demi-heure"
                if let half = parseHalf(tokens, at: i + 1) { return (0.5, half, false) }
                return (1, i + 1, true)
            }
            if let half = parseHalf(tokens, at: i) { return (0.5, half, false) }
            return nil
        default:
            return nil
        }
    }

    /// "half", "half an", "demi-": returns the index after it.
    private static func parseHalf(_ tokens: [Token], at i: Int) -> Int? {
        guard let word = word(tokens, i), halves.contains(word) else { return nil }
        var next = i + 1
        if next < tokens.count, tokens[next].kind == .dash { next += 1 }        // "demi-heure"
        if let article = self.word(tokens, next), article == "an" || article == "a" { next += 1 } // "half an hour"
        return next
    }

    /// A unit word; abbreviations are refused after an article ("à s." in "1 c. à s." is not a time).
    private static func parseUnit(_ tokens: [Token], at i: Int, afterArticle: Bool) -> (unit: Unit, next: Int)? {
        guard let word = word(tokens, i), let entry = units[word] else { return nil }
        if afterArticle, !entry.isFullWord { return nil }
        return (entry.unit, i + 1)
    }

    /// One amount with its unit and compound tail, in seconds: "1 h 30", "2 hours and 15 minutes".
    private static func parseAmount(_ tokens: [Token], at i: Int) -> (seconds: Double, next: Int)? {
        guard let number = parseNumber(tokens, at: i) else { return nil }
        let value = number.value
        var next = number.next

        // "un quart d'heure", "three quarters of an hour", "a quarter hour"
        if let quarter = word(tokens, next), quarters.contains(quarter) {
            var j = next + 1
            if word(tokens, j) == "d", j + 1 < tokens.count, tokens[j + 1].kind == .apostrophe { j += 2 }
            else if word(tokens, j) == "of" {
                j += 1
                if let article = self.word(tokens, j), article == "an" || article == "a" { j += 1 }
            }
            guard let (unit, after) = parseUnit(tokens, at: j, afterArticle: true), unit == .hour else { return nil }
            return (value * 0.25 * 3600, after)
        }

        guard let (unit, afterUnit) = parseUnit(tokens, at: next, afterArticle: number.isArticle) else { return nil }
        var seconds = value * unit.seconds
        next = afterUnit

        // "and a half" / "et demie"
        var j = next
        if let word = word(tokens, j), andWords.contains(word) { j += 1 }
        if let word = word(tokens, j), articles.contains(word) { j += 1 }
        if let word = word(tokens, j), halves.contains(word), j > next {
            return (seconds + 0.5 * unit.seconds, j + 1)
        }

        // "1 h 30", "1 hour 30 minutes", "2 hours and 15 minutes", "5 minutes 30 seconds"
        guard unit != .second else { return (seconds, next) }
        let smaller: Unit = unit == .hour ? .minute : .second
        j = next
        if let word = word(tokens, j), andWords.contains(word) { j += 1 }
        if j < tokens.count, case let .number(extra, false) = tokens[j].kind {
            if let (secondUnit, after) = parseUnit(tokens, at: j + 1, afterArticle: false), secondUnit == smaller {
                seconds += extra * smaller.seconds
                next = after
            } else if j == next, unit == .hour, extra < 60,
                      let word = word(tokens, next - 1), word == "h" {
                // "1 h 30" / "1h30": bare minutes right after the "h" abbreviation.
                seconds += extra * 60
                next = j + 1
            }
        }
        return (seconds, next)
    }

    /// A duration, possibly a range, starting at token `i`.
    private static func parseDuration(_ tokens: [Token], at i: Int) -> (StepDuration, next: Int)? {
        // Range of bare numbers: "10-15 min", "10 to 15 minutes", "6 or 7 minutes",
        // "(between) 10 and 15 minutes".
        if let first = parseNumber(tokens, at: i), !first.isArticle,
           first.next < tokens.count, isRangeConnector(tokens[first.next]),
           let upper = parseAmount(tokens, at: first.next + 1) {
            // Lower bound uses the unit of the upper one ("10–15 min" → 10 min).
            let unitSeconds = upperUnitSeconds(tokens, from: first.next + 1)
            let lower = first.value * unitSeconds
            if let duration = makeDuration(lower: lower, upper: upper.seconds) { return (duration, upper.next) }
        }

        guard let amount = parseAmount(tokens, at: i) else { return nil }
        // "1 h to 1 h 30", "5 min - 10 min"
        if amount.next < tokens.count, isRangeConnector(tokens[amount.next]),
           let upper = parseAmount(tokens, at: amount.next + 1),
           let duration = makeDuration(lower: amount.seconds, upper: upper.seconds) {
            return (duration, upper.next)
        }
        guard let duration = makeDuration(lower: amount.seconds, upper: nil) else { return nil }
        return (duration, amount.next)
    }

    private static func isRangeConnector(_ token: Token) -> Bool {
        switch token.kind {
        case .dash: true
        case .word(let word): rangeWords.contains(word)
        default: false
        }
    }

    /// Seconds per unit of the upper bound of "10–15 min": the unit right after its number.
    private static func upperUnitSeconds(_ tokens: [Token], from i: Int) -> Double {
        guard let number = parseNumber(tokens, at: i),
              let (unit, _) = parseUnit(tokens, at: number.next, afterArticle: number.isArticle) else {
            return 60
        }
        return unit.seconds
    }

    /// Rounds to whole seconds; refuses zero and anything over 48 hours. An upper bound not
    /// above the lower one is dropped.
    private static func makeDuration(lower: Double, upper: Double?) -> StepDuration? {
        let seconds = Int(lower.rounded())
        guard seconds > 0, seconds <= 48 * 3600 else { return nil }
        let upperSeconds = upper.map { Int($0.rounded()) }.flatMap { $0 > seconds && $0 <= 48 * 3600 ? $0 : nil }
        return StepDuration(seconds: seconds, upperSeconds: upperSeconds)
    }
}
