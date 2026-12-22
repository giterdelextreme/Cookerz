import Foundation

/// Links shared to Cookerz from other apps (iPhone share extension), waiting for the app to
/// import them. Stored as a small JSON file in the App Group container that the extension
/// and the app both reach; file coordination keeps them from writing at the same time.
public struct PendingLinks: Sendable {
    /// App Group shared by the app and its share extension.
    public static let appGroup = "group.alan.cookerz"

    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// The queue in the App Group container; `nil` when the entitlement is missing (e.g. on the Mac).
    public static func shared() -> PendingLinks? {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else { return nil }
        return PendingLinks(fileURL: container.appending(path: "PendingLinks.json"))
    }

    /// Adds `url` at the end of the queue (ignored if it's already waiting).
    public func append(_ url: URL) throws {
        var thrown: (any Error)?
        coordinate(writing: true) { location in
            do {
                var links = Self.read(location)
                guard !links.contains(url) else { return }
                links.append(url)
                try JSONEncoder().encode(links).write(to: location, options: .atomic)
            } catch {
                thrown = error
            }
        }
        if let thrown { throw thrown }
    }

    /// Every waiting link, oldest first; the queue is emptied.
    public func takeAll() -> [URL] {
        var links: [URL] = []
        coordinate(writing: true) { location in
            links = Self.read(location)
            if !links.isEmpty { try? FileManager.default.removeItem(at: location) }
        }
        return links
    }

    /// Whether links are waiting (cheap check before starting an import).
    public var isEmpty: Bool {
        var empty = true
        coordinate(writing: false) { location in empty = Self.read(location).isEmpty }
        return empty
    }

    private func coordinate(writing: Bool, _ body: (URL) -> Void) {
        let coordinator = NSFileCoordinator()
        var error: NSError?
        if writing {
            coordinator.coordinate(writingItemAt: fileURL, options: [], error: &error, byAccessor: body)
        } else {
            coordinator.coordinate(readingItemAt: fileURL, options: [], error: &error, byAccessor: body)
        }
    }

    private static func read(_ location: URL) -> [URL] {
        guard let data = try? Data(contentsOf: location) else { return [] }
        return (try? JSONDecoder().decode([URL].self, from: data)) ?? []
    }
}
