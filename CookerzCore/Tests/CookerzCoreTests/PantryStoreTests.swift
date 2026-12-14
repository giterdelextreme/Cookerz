import Foundation
import Testing
@testable import CookerzCore

@Suite("PantryStore")
struct PantryStoreTests {
    private let temp: TemporaryDirectory
    private var directory: URL { RecipeLibrary.pantryDirectory(root: temp.url) }
    private var legacyURL: URL { RecipeLibrary.legacyPantryURL(root: temp.url) }

    init() throws {
        temp = try TemporaryDirectory()
    }

    private func makeStore() throws -> PantryStore {
        try PantryStore(directory: directory, legacyDatabaseURL: legacyURL)
    }

    private func sample() -> PantryProduct {
        PantryProduct(
            name: "Basmati rice", buyURL: URL(string: "https://example.com/rice?id=1"), notes: "Big bag",
            lowStockQuantity: 500, lowStockUnit: "g",
            batches: [
                PantryBatch(quantity: 1, unit: "kg", expiresOn: PantryDay(string: "2027-05-01"),
                            openedOn: PantryDay(string: "2026-12-01"), addedAt: Date(timeIntervalSinceReferenceDate: 100)),
                PantryBatch(addedAt: Date(timeIntervalSinceReferenceDate: 200)),
            ],
            createdAt: Date(timeIntervalSinceReferenceDate: 50)
        )
    }

    @Test func roundTripsEveryFieldOneFilePerProduct() async throws {
        let store = try makeStore()
        let product = sample()
        let bare = PantryProduct(name: "salt", createdAt: Date(timeIntervalSinceReferenceDate: 60))
        try await store.save([bare, product])
        #expect(try await makeStore().loadAll() == [product, bare])
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))
        #expect(Set(files) == ["\(product.id.uuidString).json", "\(bare.id.uuidString).json"])
    }

    @Test func savingReplacesBatchesAndDeleteRemovesFile() async throws {
        let store = try makeStore()
        var product = sample()
        try await store.save(product)
        product.name = "Rice"
        product.notes = nil
        product.batches.removeFirst()
        try await store.save(product)
        #expect(try await makeStore().loadAll() == [product])

        try await store.delete(product.id)
        #expect(try await makeStore().loadAll().isEmpty)
    }

    @Test func unchangedProductsAreNotRewritten() async throws {
        let store = try makeStore()
        let rice = sample()
        let salt = PantryProduct(name: "salt", createdAt: Date(timeIntervalSinceReferenceDate: 60))
        try await store.save([rice, salt])
        let url = directory.appending(path: "\(salt.id.uuidString).json")
        let before = try FileAccess(coordinated: false).modificationDate(of: url)
        try await Task.sleep(for: .milliseconds(20))
        var edited = rice
        edited.notes = "Small bag"
        try await store.save([edited, salt])
        #expect(try FileAccess(coordinated: false).modificationDate(of: url) == before)
    }

    @Test func changesReportOnlyOtherDevicesEdits() async throws {
        let store = try makeStore()
        let rice = sample()
        let salt = PantryProduct(name: "salt", createdAt: Date(timeIntervalSinceReferenceDate: 60))
        try await store.save([rice, salt])
        // Own writes are already in the manifest.
        #expect(try await store.changes().isEmpty)

        // "Another device": a second store on the same folder.
        let other = try makeStore()
        _ = try await other.loadAll()
        try await Task.sleep(for: .milliseconds(20))
        var edited = rice
        edited.notes = "Opened"
        let flour = PantryProduct(name: "flour", createdAt: Date(timeIntervalSinceReferenceDate: 70))
        try await other.save([edited, flour])
        try await other.delete(salt.id)

        let changes = await store.changes()
        #expect(Set(changes.upserted) == [edited, flour])
        #expect(changes.removed == [salt.id])
        #expect(await store.changes().isEmpty)

        var pantry = Pantry(products: [rice, salt])
        pantry.apply(changes)
        #expect(Set(pantry.products) == [edited, flour])
    }

    @Test func migratesTheOldDatabaseOnce() async throws {
        let product = sample()
        do {
            let db = try SQLiteDatabase(url: legacyURL)
            try db.execute("""
                CREATE TABLE product (id TEXT PRIMARY KEY, name TEXT NOT NULL, buy_url TEXT, notes TEXT,
                    low_quantity REAL, low_unit TEXT, created_at REAL NOT NULL);
                CREATE TABLE batch (id TEXT PRIMARY KEY, product_id TEXT NOT NULL, quantity REAL, unit TEXT,
                    expires_on TEXT, opened_on TEXT, added_at REAL NOT NULL);
                PRAGMA user_version = 1;
                """)
            try db.prepare("INSERT INTO product VALUES (?, ?, ?, ?, ?, ?, ?)").run([
                .text(product.id.uuidString), .text(product.name), .text("https://example.com/rice?id=1"),
                .text("Big bag"), .real(500), .text("g"), .real(50),
            ])
            for batch in product.batches {
                try db.prepare("INSERT INTO batch VALUES (?, ?, ?, ?, ?, ?, ?)").run([
                    .text(batch.id.uuidString), .text(product.id.uuidString),
                    batch.quantity.map { .real($0) }, batch.unit.map { .text($0) },
                    batch.expiresOn.map { .text($0.string) }, batch.openedOn.map { .text($0.string) },
                    .real(batch.addedAt.timeIntervalSinceReferenceDate),
                ])
            }
        }
        #expect(try await makeStore().loadAll() == [product])
        let path = legacyURL.path(percentEncoded: false)
        #expect(!FileManager.default.fileExists(atPath: path))
        #expect(FileManager.default.fileExists(atPath: path + ".migrated"))
        #expect(try await makeStore().loadAll() == [product])
    }

    @Test func corruptOldDatabaseIsReportedNotDeleted() async throws {
        let garbage = Data(repeating: 0x42, count: 4096)
        try garbage.write(to: legacyURL)
        await #expect(throws: (any Error).self) { try await makeStore().loadAll() }
        #expect(try Data(contentsOf: legacyURL) == garbage)
    }
}
