import Foundation

/// Lightweight list row: everything the recipe list needs, without loading `recipe.json`.
public struct RecipeSummary: Sendable, Hashable, Identifiable {
    public var id: UUID
    public var title: String
    public var totalMinutes: Int?
    public var updatedAt: Date

    public init(id: UUID, title: String, totalMinutes: Int?, updatedAt: Date) {
        self.id = id
        self.title = title
        self.totalMinutes = totalMinutes
        self.updatedAt = updatedAt
    }
}

/// Structured search filters. Tags match case-insensitively, and a recipe must carry
/// **all** selected tags (each tag narrows the results).
public struct SearchFilters: Sendable, Hashable {
    public var tags: Set<String>

    public init(tags: Set<String> = []) {
        self.tags = tags
    }

    public var isEmpty: Bool { tags.isEmpty }
}

/// Local, rebuildable full-text index (SQLite FTS5) over the recipe folders.
///
/// It is a cache: it is never synced, and deleting `index.sqlite` is always safe.
public actor SearchIndex {
    /// Bump when the schema changes; a mismatching file is dropped and rebuilt.
    static let schemaVersion = 1

    /// bm25 column weights: title, summary, ingredients, tags, steps.
    private static let rankExpression = "bm25(recipe_fts, 10.0, 3.0, 5.0, 4.0, 1.0)"

    public nonisolated let fileURL: URL
    private var db: SQLiteDatabase

    /// Opens (or creates) the index. A corrupt or outdated file is deleted and recreated empty,
    /// check `isEmpty` / `fingerprint()` afterwards to decide whether to rebuild.
    public init(fileURL: URL) throws {
        self.fileURL = fileURL
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        do {
            db = try Self.open(fileURL)
        } catch {
            Self.deleteFiles(at: fileURL)
            db = try Self.open(fileURL)
        }
    }

    private static func open(_ url: URL) throws -> SQLiteDatabase {
        let db = try SQLiteDatabase(url: url)
        try db.execute("PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;")

        let versionQuery = try db.prepare("PRAGMA user_version")
        let version = try versionQuery.step() ? Int(versionQuery.int(0)) : 0
        if version != schemaVersion {
            try db.execute("""
                DROP TABLE IF EXISTS recipe;
                DROP TABLE IF EXISTS recipe_tag;
                DROP TABLE IF EXISTS recipe_fts;
                CREATE TABLE recipe (
                    rowid INTEGER PRIMARY KEY,
                    id TEXT NOT NULL UNIQUE,
                    title TEXT NOT NULL,
                    total_minutes INTEGER,
                    updated_at REAL NOT NULL, -- seconds since 2001 (Date's native
                    mtime REAL NOT NULL       -- representation, so round trips are exact)
                );
                CREATE TABLE recipe_tag (
                    tag TEXT NOT NULL COLLATE NOCASE,
                    recipe_rowid INTEGER NOT NULL,
                    PRIMARY KEY (tag, recipe_rowid)
                ) WITHOUT ROWID;
                CREATE INDEX recipe_tag_by_recipe ON recipe_tag (recipe_rowid);
                CREATE VIRTUAL TABLE recipe_fts USING fts5 (
                    title, summary, ingredients, tags, steps,
                    tokenize = 'unicode61 remove_diacritics 2'
                );
                PRAGMA user_version = \(schemaVersion);
                """)
        }
        // Sanity check that catches files that open but are not a valid database.
        _ = try db.prepare("SELECT count(*) FROM recipe").step()
        return db
    }

    private static func deleteFiles(at url: URL) {
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: url.path(percentEncoded: false) + suffix)
        }
    }

    // MARK: Writing

    /// Inserts or replaces one recipe. `modificationDate` is its `recipe.json` mtime (for staleness checks).
    public func index(_ recipe: Recipe, modificationDate: Date) throws {
        try db.transaction {
            try removeRow(recipe.id)
            try insert(recipe, modificationDate: modificationDate, statements: try Inserts(db))
        }
    }

    public func remove(_ id: UUID) throws {
        try db.transaction { try removeRow(id) }
    }

    /// Re-indexes changed recipes and drops removed ones in a single transaction.
    public func update(upserting recipes: [StoredRecipe], removing ids: [UUID]) throws {
        guard !recipes.isEmpty || !ids.isEmpty else { return }
        try db.transaction {
            for id in ids { try removeRow(id) }
            let statements = try Inserts(db)
            for stored in recipes {
                try removeRow(stored.recipe.id)
                try insert(stored.recipe, modificationDate: stored.modificationDate, statements: statements)
            }
        }
    }

    /// Replaces the whole index with `recipes` in a single transaction.
    public func rebuild(from recipes: [StoredRecipe]) throws {
        try db.transaction {
            try db.execute("DELETE FROM recipe; DELETE FROM recipe_tag; DELETE FROM recipe_fts;")
            let statements = try Inserts(db)
            for stored in recipes {
                try insert(stored.recipe, modificationDate: stored.modificationDate, statements: statements)
            }
        }
        try db.execute("INSERT INTO recipe_fts(recipe_fts) VALUES('optimize')")
    }

    /// Prepared statements reused across a batch of inserts.
    private struct Inserts {
        let recipe: SQLiteDatabase.Statement
        let fts: SQLiteDatabase.Statement
        let tag: SQLiteDatabase.Statement

        init(_ db: SQLiteDatabase) throws {
            recipe = try db.prepare(
                "INSERT INTO recipe (id, title, total_minutes, updated_at, mtime) VALUES (?, ?, ?, ?, ?)"
            )
            fts = try db.prepare(
                "INSERT INTO recipe_fts (rowid, title, summary, ingredients, tags, steps) VALUES (?, ?, ?, ?, ?, ?)"
            )
            tag = try db.prepare("INSERT OR IGNORE INTO recipe_tag (tag, recipe_rowid) VALUES (?, ?)")
        }
    }

    private func insert(_ recipe: Recipe, modificationDate: Date, statements: Inserts) throws {
        try statements.recipe.run([
            .text(recipe.id.uuidString),
            .text(recipe.title),
            .int(recipe.totalMinutes),
            .real(recipe.updatedAt.timeIntervalSinceReferenceDate),
            .real(modificationDate.timeIntervalSinceReferenceDate),
        ])
        let rowid = db.lastInsertRowID

        let ingredients = recipe.ingredients
            .map { [$0.name, $0.note ?? ""].joined(separator: " ") }
            .joined(separator: "\n")
        try statements.fts.run([
            .integer(rowid),
            .text(recipe.title),
            .text(recipe.summary),
            .text(ingredients),
            .text(recipe.tags.joined(separator: " ")),
            .text(recipe.steps.map(IngredientMentions.plainText).joined(separator: "\n")),
        ])

        for tag in recipe.tags {
            let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            try statements.tag.run([.text(trimmed), .integer(rowid)])
        }
    }

    private func removeRow(_ id: UUID) throws {
        let lookup = try db.prepare("SELECT rowid FROM recipe WHERE id = ?").bind([.text(id.uuidString)])
        guard try lookup.step() else { return }
        let rowid = SQLiteValue.integer(lookup.int(0))
        try db.prepare("DELETE FROM recipe_fts WHERE rowid = ?").run([rowid])
        try db.prepare("DELETE FROM recipe_tag WHERE recipe_rowid = ?").run([rowid])
        try db.prepare("DELETE FROM recipe WHERE rowid = ?").run([rowid])
    }

    // MARK: Reading

    /// Ranked full-text search with prefix matching on every word ("tom pas" finds "Tomato pasta").
    /// An empty query lists all recipes alphabetically. Filters apply in both cases.
    public func search(_ query: String, filters: SearchFilters = SearchFilters(), limit: Int? = nil) throws -> [RecipeSummary] {
        let match = Self.matchExpression(for: query)
        var sql: String
        var values: [SQLiteValue?] = []

        if let match {
            sql = """
                SELECT r.id, r.title, r.total_minutes, r.updated_at
                FROM recipe_fts JOIN recipe r ON r.rowid = recipe_fts.rowid
                WHERE recipe_fts MATCH ?
                """
            values.append(.text(match))
        } else {
            sql = "SELECT r.id, r.title, r.total_minutes, r.updated_at FROM recipe r WHERE 1"
        }

        let tags = filters.tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !tags.isEmpty {
            // Count distinct case-insensitive matches so "Quick" and "quick" count once.
            let placeholders = Array(repeating: "?", count: tags.count).joined(separator: ", ")
            sql += """
                 AND r.rowid IN (
                    SELECT recipe_rowid FROM recipe_tag WHERE tag IN (\(placeholders))
                    GROUP BY recipe_rowid HAVING count(*) = ?
                )
                """
            values += tags.map { .text($0) }
            let distinct = Set(tags.map { $0.lowercased() }).count
            values.append(.integer(Int64(distinct)))
        }

        sql += match == nil
            ? " ORDER BY r.title COLLATE NOCASE, r.id"
            : " ORDER BY \(Self.rankExpression), r.title COLLATE NOCASE"
        if let limit {
            sql += " LIMIT ?"
            values.append(.integer(Int64(limit)))
        }

        let statement = try db.prepare(sql).bind(values)
        var results: [RecipeSummary] = []
        while try statement.step() {
            guard let id = UUID(uuidString: statement.text(0)) else { continue }
            results.append(RecipeSummary(
                id: id,
                title: statement.text(1),
                totalMinutes: statement.isNull(2) ? nil : Int(statement.int(2)),
                updatedAt: Date(timeIntervalSinceReferenceDate: statement.double(3))
            ))
        }
        return results
    }

    /// All tags in use, alphabetically, case-insensitively de-duplicated.
    public func allTags() throws -> [String] {
        let statement = try db.prepare("SELECT tag FROM recipe_tag GROUP BY tag ORDER BY tag")
        var tags: [String] = []
        while try statement.step() { tags.append(statement.text(0)) }
        return tags
    }

    /// Same shape as `RecipeStore.fingerprint()`; a mismatch means the index is stale.
    public func fingerprint() throws -> StoreFingerprint {
        let statement = try db.prepare("SELECT count(*), max(mtime) FROM recipe")
        guard try statement.step() else { return StoreFingerprint(count: 0, latestModification: nil) }
        return StoreFingerprint(
            count: Int(statement.int(0)),
            latestModification: statement.isNull(1) ? nil : Date(timeIntervalSinceReferenceDate: statement.double(1))
        )
    }

    /// Each indexed recipe's `recipe.json` modification date when it was indexed: this
    /// device's manifest for recipes (refreshes compare it with the files' current dates).
    public func modificationDates() throws -> [UUID: Date] {
        let statement = try db.prepare("SELECT id, mtime FROM recipe")
        var dates: [UUID: Date] = [:]
        while try statement.step() {
            guard let id = UUID(uuidString: statement.text(0)) else { continue }
            dates[id] = Date(timeIntervalSinceReferenceDate: statement.double(1))
        }
        return dates
    }

    /// Turns user input into an FTS5 expression: every word becomes a quoted prefix term,
    /// all terms must match. Splitting mirrors the unicode61 tokenizer (letters and digits only),
    /// so user punctuation can never produce FTS syntax errors.
    static func matchExpression(for query: String) -> String? {
        let words = query
            .split { !($0.isLetter || $0.isNumber) }
            .map { "\"\($0)\"*" }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }
}
