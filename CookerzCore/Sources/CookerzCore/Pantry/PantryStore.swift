import Foundation

/// Reads and writes the pantry (`Pantry.sqlite`, see `RecipeLibrary.pantryURL(root:)`).
///
/// Unlike the search index this file is the source of truth: the schema only ever migrates
/// forward, and a file that can't be opened is reported, never deleted.
public actor PantryStore {
    /// Schema version written by this build (`PRAGMA user_version`).
    static let schemaVersion = 1

    public nonisolated let fileURL: URL
    private let db: SQLiteDatabase

    public init(fileURL: URL) throws {
        self.fileURL = fileURL
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let db = try SQLiteDatabase(url: fileURL)
        try db.execute("PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA foreign_keys = ON;")
        try Self.migrate(db)
        self.db = db
    }

    /// Brings an older (or new, empty) file up to `schemaVersion`, keeping its data.
    private static func migrate(_ db: SQLiteDatabase) throws {
        let query = try db.prepare("PRAGMA user_version")
        let version = try query.step() ? Int(query.int(0)) : 0
        guard version <= schemaVersion else {
            throw SQLiteError(code: 0, message: "The pantry was saved by a newer version of Cookerz.")
        }
        if version < 1 {
            try db.transaction {
                try db.execute("""
                    CREATE TABLE product (
                        id TEXT PRIMARY KEY,
                        name TEXT NOT NULL COLLATE NOCASE,
                        buy_url TEXT,
                        notes TEXT,
                        low_quantity REAL,
                        low_unit TEXT,
                        created_at REAL NOT NULL -- seconds since 2001
                    );
                    CREATE INDEX product_by_name ON product (name);
                    CREATE TABLE batch (
                        id TEXT PRIMARY KEY,
                        product_id TEXT NOT NULL REFERENCES product (id) ON DELETE CASCADE,
                        quantity REAL,
                        unit TEXT,
                        expires_on TEXT, -- yyyy-MM-dd
                        opened_on TEXT,
                        added_at REAL NOT NULL
                    );
                    CREATE INDEX batch_by_product ON batch (product_id);
                    CREATE INDEX batch_by_expiry ON batch (expires_on);
                    PRAGMA user_version = 1;
                    """)
            }
        }
        // Later versions: `if version < 2 { ALTER TABLE … }`, then bump `schemaVersion`.
    }

    // MARK: Reading

    /// Every product with its batches, products by name, batches in the order added.
    public func loadAll() throws -> [PantryProduct] {
        var products: [PantryProduct] = []
        var indexByID: [UUID: Int] = [:]
        let productQuery = try db.prepare("""
            SELECT id, name, buy_url, notes, low_quantity, low_unit, created_at
            FROM product ORDER BY name, created_at
            """)
        while try productQuery.step() {
            guard let id = UUID(uuidString: productQuery.text(0)) else { continue }
            indexByID[id] = products.count
            products.append(PantryProduct(
                id: id,
                name: productQuery.text(1),
                buyURL: Self.optionalText(productQuery, 2).flatMap(URL.init(string:)),
                notes: Self.optionalText(productQuery, 3),
                lowStockQuantity: productQuery.isNull(4) ? nil : productQuery.double(4),
                lowStockUnit: Self.optionalText(productQuery, 5),
                createdAt: Date(timeIntervalSinceReferenceDate: productQuery.double(6))
            ))
        }
        let batchQuery = try db.prepare("""
            SELECT id, product_id, quantity, unit, expires_on, opened_on, added_at
            FROM batch ORDER BY added_at, rowid
            """)
        while try batchQuery.step() {
            guard let id = UUID(uuidString: batchQuery.text(0)),
                  let productID = UUID(uuidString: batchQuery.text(1)),
                  let index = indexByID[productID] else { continue }
            products[index].batches.append(PantryBatch(
                id: id,
                quantity: batchQuery.isNull(2) ? nil : batchQuery.double(2),
                unit: Self.optionalText(batchQuery, 3),
                expiresOn: Self.optionalText(batchQuery, 4).flatMap(PantryDay.init(string:)),
                openedOn: Self.optionalText(batchQuery, 5).flatMap(PantryDay.init(string:)),
                addedAt: Date(timeIntervalSinceReferenceDate: batchQuery.double(6))
            ))
        }
        return products
    }

    private static func optionalText(_ statement: SQLiteDatabase.Statement, _ column: Int32) -> String? {
        statement.isNull(column) ? nil : statement.text(column)
    }

    // MARK: Writing

    /// Inserts or updates one product and replaces its batches.
    public func save(_ product: PantryProduct) throws {
        try save([product])
    }

    /// Inserts or updates several products in one transaction.
    public func save(_ products: [PantryProduct]) throws {
        guard !products.isEmpty else { return }
        try db.transaction {
            let upsert = try db.prepare("""
                INSERT INTO product (id, name, buy_url, notes, low_quantity, low_unit, created_at)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (id) DO UPDATE SET
                    name = excluded.name, buy_url = excluded.buy_url, notes = excluded.notes,
                    low_quantity = excluded.low_quantity, low_unit = excluded.low_unit
                """)
            let clearBatches = try db.prepare("DELETE FROM batch WHERE product_id = ?")
            let insertBatch = try db.prepare("""
                INSERT INTO batch (id, product_id, quantity, unit, expires_on, opened_on, added_at)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """)
            for product in products {
                let id = product.id.uuidString
                try upsert.run([
                    .text(id), .text(product.name),
                    product.buyURL.map { .text($0.absoluteString) },
                    product.notes.map { .text($0) },
                    product.lowStockQuantity.map { .real($0) },
                    product.lowStockUnit.map { .text($0) },
                    .real(product.createdAt.timeIntervalSinceReferenceDate),
                ])
                try clearBatches.run([.text(id)])
                for batch in product.batches {
                    try insertBatch.run([
                        .text(batch.id.uuidString), .text(id),
                        batch.quantity.map { .real($0) },
                        batch.unit.map { .text($0) },
                        batch.expiresOn.map { .text($0.string) },
                        batch.openedOn.map { .text($0.string) },
                        .real(batch.addedAt.timeIntervalSinceReferenceDate),
                    ])
                }
            }
        }
    }

    /// Deletes a product and its batches.
    public func delete(_ id: PantryProduct.ID) throws {
        try db.transaction {
            try db.prepare("DELETE FROM product WHERE id = ?").run([.text(id.uuidString)])
        }
    }
}
