import Foundation
import Testing
@testable import CookerzCore

@Suite("PantryStore")
struct PantryStoreTests {
    private let directory: TemporaryDirectory
    private var url: URL { directory.appending("Pantry.sqlite") }

    init() throws {
        directory = try TemporaryDirectory()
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

    @Test func roundTripsEveryField() async throws {
        let store = try PantryStore(fileURL: url)
        let product = sample()
        let bare = PantryProduct(name: "salt", createdAt: Date(timeIntervalSinceReferenceDate: 60))
        try await store.save([product, bare])
        let loaded = try await store.loadAll()
        #expect(loaded == [product, bare])
    }

    @Test func savingReplacesBatches() async throws {
        let store = try PantryStore(fileURL: url)
        var product = sample()
        try await store.save(product)
        product.name = "Rice"
        product.notes = nil
        product.batches.removeFirst()
        try await store.save(product)
        #expect(try await store.loadAll() == [product])
    }

    @Test func deleteRemovesBatchesToo() async throws {
        let store = try PantryStore(fileURL: url)
        let product = sample()
        try await store.save(product)
        try await store.delete(product.id)
        #expect(try await store.loadAll().isEmpty)
        // Re-saving under the same id would clash with orphaned batch ids if the cascade failed.
        try await store.save(product)
        #expect(try await store.loadAll() == [product])
    }

    @Test func persistsAcrossReopen() async throws {
        let product = sample()
        do {
            let store = try PantryStore(fileURL: url)
            try await store.save(product)
        }
        let reopened = try PantryStore(fileURL: url)
        #expect(try await reopened.loadAll() == [product])
    }

    @Test func refusesANewerSchemaWithoutTouchingIt() throws {
        do {
            let db = try SQLiteDatabase(url: url)
            try db.execute("CREATE TABLE future (x); PRAGMA user_version = 99;")
        }
        #expect(throws: SQLiteError.self) { try PantryStore(fileURL: url) }
        let db = try SQLiteDatabase(url: url)
        #expect(try db.prepare("SELECT count(*) FROM future").step())
    }

    @Test func corruptFileIsReportedNotDeleted() throws {
        let garbage = Data(repeating: 0x42, count: 4096)
        try garbage.write(to: url)
        #expect(throws: (any Error).self) { try PantryStore(fileURL: url) }
        #expect(try Data(contentsOf: url) == garbage)
    }
}
