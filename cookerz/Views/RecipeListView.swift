import CookerzCore
import SwiftUI

/// Root screen: searchable list of recipes with thumbnails and a tag filter.
struct RecipeListView: View {
    @Environment(AppModel.self) private var model
    @State private var isCreating = false
    @State private var isFiltering = false
    @State private var isImporting = false
    @State private var isImportingLink = false
    @State private var isShowingSettings = false
    /// Navigation path, so an imported recipe can be opened right away.
    @State private var path: [UUID] = []
    #if os(macOS)
    /// Mac: the recipe shown in the detail column (owned by the window's split view).
    @Binding var selection: UUID?
    #endif
    /// Recipe whose delete is waiting for confirmation.
    @State private var recipeToDelete: UUID?
    /// The recipe last pinned or unpinned: drawn above the rows it slides past.
    @State private var movingRecipe: UUID?

    /// Changing either value re-runs the (debounced) search.
    private struct SearchKey: Equatable {
        var query: String
        var tags: Set<String>
    }

    var body: some View {
        #if os(macOS)
        // Mac: the middle column of the window's split view; the open recipe shows on the right.
        recipeList
        #else
        NavigationStack(path: $path) {
            recipeList
                .navigationDestination(for: UUID.self) { id in
                    RecipeDetailView(id: id)
                }
        }
        #endif
    }

    /// A failed shared link, identified by its address for `sheet(item:)`.
    private struct SharedLink: Identifiable {
        let url: URL
        var id: URL { url }
    }

    /// Opens a recipe: selects it on the Mac, pushes it on iPhone.
    private func open(_ id: UUID) {
        #if os(macOS)
        selection = id
        #else
        path = [id]
        #endif
    }

    private func delete(_ id: UUID) {
        #if os(macOS)
        if selection == id { selection = nil }
        #endif
        Task { await model.delete(id) }
    }

    /// Mac: a list, which drives the selection shown in the detail column.
    /// iPhone: a stack styled like a plain list. A `List` freezes the row just swiped, so a recipe
    /// pinned from its swipe slid the wrong way, then jumped; in a stack every row slides together.
    private var list: some View {
        #if os(macOS)
        List(selection: $selection) { listRows.listRowFont() }
            // Lets a collapsed heading row take no space.
            .environment(\.defaultMinListRowHeight, 0)
        #else
        ScrollView {
            // Not a LazyVStack: one that first lays out with only the two collapsed (zero-height)
            // headings never builds the recipe rows that arrive afterwards, so the list stayed
            // blank. A VStack builds every row (fine for a personal library of recipes).
            VStack(spacing: 0) { listRows }
                .reorderContainer(for: RecipeListItems.Item.self, isEnabled: !model.isSearching) { difference in
                    let destination: RecipeListItems.ItemID? = switch difference.destination.position {
                    case .before(let id): id
                    case .end: nil
                    }
                    apply(listItems.groupMove(moving: difference.sources, before: destination))
                }
        }
        .swipeActionsContainer()
        #endif
    }

    private var listItems: RecipeListItems {
        let arranged = model.arrangedRows
        return RecipeListItems(pinned: arranged.pinned, others: arranged.others)
    }

    @ViewBuilder private var listRows: some View {
        if !model.selectedTags.isEmpty {
            ActiveFilterRow(tags: model.selectedTags.sorted()) {
                model.selectedTags = []
            }
            #if os(iOS)
            .stackListRow()
            #endif
        }
        // One ForEach for both groups, so a pinned or unpinned recipe slides as the same row.
        let listItems = listItems
        ForEach(listItems.items) { item in
            switch item {
            case .heading(let group):
                groupHeading(group, isShown: listItems.showsHeadings)
            case let .recipe(row, group):
                recipeRow(row, isPinned: group == .pinned, showsSeparator: row.id != listItems.lastPinned)
            }
        }
        #if os(macOS)
        .onMove(perform: move(in: listItems))
        #else
        .reorderable()
        #endif
    }

