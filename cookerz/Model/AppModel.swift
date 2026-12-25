import CookerzCore
import Foundation
import Observation
import os

/// App-wide state. Holds only lightweight list rows; full recipes are loaded on demand,
/// and all storage work runs on the CookerzCore actors (off the main actor).
///
/// The behaviour lives in extensions by feature (`AppModel+Launch`, `+Sync`, `+Recipes`,
/// `+Cooking`, `+Groceries`, `+Pantry`). They live in other files, so the state below can't be
/// `private(set)`. Apart from the properties views bind to (`query`, `selectedTags`, `errorMessage`
/// and the shared-link state), views only read it and change it through the model's methods.
@Observable
final class AppModel {
    /// Rows for the current query and filters.
    var rows: [RecipeSummary] = []
    /// Every tag in use, for the filter sheet.
    var availableTags: [String] = []
    var query = ""
    var selectedTags: Set<String> = []
    var hasStarted = false
    /// User-facing error, shown as an alert.
    var errorMessage: String?

    @ObservationIgnored var library: RecipeLibrary?
    @ObservationIgnored let thumbnails = ThumbnailCache()
    /// Recipes already read from disk, so opening one doesn't wait on iCloud.
    @ObservationIgnored let recipes = RecipeCache()
    /// Recipes on screen, waiting to be read into `recipes` (newest last).
    @ObservationIgnored var prefetchWanted: [UUID] = []
    @ObservationIgnored var prefetchTask: Task<Void, Never>?
    /// Cooking timers started from recipe steps, shown app-wide in the timer tray.
    let timers: CookingTimers
    /// Checked-off steps and ingredients per recipe. In memory only: cleared on relaunch.
    var progress: [UUID: CookingProgress] = [:]
    /// The shopping list, saved to `Groceries/` after every change (changed lines only).
    var groceries = GroceryList()
    @ObservationIgnored var groceryStore: GroceryStore?
    /// Last pending grocery save; each save waits for the previous one so the newest list wins.
    @ObservationIgnored var grocerySave: Task<Void, Never>?
    /// Everything at home, saved to `Pantry/` (only changed products are written).
    var pantry = Pantry()
    @ObservationIgnored var pantryStore: PantryStore?
    /// Last pending pantry write; each waits for the previous one so writes land in order.
    @ObservationIgnored var pantrySave: Task<Void, Never>?
    /// Expiry notifications and their settings.
    let pantryReminders: PantryReminders
    /// Pinned recipes and the custom list order, saved to `RecipeOrder.json` (synced).
    var recipeOrder = RecipeOrder()
    @ObservationIgnored var orderStore: RecipeOrderStore?
    /// Last pending order save; each waits for the previous one so the newest arrangement wins.
    @ObservationIgnored var orderSave: Task<Void, Never>?

    // MARK: Launch

    /// Set by `makeDefault()`: `start()` still has to find and open the storage.
    @ObservationIgnored var opensDefaultStorage = false
    /// The running (or finished) startup. Unstructured, so a view's `.task` being cancelled
    /// can't cut it short and leave the list empty.
    @ObservationIgnored var startTask: Task<Void, Never>?
    /// Opening the stores at launch (iCloud folder, groceries, pantry). The list is already
    /// showing from the local index meanwhile; recipe and image loads wait for this.
    @ObservationIgnored var storageOpening: Task<Void, Never>?
    /// The first search has finished, so an empty list really means "no recipes".
    var isLoaded = false

    // MARK: Storage state

    /// `Application Support/Cookerz`: the index, and the data when no folder is picked.
    @ObservationIgnored var localRoot: URL?
    /// The iCloud folder in use, or `nil` when the data is on this device only.
    var folderURL: URL?
    /// Set when a folder was picked but couldn't be opened (local data is shown instead).
    var folderProblem: String?
    /// A refresh from disk is running.
    var isSyncing = false
    /// Copying data while switching between local storage and an iCloud folder.
    var isSwitchingStorage = false
    var lastSynced: Date?
    /// Items iCloud is still downloading; they appear on a later refresh.
    var pendingDownloads = 0
    /// Bumped when a recipe changes on disk (another device), so an open detail view reloads.
    var recipeRevisions: [UUID: Int] = [:]

    // MARK: Links shared from other apps

    /// Shared links that couldn't be imported; the recipe list offers them one at a time.
    var failedSharedLinks: [URL] = []
    /// The recipe to open after importing shared links (set when exactly one was imported).
    var sharedRecipeToOpen: UUID?
    @ObservationIgnored var isImportingSharedLinks = false

    @ObservationIgnored let signposter = OSSignposter(subsystem: "alan.cookerz", category: "Performance")
    @ObservationIgnored let logger = Logger(subsystem: "alan.cookerz", category: "Performance")

    init(
        library: RecipeLibrary?,
        groceryStore: GroceryStore? = nil,
        pantryStore: PantryStore? = nil,
        orderStore: RecipeOrderStore? = nil,
        timers: CookingTimers = CookingTimers(),
        pantryReminders: PantryReminders = PantryReminders()
    ) {
        self.library = library
        self.groceryStore = groceryStore
        self.pantryStore = pantryStore
        self.orderStore = orderStore
        self.timers = timers
        self.pantryReminders = pantryReminders
        timers.reportError = { [weak self] message in self?.errorMessage = message }
        pantryReminders.reportError = { [weak self] message in self?.errorMessage = message }
    }

    /// The app's model. Cheap: the storage is opened by `start()`, off the main thread,
    /// so the first frame never waits on disk, SQLite or iCloud.
    static func makeDefault() -> AppModel {
        let model = AppModel(library: nil)
        model.opensDefaultStorage = true
        return model
    }

    var filters: SearchFilters { SearchFilters(tags: selectedTags) }

    /// Logs how long something took, in the Xcode console ("Performance" category).
    func logTiming(_ name: String, since start: ContinuousClock.Instant) {
        let elapsed = ContinuousClock.now - start
        let milliseconds = Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000
        logger.info("\(name, privacy: .public): \(milliseconds, format: .fixed(precision: 1), privacy: .public) ms")
    }
}
