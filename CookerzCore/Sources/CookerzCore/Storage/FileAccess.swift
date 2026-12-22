import Foundation

/// What a refresh knows about one file without reading it.
enum FileState: Sendable, Equatable {
    case missing
    /// Known to iCloud but not on this device yet (a `.name.icloud` placeholder). A download
    /// has been requested; the item is left alone until it arrives.
    case pending
    case present(modificationDate: Date)
}

/// File I/O shared by every store.
///
/// When the data lives in iCloud Drive, every read, write and delete goes through
/// `NSFileCoordinator`: iCloud then downloads cloud-only files before they're read and
/// never uploads a half-written one. Local folders skip coordination (it costs an IPC per file).
struct FileAccess: Sendable {
    let isCoordinated: Bool

    /// Coordinates when `root` is in iCloud Drive, or anywhere outside the app's own container
    /// (a folder the user picked may belong to another file provider).
    init(root: URL) {
        let values = try? root.resourceValues(forKeys: [.isUbiquitousItemKey])
        let home = URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory).standardizedFileURL.path(percentEncoded: false)
        let insideContainer = root.standardizedFileURL.path(percentEncoded: false).hasPrefix(home)
        isCoordinated = values?.isUbiquitousItem == true || !insideContainer
    }

    init(coordinated: Bool) {
        isCoordinated = coordinated
    }

    // MARK: Reading

    func read(_ url: URL) throws -> Data {
        guard isCoordinated else { return try Data(contentsOf: url) }
        return try coordinate(reading: url) { try Data(contentsOf: $0) }
    }

    /// Cheap check used by refreshes: one `stat`, never reads contents. Asks iCloud to download
    /// files that aren't up to date, so the next refresh can pick them up.
    func state(of url: URL) -> FileState {
        let keys: Set<URLResourceKey> = isCoordinated
            ? [.contentModificationDateKey, .ubiquitousItemDownloadingStatusKey]
            : [.contentModificationDateKey]
        if let values = try? url.resourceValues(forKeys: keys), let date = values.contentModificationDate {
            if isCoordinated, let status = values.ubiquitousItemDownloadingStatus, status != .current {
                requestDownload(url)
            }
            return .present(modificationDate: date)
        }
        if isCoordinated, FileManager.default.fileExists(atPath: Self.placeholderURL(for: url).path(percentEncoded: false)) {
            requestDownload(url)
            return .pending
        }
        return .missing
    }

    /// Whether this device has the latest version of a present file. Always true outside iCloud
    /// (local folders, or file providers that don't report a download status).
    func isDownloaded(_ url: URL) -> Bool {
        guard isCoordinated,
              let status = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
        else { return true }
        return status == .current
    }

    /// Modification date after a write (throws if the file is missing).
    func modificationDate(of url: URL) throws -> Date {
        guard let date = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else {
            throw CocoaError(.fileReadUnknown)
        }
        return date
    }

    /// Names in `directory`, with iCloud placeholders (`.name.icloud`) mapped back to `name`.
    func contents(of directory: URL) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))) ?? []
        var result: Set<String> = []
        for name in names {
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                result.insert(String(name.dropFirst().dropLast(".icloud".count)))
            } else if !name.hasPrefix(".") {
                result.insert(name)
            }
        }
        return result.sorted()
    }

    // MARK: Writing

    /// Atomic write.
    func write(_ data: Data, to url: URL) throws {
        guard isCoordinated else { return try data.write(to: url, options: .atomic) }
        try coordinate(writing: url, options: .forReplacing) { try data.write(to: $0, options: .atomic) }
    }

    /// Removes a file or folder; a missing one is not an error.
    func remove(_ url: URL) throws {
        let delete = { (url: URL) throws in
            do {
                try FileManager.default.removeItem(at: url)
            } catch CocoaError.fileNoSuchFile {
                // Already gone.
            }
        }
        guard isCoordinated else { return try delete(url) }
        try coordinate(writing: url, options: .forDeleting, delete)
    }

    func createDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// Keeps the current version of a file and drops the versions iCloud flagged as conflicting.
    /// Each item has its own file, so last-writer-wins only ever affects that one item.
    func resolveConflicts(at url: URL) {
        guard isCoordinated,
              let conflicts = NSFileVersion.unresolvedConflictVersionsOfItem(at: url), !conflicts.isEmpty else { return }
        for version in conflicts { version.isResolved = true }
        try? NSFileVersion.removeOtherVersionsOfItem(at: url)
    }

    // MARK: Helpers

    static func placeholderURL(for url: URL) -> URL {
        url.deletingLastPathComponent()
            .appending(path: ".\(url.lastPathComponent).icloud", directoryHint: .notDirectory)
    }

    private func requestDownload(_ url: URL) {
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
    }

    private func coordinate<T>(reading url: URL, _ body: (URL) throws -> T) throws -> T {
        var coordinationError: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { url in
            result = Result { try body(url) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }

    private func coordinate(writing url: URL, options: NSFileCoordinator.WritingOptions, _ body: (URL) throws -> Void) throws {
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: url, options: options, error: &coordinationError) { url in
            result = Result { try body(url) }
        }
        if let coordinationError { throw coordinationError }
        try result?.get()
    }
}

/// Added, changed and removed items found by a refresh.
public struct FolderChanges<Item: Sendable>: Sendable {
    public var upserted: [Item]
    public var removed: [UUID]
    /// Items iCloud hasn't downloaded yet; they show up on a later refresh.
    public var pending: Int

    public init(upserted: [Item] = [], removed: [UUID] = [], pending: Int = 0) {
        self.upserted = upserted
        self.removed = removed
        self.pending = pending
    }

    public var isEmpty: Bool { upserted.isEmpty && removed.isEmpty }
}

/// Compares what's on disk with this device's manifest (id → modification date last seen).
enum ManifestDiff {
    struct Result: Equatable {
        var changed: [UUID]
        var removed: [UUID]
        var pending: Int
    }

    /// - Parameters:
    ///   - current: every item on disk. Pending items count as present (not removed) but
    ///     aren't reported as changed until they're downloaded.
    ///   - manifest: what this device last read or wrote.
    static func diff(current: [UUID: FileState], manifest: [UUID: Date]) -> Result {
        var changed: [UUID] = []
        var pending = 0
        for (id, state) in current {
            switch state {
            case .present(let date) where manifest[id] != date:
                changed.append(id)
            case .pending:
                pending += 1
            default:
                break
            }
        }
        let removed = manifest.keys.filter { id in
            switch current[id] {
            case nil, .missing?: return true
            default: return false
            }
        }
        return Result(changed: changed.sorted(by: Self.order), removed: removed.sorted(by: Self.order), pending: pending)
    }

    private static func order(_ a: UUID, _ b: UUID) -> Bool { a.uuidString < b.uuidString }
}