    /// "Pinned" / "Recipes" above each group, styled like a list section header.
    /// Collapsed to nothing while no recipe is pinned.
    private func groupHeading(_ group: RecipeListItems.RecipeGroup, isShown: Bool) -> some View {
        Group {
            if isShown {
                Text(group == .pinned ? "Pinned" : othersTitle)
                    .font(.subheadline.platformScaled.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                    #if os(iOS)
                    .stackListRow()
                    #endif
            } else {
                Color.clear
                    .frame(height: 0)
                    .listRowInsets(EdgeInsets())
                    .accessibilityHidden(true)
            }
        }
        .listRowSeparator(.hidden)
        .moveDisabled(true)
        .selectionDisabled()
        #if os(iOS)
        // Not draggable: only recipes reorder.
        .allowsHitTesting(false)
        #endif
    }

    private var othersTitle: LocalizedStringKey {
        model.isSearching ? "Other Results" : "Recipes"
    }

    /// One recipe with its actions: swipe (iPhone) or right-click (Mac) to pin or delete.
    private func recipeRow(_ row: RecipeSummary, isPinned: Bool, showsSeparator: Bool) -> some View {
        rowLink(row, isPinned: isPinned, showsSeparator: showsSeparator)
            .swipeActions(edge: .leading) {
                pinButton(row.id, isPinned: isPinned)
                    .tint(Color.highlight)
            }
            .swipeActions {
                // Not `.destructive`: that removes the row before the user has confirmed.
                Button("Delete", systemImage: "trash") { recipeToDelete = row.id }
                    .tint(.red)
            }
            #if os(macOS)
            .contextMenu {
                pinButton(row.id, isPinned: isPinned)
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) { recipeToDelete = row.id }
            }
            #endif
            // On the row, so the prompt appears where it was swiped or right-clicked.
            .confirmDeletion(
                String(localized: "Delete “\(row.title)”?"),
                isPresented: Binding(
                    get: { recipeToDelete == row.id },
                    set: { if !$0 { recipeToDelete = nil } }
                )
            ) {
                delete(row.id)
            }
            .zIndex(row.id == movingRecipe ? 1 : 0)
    }

