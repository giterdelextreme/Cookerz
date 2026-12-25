import CookerzCore
import CoreGraphics
import Foundation

/// Recipes read from disk, kept in memory so reopening (or opening a prefetched one) is instant.
/// Entries are dropped on save, delete, and when a refresh finds the file changed.
final class RecipeCache {
    private final class Entry {
        let recipe: Recipe
        init(_ recipe: Recipe) { self.recipe = recipe }
    }

    private let cache = NSCache<NSUUID, Entry>()

    init(countLimit: Int = 200) {
        cache.countLimit = countLimit
    }

    func recipe(for id: UUID) -> Recipe? {
        cache.object(forKey: id as NSUUID)?.recipe
    }

    func insert(_ recipe: Recipe) {
        cache.setObject(Entry(recipe), forKey: recipe.id as NSUUID)
    }

    func remove(_ id: UUID) {
        cache.removeObject(forKey: id as NSUUID)
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}

/// Small, bounded in-memory cache of decoded thumbnails.
/// `NSCache` evicts automatically under memory pressure and when the cost limit is reached.
final class ThumbnailCache {
    private let cache = NSCache<NSUUID, CGImage>()

    init(costLimitBytes: Int = 16 * 1024 * 1024) {
        cache.totalCostLimit = costLimitBytes
    }

    func image(for id: UUID) -> CGImage? {
        cache.object(forKey: id as NSUUID)
    }

    func insert(_ image: CGImage, for id: UUID) {
        cache.setObject(image, forKey: id as NSUUID, cost: ImageProcessor.memoryCost(of: image))
    }

    func remove(_ id: UUID) {
        cache.removeObject(forKey: id as NSUUID)
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}
