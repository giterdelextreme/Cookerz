import Foundation

/// Reads and writes the grocery list (`GroceryList.json`, see `RecipeLibrary.groceryListURL(root:)`).
/// The file is small and rewritten whole on every change.
public actor GroceryStore {
    public nonisolated let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// The saved list, or an empty one when nothing has been saved yet.
    public func load() throws -> GroceryList {
        guard FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) else {
            return GroceryList()
        }
        return try Recipe.makeDecoder().decode(GroceryList.self, from: Data(contentsOf: fileURL))
    }

    public func save(_ list: GroceryList) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Recipe.makeEncoder().encode(list).write(to: fileURL, options: .atomic)
    }
}
