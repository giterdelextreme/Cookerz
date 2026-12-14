import Foundation

/// Reads and writes the grocery list, one line per file: `Groceries/<uuid>.json`
/// (see `RecipeLibrary.groceriesDirectory(root:)`).
///
/// Saving writes only the lines that changed, so checking an item off on one phone and adding
/// one on another both survive the sync.
public actor GroceryStore {
    public nonisolated let directory: URL
    /// The old single-file list (`GroceryList.json`), migrated once and then renamed `.migrated`.
    public nonisolated let legacyFileURL: URL?
    private var folder: ItemFolder<GroceryItem>

    public init(directory: URL, legacyFileURL: URL? = nil) throws {
        self.directory = directory
        self.legacyFileURL = legacyFileURL
        folder = try ItemFolder(directory: directory, files: FileAccess(root: directory))
    }

    /// The saved list (empty when nothing has been saved yet). Migrates the old file first.
    public func load() throws -> GroceryList {
        try migrateLegacyFileIfNeeded()
        return GroceryList(storedItems: folder.loadAll())
    }

    /// Writes changed lines and deletes removed ones.
    public func save(_ list: GroceryList) throws {
        try folder.replaceAll(with: list.items)
    }

    /// Lines added, changed or removed by another device since the last load, save or refresh.
    public func changes() -> FolderChanges<GroceryItem> {
        folder.changes()
    }

    private func migrateLegacyFileIfNeeded() throws {
        guard let legacyFileURL,
              FileManager.default.fileExists(atPath: legacyFileURL.path(percentEncoded: false)),
              folder.ids().isEmpty else { return }
        var list = try Recipe.makeDecoder().decode(GroceryList.self, from: Data(contentsOf: legacyFileURL))
        for index in list.items.indices {
            list.items[index].position = index + 1
        }
        try folder.save(list.items)
        try FileManager.default.moveItem(at: legacyFileURL, to: legacyFileURL.appendingPathExtension("migrated"))
    }
}
