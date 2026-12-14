import Foundation

/// Reads and writes the pantry, one product (with its packs) per file: `Pantry/<uuid>.json`
/// (see `RecipeLibrary.pantryDirectory(root:)`).
///
/// Saving writes only the products that changed, so two devices editing different products
/// never conflict. The former `Pantry.sqlite` is migrated once and kept as `Pantry.sqlite.migrated`.
public actor PantryStore {
    public nonisolated let directory: URL
    public nonisolated let legacyDatabaseURL: URL?
    private var folder: ItemFolder<PantryProduct>

    public init(directory: URL, legacyDatabaseURL: URL? = nil) throws {
        self.directory = directory
        self.legacyDatabaseURL = legacyDatabaseURL
        folder = try ItemFolder(directory: directory, files: FileAccess(root: directory))
    }

    // MARK: Reading

    /// Every product, by name. Migrates the old database first.
    public func loadAll() throws -> [PantryProduct] {
        try migrateLegacyDatabaseIfNeeded()
        return folder.loadAll().sorted(by: Pantry.storedOrder)
    }

    /// Products added, changed or removed by another device since the last load, save or refresh.
    public func changes() -> FolderChanges<PantryProduct> {
        folder.changes()
    }

    // MARK: Writing

    /// Inserts or replaces one product.
    public func save(_ product: PantryProduct) throws {
        try folder.save([product])
    }

    /// Inserts or replaces several products (unchanged ones aren't rewritten).
    public func save(_ products: [PantryProduct]) throws {
        try folder.save(products)
    }

    /// Deletes a product and its packs.
    public func delete(_ id: PantryProduct.ID) throws {
        try folder.delete(id)
    }

    // MARK: Migration

    private func migrateLegacyDatabaseIfNeeded() throws {
        guard let legacyDatabaseURL,
              FileManager.default.fileExists(atPath: legacyDatabaseURL.path(percentEncoded: false)),
              folder.ids().isEmpty else { return }
        // Scoped so the database is closed (and its WAL checkpointed) before renaming.
        let products = try { try LegacyPantryDatabase(fileURL: legacyDatabaseURL).loadAll() }()
        try folder.save(products)
        let path = legacyDatabaseURL.path(percentEncoded: false)
        for suffix in ["", "-wal", "-shm"] where FileManager.default.fileExists(atPath: path + suffix) {
            try FileManager.default.moveItem(atPath: path + suffix, toPath: path + ".migrated" + suffix)
        }
    }
}
