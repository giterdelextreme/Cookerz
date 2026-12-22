import Foundation

/// Copies one data root into another when switching storage (local ⇄ iCloud folder).
///
/// Every recipe, grocery line and pantry product of `source` (and the list arrangement) is copied when it's missing from
/// `destination` or older there (by file modification date). Nothing is ever deleted from
/// either side, so the source stays a complete backup.
public enum LibraryMerge {
    public struct Summary: Sendable, Equatable {
        public var recipes = 0
        public var groceries = 0
        public var pantry = 0

        public var total: Int { recipes + groceries + pantry }
    }

    /// Blocking file work: call it off the main actor.
    public static func merge(from source: URL, into destination: URL) throws -> Summary {
        let from = FileAccess(root: source)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let to = FileAccess(root: destination)
        var summary = Summary()
        summary.recipes = try mergeRecipes(
            from: source.appending(path: "Recipes", directoryHint: .isDirectory),
            into: destination.appending(path: "Recipes", directoryHint: .isDirectory),
            from, to
        )
        summary.groceries = try mergeItems(
            from: RecipeLibrary.groceriesDirectory(root: source),
            into: RecipeLibrary.groceriesDirectory(root: destination),
            from, to
        )
        summary.pantry = try mergeItems(
            from: RecipeLibrary.pantryDirectory(root: source),
            into: RecipeLibrary.pantryDirectory(root: destination),
            from, to
        )
        // The list arrangement (pins, custom order): the newer file wins.
        let order = source.appending(path: RecipeOrderStore.fileName, directoryHint: .notDirectory)
        let destinationOrder = destination.appending(path: RecipeOrderStore.fileName, directoryHint: .notDirectory)
        if shouldCopy(order, over: destinationOrder, from, to) {
            try to.write(from.read(order), to: destinationOrder)
        }
        return summary
    }

    private static func mergeRecipes(from source: URL, into destination: URL, _ from: FileAccess, _ to: FileAccess) throws -> Int {
        var copied = 0
        for name in from.contents(of: source) where UUID(uuidString: name) != nil {
            let sourceFolder = source.appending(path: name, directoryHint: .isDirectory)
            let destinationFolder = destination.appending(path: name, directoryHint: .isDirectory)
            let recipeFile = RecipeStore.recipeFileName
            guard shouldCopy(sourceFolder.appending(path: recipeFile), over: destinationFolder.appending(path: recipeFile), from, to) else {
                continue
            }
            try to.createDirectory(destinationFolder)
            let present = Set(from.contents(of: sourceFolder))
            // Images first, then the JSON, so a recipe never appears without its images.
            for image in [RecipeStore.thumbnailFileName, RecipeStore.photoFileName] {
                let target = destinationFolder.appending(path: image, directoryHint: .notDirectory)
                if present.contains(image) {
                    try to.write(from.read(sourceFolder.appending(path: image, directoryHint: .notDirectory)), to: target)
                } else {
                    try to.remove(target)
                }
            }
            try to.write(from.read(sourceFolder.appending(path: recipeFile)), to: destinationFolder.appending(path: recipeFile))
            copied += 1
        }
        return copied
    }

    private static func mergeItems(from source: URL, into destination: URL, _ from: FileAccess, _ to: FileAccess) throws -> Int {
        var copied = 0
        try to.createDirectory(destination)
        for name in from.contents(of: source) where name.hasSuffix(".json") {
            let sourceFile = source.appending(path: name, directoryHint: .notDirectory)
            let destinationFile = destination.appending(path: name, directoryHint: .notDirectory)
            guard shouldCopy(sourceFile, over: destinationFile, from, to) else { continue }
            try to.write(from.read(sourceFile), to: destinationFile)
            copied += 1
        }
        return copied
    }

    /// Missing at the destination, or newer at the source. A source file still in the cloud
    /// (date unknown) only fills gaps; reading it downloads it.
    private static func shouldCopy(_ source: URL, over destination: URL, _ from: FileAccess, _ to: FileAccess) -> Bool {
        let target = to.state(of: destination)
        switch (from.state(of: source), target) {
        case (.missing, _):
            return false
        case (_, .missing):
            return true
        case let (.present(sourceDate), .present(destinationDate)):
            return sourceDate > destinationDate
        default:
            return false
        }
    }
}