    private func pinButton(_ id: UUID, isPinned: Bool) -> some View {
        Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") {
            movingRecipe = id
            withAnimation { model.setPinned(!isPinned, id) }
        }
    }

    /// iPhone: a link that pushes the recipe. Mac: a plain row; selecting it shows the recipe beside the list.
    private func rowLink(_ row: RecipeSummary, isPinned: Bool, showsSeparator: Bool) -> some View {
        Group {
            #if os(macOS)
            RecipeRow(row: row, isPinned: isPinned)
                .tag(row.id)
            #else
            NavigationLink(value: row.id) {
                RecipeRow(row: row, isPinned: isPinned)
            }
            .buttonStyle(StackListRowStyle(showsSeparator: showsSeparator))
            #endif
        }
        // Read the recipe while its row is on screen, so tapping it opens instantly.
        .onAppear { model.prefetch(row.id) }
        .onDisappear { model.cancelPrefetch(row.id) }
    }

    @ViewBuilder private var recipeList: some View {
        @Bindable var model = model

        list
            .listStyle(.plain)
            .refreshable { await model.syncFromDisk() }
            .overlay {
                if model.isLoaded && model.rows.isEmpty {
                    RecipeListEmptyState { isCreating = true }
                }
            }
            .navigationTitle("Recipes")
            .searchable(text: $model.query, prompt: "Title, ingredient, tag…")
            .toolbar {
                // The three ways to add a recipe, offered from the one + button.
                ToolbarItem(placement: .primaryAction) {
                    Menu("New Recipe", systemImage: "plus") {
                        Button("New Recipe", systemImage: "square.and.pencil") { isCreating = true }
                        Button("Import from Link", systemImage: "link") { isImportingLink = true }
                        Button("Paste Recipe JSON", systemImage: "doc.on.clipboard") { isImporting = true }
                    }
                }
                #if os(macOS)
                // Mac: just + and Filter here; Settings is ⌘, and Keep Awake sits with the recipe.
                ToolbarItem(placement: .primaryAction) { filterButton }
                #else
                ToolbarItem(placement: .secondaryAction) { filterButton }
                #if DEBUG
                ToolbarItem(placement: .secondaryAction) {
                    DebugMenu()
                }
                #endif
                KeepAwakeToolbarItem()
                SettingsToolbarItem(isPresented: $isShowingSettings)
                #endif
            }
            .sheet(isPresented: $isShowingSettings) {
                SettingsView()
            }
            .sheet(isPresented: $isCreating) {
                RecipeEditorView(original: nil)
            }
            .sheet(isPresented: $isImporting) {
                ImportRecipeView { id in open(id) }
            }
            .sheet(isPresented: $isImportingLink) {
                ImportFromLinkView { id in open(id) }
            }
            // A link shared from another app that couldn't be imported: show why, one at a time.
            .sheet(item: Binding(
                get: { model.failedSharedLinks.first.map(SharedLink.init) },
                set: { if $0 == nil, !model.failedSharedLinks.isEmpty { model.failedSharedLinks.removeFirst() } }
            )) { link in
                ImportFromLinkView(initialURL: link.url) { id in open(id) }
            }
            .onChange(of: model.sharedRecipeToOpen, initial: true) { _, id in
                guard let id else { return }
                model.sharedRecipeToOpen = nil
                open(id)
            }
            .sheet(isPresented: $isFiltering) {
                TagFilterSheet()
                    .presentationDetents([.medium, .large])
            }
            .task(id: SearchKey(query: model.query, tags: model.selectedTags)) {
                if model.hasStarted {
                    // Debounce typing; a newer key cancels this task during the sleep.
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled else { return }
                    await model.refresh()
                } else {
                    await model.start()
                }
            }
    }

    private var filterButton: some View {
        Button("Filter", systemImage: model.selectedTags.isEmpty
               ? "line.3.horizontal.decrease.circle"
               : "line.3.horizontal.decrease.circle.fill") {
            isFiltering = true
        }
        .help("Filter by tags")
        .disabled(model.availableTags.isEmpty && model.selectedTags.isEmpty)
    }
}

// MARK: - Reordering

extension RecipeListView {
    #if os(macOS)
    /// Drag to reorder, within a recipe's own group, and only in the full list:
    /// search results stay ranked by relevance.
    private func move(in listItems: RecipeListItems) -> ((IndexSet, Int) -> Void)? {
        guard !model.isSearching else { return nil }
        return { source, destination in
            apply(listItems.groupMove(fromOffsets: source, toOffset: destination))
        }
    }
    #endif

    private func apply(_ move: RecipeListItems.GroupMove?) {
        guard let move else { return }
        switch move.group {
        case .pinned: model.movePinnedRecipes(fromOffsets: move.source, toOffset: move.destination)
        case .others: model.moveOtherRecipes(fromOffsets: move.source, toOffset: move.destination)
        }
    }
}

/// Shown over an empty list: no search results, no recipe with the selected tags, or no recipes yet.
private struct RecipeListEmptyState: View {
    let createRecipe: () -> Void

    @Environment(AppModel.self) private var model

    var body: some View {
        if !model.query.isEmpty {
            ContentUnavailableView.search(text: model.query)
        } else if !model.selectedTags.isEmpty {
            ContentUnavailableView(
                "No Matching Recipes",
                systemImage: "tag",
                description: Text("No recipe has all the selected tags.")
            )
        } else {
            ContentUnavailableView {
                Label("No Recipes", systemImage: "fork.knife")
            } description: {
                Text("Recipes you add appear here.")
            } actions: {
                Button("New Recipe", action: createRecipe)
                    .buttonStyle(.glassProminent)
            }
        }
    }
}

/// Shows the active tag filter with a clear button.
private struct ActiveFilterRow: View {
    let tags: [String]
    let clear: () -> Void

    var body: some View {
        HStack {
            Label(tags.joined(separator: " + "), systemImage: "tag")
                .font(.subheadline.platformScaled)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Button("Clear", action: clear)
                .font(.subheadline.platformScaled)
        }
    }
}
