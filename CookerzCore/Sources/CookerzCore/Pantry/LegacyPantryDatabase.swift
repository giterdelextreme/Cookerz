import Foundation

/// Read-only access to the pantry's former storage, `Pantry.sqlite` (schema version 1).
/// Used once, to migrate to one JSON file per product (see `PantryStore`).
struct LegacyPantryDatabase {
    private let db: SQLiteDatabase

    init(fileURL: URL) throws {
        db = try SQLiteDatabase(url: fileURL)
        let query = try db.prepare("PRAGMA user_version")
        let version = try query.step() ? Int(query.int(0)) : 0
        guard version == 1 else {
            throw SQLiteError(code: 0, message: "The pantry database has an unknown format (version \(version)).")
        }
    }

    // MARK: Reading

    /// Every product with its batches, products by name, batches in the order added.
    func loadAll() throws -> [PantryProduct] {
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
}
