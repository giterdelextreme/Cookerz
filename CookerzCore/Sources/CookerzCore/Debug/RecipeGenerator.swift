#if DEBUG
import CoreGraphics
import Foundation

/// Debug-only generator for fake recipes, used to measure memory, search latency and
/// cold-start time at 1,000 / 10,000 recipes. Compiled out of release builds.
public struct RecipeGenerator: Sendable {

    /// Small deterministic PRNG (SplitMix64) so seeded data sets are reproducible.
    struct SeededRandom: RandomNumberGenerator {
        private var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    public let seed: UInt64

    public init(seed: UInt64 = 42) {
        self.seed = seed
    }

    private static let adjectives = ["Smoky", "Crispy", "Creamy", "Spicy", "Rustic", "Zesty", "Golden", "Herby",
                                     "Grandma's", "Weeknight", "Slow-cooked", "Roasted", "Fresh", "Velvety"]
    private static let dishes = ["tomato pasta", "lentil soup", "chicken curry", "mushroom risotto", "potato gratin",
                                 "salmon fillet", "vegetable stir-fry", "apple tart", "chocolate mousse", "quiche lorraine",
                                 "ratatouille", "fondue", "rösti", "crème brûlée", "pumpkin velouté", "beef stew",
                                 "falafel bowl", "pea risotto", "lemon cake", "shakshuka"]
    private static let styles = ["", "", "", " with herbs", " provençale", " au gratin", " with garlic bread",
                                 " for two", " with lemon", " alla nonna"]
    private static let ingredients: [(name: String, unit: String?, range: ClosedRange<Double>)] = [
        ("flour", "g", 50...500), ("butter", "g", 10...250), ("sugar", "g", 10...200),
        ("milk", "ml", 50...500), ("cream", "dl", 1...4), ("olive oil", "tbsp", 1...4),
        ("salt", "tsp", 0.25...2), ("pepper", "tsp", 0.25...1), ("eggs", nil, 1...6),
        ("onions", nil, 1...3), ("garlic cloves", nil, 1...4), ("tomatoes", nil, 2...6),
        ("potatoes", "kg", 0.5...1.5), ("rice", "g", 150...400), ("lentils", "g", 100...300),
        ("chicken breast", "g", 200...800), ("parmesan", "g", 20...100), ("white wine", "cl", 5...20),
        ("vegetable stock", "l", 0.5...2), ("lemon", nil, 1...2), ("thyme", "tsp", 0.5...2),
        ("paprika", "tsp", 0.5...2), ("honey", "tbsp", 1...3), ("cumin", "tsp", 0.25...1),
    ]
    private static let steps = ["Preheat the oven to 200 °C.", "Finely chop the onions and garlic.",
                                "Heat the oil in a large pan.", "Season generously with salt and pepper.",
                                "Simmer gently for 20 minutes, stirring now and then.", "Whisk the eggs with the milk.",
                                "Bake until golden, about 25 minutes.", "Fold in the cream and herbs.",
                                "Rest for 5 minutes before serving.", "Bring a large pot of salted water to the boil.",
                                "Blend until smooth.", "Garnish with fresh herbs and serve hot."]
    private static let tags = ["vegetarian", "vegan", "quick", "dessert", "soup", "pasta", "meat", "fish",
                               "baking", "comfort food", "summer", "winter", "swiss", "french", "spicy"]

    /// Generates recipe number `index` of the data set (same seed + index → same recipe, new UUID).
    public func recipe(_ index: Int) -> Recipe {
        var rng = SeededRandom(seed: seed &+ UInt64(index) &* 7919)
        let title = "\(Self.adjectives.randomElement(using: &rng)!) \(Self.dishes.randomElement(using: &rng)!)"
            + Self.styles.randomElement(using: &rng)!

        let ingredients = Self.ingredients.shuffled(using: &rng).prefix(Int.random(in: 4...12, using: &rng)).map { item in
            let raw = Double.random(in: item.range, using: &rng)
            let quantity = item.unit == nil || item.unit == "tsp" || item.unit == "tbsp"
                ? (raw * 4).rounded() / 4
                : (raw * 10).rounded() / 10
            return Ingredient(quantity: max(0.25, quantity), unit: item.unit, name: item.name)
        }
        let steps = Array(Self.steps.shuffled(using: &rng).prefix(Int.random(in: 3...8, using: &rng)))
        let tags = Array(Self.tags.shuffled(using: &rng).prefix(Int.random(in: 1...4, using: &rng)))

        return Recipe(
            title: title,
            summary: "Generated recipe #\(index + 1) for performance testing.",
            ingredients: Array(ingredients),
            steps: steps,
            prepMinutes: Int.random(in: 1...6, using: &rng) * 5,
            cookMinutes: Bool.random(using: &rng) ? Int.random(in: 1...24, using: &rng) * 5 : nil,
            servings: Int.random(in: 1...8, using: &rng),
            tags: tags
        )
    }

    /// A small set of distinct encoded images, reused across generated recipes so that
    /// seeding 10,000 recipes doesn't spend minutes encoding HEIC.
    public static func samplePhotos(count: Int = 8) throws -> [RecipeImages] {
        try (0..<count).map { index in
            try ImageProcessor.makeImages(from: gradientImage(hue: Double(index) / Double(count)))
        }
    }

    /// Writes `count` generated recipes (each with a photo) into the store, then rebuilds the index once.
    public func seed(count: Int, into library: RecipeLibrary, progress: (@Sendable (Int) -> Void)? = nil) async throws {
        let photos = try Self.samplePhotos()
        for index in 0..<count {
            try await library.store.save(recipe(index), photo: .replace(photos[index % photos.count]))
            if index % 100 == 99 { progress?(index + 1) }
        }
        try await library.rebuildIndex()
    }

    static func gradientImage(hue: Double, width: Int = 1200, height: Int = 900) throws -> CGImage {
        let space = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw ImageProcessorError.encodingFailed }

        func color(_ h: Double, _ brightness: Double) -> CGColor {
            // HSV → RGB with full saturation.
            let i = Int(h * 6) % 6, f = h * 6 - Double(Int(h * 6))
            let p = 0.0, q = 1 - f, t = f
            let (r, g, b): (Double, Double, Double) = switch i {
            case 0: (1, t, p)
            case 1: (q, 1, p)
            case 2: (p, 1, t)
            case 3: (p, q, 1)
            case 4: (t, p, 1)
            default: (1, p, q)
            }
            return CGColor(srgbRed: r * brightness, green: g * brightness, blue: b * brightness, alpha: 1)
        }
        let colors = [color(hue, 0.95), color((hue + 0.1).truncatingRemainder(dividingBy: 1), 0.55)] as CFArray
        guard let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1]) else {
            throw ImageProcessorError.encodingFailed
        }
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        guard let image = context.makeImage() else { throw ImageProcessorError.encodingFailed }
        return image
    }
}
#endif
