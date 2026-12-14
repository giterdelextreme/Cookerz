import Foundation

/// A folder of small JSON files, one per item: `<directory>/<uuid>.json`.
///
/// Used for grocery lines and pantry products so that two devices editing different items
/// never touch the same file. Keeps this device's manifest (id → modification date last read
/// or written) and the last saved value of each item in memory, so that
/// - saving only writes items that actually changed, and
/// - a refresh stats every file but reads only those whose date differs from the manifest.
///
/// Not thread-safe: owned by an actor (`GroceryStore`, `PantryStore`).
struct ItemFolder<Item: Codable & Sendable & Equatable & Identifiable> where Item.ID == UUID {
    static var fileExtension: String { "json" }

    let directory: URL
    let files: FileAccess
    private(set) var manifest: [UUID: Date] = [:]
    private var saved: [UUID: Item] = [:]

    init(directory: URL, files: FileAccess) throws {
        self.directory = directory
        self.files = files
        try files.createDirectory(directory)
    }

    func url(for id: UUID) -> URL {
        directory.appending(path: "\(id.uuidString).\(Self.fileExtension)", directoryHint: .notDirectory)
    }

    /// Ids of every item file (including ones iCloud hasn't downloaded yet).
    func ids() -> [UUID] {
        files.contents(of: directory).compactMap { name in
            guard name.hasSuffix(".\(Self.fileExtension)") else { return nil }
            return UUID(uuidString: String(name.dropLast(Self.fileExtension.count + 1)))
        }
    }

    // MARK: Reading

    /// Reads every item and resets the manifest. Unreadable files are skipped.
    mutating func loadAll() -> [Item] {
        manifest = [:]
        saved = [:]
        return ids().compactMap { read($0) }
    }

    /// Stats every file and reads only the added or changed ones.
    mutating func changes() -> FolderChanges<Item> {
        var current: [UUID: FileState] = [:]
        for id in ids() {
            current[id] = files.state(of: url(for: id))
        }
        let diff = ManifestDiff.diff(current: current, manifest: manifest)
        for id in diff.removed {
            manifest[id] = nil
            saved[id] = nil
        }
        // A file that can't be decoded yet (e.g. mid-download) is retried on the next refresh.
        let upserted = diff.changed.compactMap { read($0) }
        return FolderChanges(upserted: upserted, removed: diff.removed, pending: diff.pending)
    }

    /// Decodes one item; the file name wins over the id inside the JSON.
    private mutating func read(_ id: UUID) -> Item? {
        let url = url(for: id)
        files.resolveConflicts(at: url)
        guard let data = try? files.read(url),
              let date = try? files.modificationDate(of: url),
              let item = try? Recipe.makeDecoder().decode(Item.self, from: data),
              item.id == id else { return nil }
        manifest[id] = date
        saved[id] = item
        return item
    }

    // MARK: Writing

    /// Writes the items that differ from what this device last saved or read.
    mutating func save(_ items: [Item]) throws {
        let encoder = Recipe.makeEncoder()
        for item in items where saved[item.id] != item {
            let url = url(for: item.id)
            try files.write(try encoder.encode(item), to: url)
            manifest[item.id] = try files.modificationDate(of: url)
            saved[item.id] = item
        }
    }

    mutating func delete(_ id: UUID) throws {
        try files.remove(url(for: id))
        manifest[id] = nil
        saved[id] = nil
    }

    /// Makes the folder match `items`: writes changed ones and deletes the ones this device
    /// knew about that are gone. Items added elsewhere and not read yet are left alone.
    mutating func replaceAll(with items: [Item]) throws {
        try save(items)
        let keep = Set(items.map(\.id))
        for id in saved.keys where !keep.contains(id) {
            try delete(id)
        }
    }
}
