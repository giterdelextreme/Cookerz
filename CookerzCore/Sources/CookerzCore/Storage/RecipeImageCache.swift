import Foundation

/// Copies of the recipe images kept on this device, so the list and the detail screen never
/// read them from the iCloud folder again (iCloud may also evict its local copies to save space).
///
/// Only used when the data lives in a picked folder; local data is already on the device.
/// ```
/// <local root>/ImageCache/<uuid>/thumb.heic, photo.heic   (excluded from backups, safe to delete)
/// ```
/// `RecipeLibrary` keeps it in step: saving or deleting a recipe updates or drops its copies,
/// and a sync drops the copies of recipes changed elsewhere *before* re-indexing them, so a stale
/// copy can never outlive an interrupted sync.
///
/// Hits are plain local file checks on the concurrent pool. Misses (copying from the folder) and
/// removals are serialized on the actor, so a copy and a removal for the same recipe can't
/// interleave, and slow coordinated iCloud reads never occupy more than one thread.
public actor RecipeImageCache {
    public enum Kind: Sendable, CaseIterable {
        case thumbnail
        case photo

        var fileName: String {
            switch self {
            case .thumbnail: RecipeStore.thumbnailFileName
            case .photo: RecipeStore.photoFileName
            }
        }
    }

    public nonisolated let directory: URL
    /// Where the originals are (the picked folder).
    private nonisolated let originals: RecipeStore
    /// Reads the originals (coordinated in iCloud).
    private nonisolated let source: FileAccess

    public init(directory: URL, store: RecipeStore) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Rebuildable from the folder: keep it out of the device backup.
        var excluded = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
        self.directory = directory
        originals = store
        source = FileAccess(root: store.directory)
    }

    /// The cached copy's location (whether or not it exists).
    public nonisolated func cachedURL(for id: UUID, _ kind: Kind) -> URL {
        directory
            .appending(path: id.uuidString, directoryHint: .isDirectory)
            .appending(path: kind.fileName, directoryHint: .notDirectory)
    }

    /// A local file with the image, copied from the folder the first time.
    ///
    /// Returns the original (uncached) while iCloud is still updating it, so an old version is
    /// shown but never kept, and `nil` when the recipe has no such image or it isn't downloaded
    /// yet (the download has been requested; a later call picks it up).
    @concurrent
    public nonisolated func imageURL(for id: UUID, _ kind: Kind) async -> URL? {
        let cached = cachedURL(for: id, kind)
        if Self.exists(cached) { return cached }
        return await copyFromFolder(id, kind)
    }

    /// Stores freshly saved images, so they never have to be read back from the folder.
    public func store(_ images: RecipeImages, for id: UUID) throws {
        let folder = directory.appending(path: id.uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try images.thumbnail.write(to: cachedURL(for: id, .thumbnail), options: .atomic)
        try images.photo.write(to: cachedURL(for: id, .photo), options: .atomic)
    }

    /// Drops the copies of these recipes (changed or deleted in the folder).
    public func remove(_ ids: [UUID]) {
        for id in ids {
            try? FileManager.default.removeItem(at: directory.appending(path: id.uuidString, directoryHint: .isDirectory))
        }
    }

    /// Drops every copy (switching folders, rebuilding the index).
    public func removeAll() {
        let fileManager = FileManager.default
        let entries = (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for entry in entries {
            try? fileManager.removeItem(at: entry)
        }
    }

    // MARK: Helpers

    private func copyFromFolder(_ id: UUID, _ kind: Kind) -> URL? {
        let cached = cachedURL(for: id, kind)
        // Copied by an earlier call while this one waited.
        if Self.exists(cached) { return cached }
        let original = originals.folderURL(for: id).appending(path: kind.fileName, directoryHint: .notDirectory)
        // Also asks iCloud to download it when it's missing or out of date.
        guard case .present = source.state(of: original) else { return nil }
        guard source.isDownloaded(original) else { return original }
        do {
            let data = try source.read(original)
            try FileManager.default.createDirectory(at: cached.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: cached, options: .atomic)
            return cached
        } catch {
            return nil
        }
    }

    private static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }
}
