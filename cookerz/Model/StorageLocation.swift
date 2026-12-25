import Foundation

/// Where this device keeps its recipes, groceries and pantry: the local Application Support
/// folder, or a folder the user picked in iCloud Drive (possibly shared with other people).
///
/// The choice is per device (`UserDefaults`, never synced); the picked folder is remembered
/// as a bookmark, which keeps working if the folder is renamed or moved.
nonisolated enum StorageLocation {
    private static let bookmarkKey = "storageFolderBookmark"

    #if os(macOS)
    private static let creationOptions: URL.BookmarkCreationOptions = [.withSecurityScope]
    private static let resolutionOptions: URL.BookmarkResolutionOptions = [.withSecurityScope]
    #else
    private static let creationOptions: URL.BookmarkCreationOptions = [.minimalBookmark]
    private static let resolutionOptions: URL.BookmarkResolutionOptions = []
    #endif

    /// Whether a folder has been picked (even if it can't be opened right now).
    static var hasFolder: Bool {
        UserDefaults.standard.data(forKey: bookmarkKey) != nil
    }

    /// Remembers `url`, a folder returned by the folder picker, for the next launches.
    /// The caller must already be accessing it (`startAccessingSecurityScopedResource()`).
    static func remember(_ url: URL) throws {
        let bookmark = try bookmarkData(for: url)
        UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
    }

    /// The picked folder, with access started for the rest of the app's life, or `nil` in local mode.
    /// Throws when a folder was picked but can't be reached (unshared, iCloud signed out…).
    static func resolveFolder() throws -> URL? {
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var isStale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: resolutionOptions, bookmarkDataIsStale: &isStale)
        guard url.startAccessingSecurityScopedResource() else {
            throw CocoaError(.fileReadNoPermission, userInfo: [NSURLErrorKey: url])
        }
        if isStale, let fresh = try? bookmarkData(for: url) {
            UserDefaults.standard.set(fresh, forKey: bookmarkKey)
        }
        return url
    }

    private static func bookmarkData(for url: URL) throws -> Data {
        try url.bookmarkData(options: creationOptions, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// Back to local storage. `url` is the folder in use, if any (its access is released).
    static func forget(_ url: URL?) {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        url?.stopAccessingSecurityScopedResource()
    }
}
