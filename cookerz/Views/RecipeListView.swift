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
    /// Mac: the recipe shown next to the list.
    @State private var selection: UUID?
    /// Recipe whose delete is waiting for confirmation.
    @State private var recipeToDelete: UUID?

    /// Changing either value re-runs the (debounced) search.
    private struct SearchKey: Equatable {
        var query: String
        var tags: Set<String>
    }

    var body: some View {
        #if os(macOS)
        // Mac: the list stays on the left and the open recipe shows on the right.
        // (A plain two-pane layout: a NavigationSplitView nested in the sidebar TabView gets
        // the sidebar's inset twice and pushes the recipe off-centre.)
        NavigationStack {
            HStack(spacing: 0) {
                recipeList
                    .frame(width: 330)
                Divider()
                Group {
                    if let selection {
                        RecipeDetailView(id: selection) { self.selection = nil }
                            .id(selection)
                    } else {
                        ContentUnavailableView("No Recipe Selected", systemImage: "book",
                                               description: Text("Choose a recipe in the list."))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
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
        if selection == id { selection = nil }
        Task { await model.delete(id) }
    }

    /// The list itself; on the Mac it drives the selection shown in the detail column.
    @ViewBuilder
    private var list: some View {
        #if os(macOS)
        List(selection: $selection) { listRows.listRowFont() }
        #else
        List { listRows }
        #endif
    }

    @ViewBuilder
    private var listRows: some View {
        if !model.selectedTags.isEmpty {
            ActiveFilterRow(tags: model.selectedTags.sorted()) {
                model.selectedTags = []
            }
        }
        let arranged = model.arrangedRows
        if !arranged.pinned.isEmpty {
            Section("Pinned") {
                ForEach(arranged.pinned) { row in
                    recipeRow(row, isPinned: true)
                }
                .onMove(perform: movePinned)
            }
            Section(othersTitle) {
                ForEach(arranged.others) { row in
                    recipeRow(row, isPinned: false)
                }
                .onMove(perform: moveOthers)
            }
        } else {
            ForEach(arranged.others) { row in
                recipeRow(row, isPinned: false)
            }
            .onMove(perform: moveOthers)
        }
    }

    // Drag to reorder only in the full list; search results stay ranked by relevance.
    private var movePinned: ((IndexSet, Int) -> Void)? {
        guard !model.isSearching else { return nil }
        return { model.movePinnedRecipes(fromOffsets: $0, toOffset: $1) }
    }

    private var moveOthers: ((IndexSet, Int) -> Void)? {
        guard !model.isSearching else { return nil }
        return { model.moveOtherRecipes(fromOffsets: $0, toOffset: $1) }
    }

    private var othersTitle: LocalizedStringKey {
        model.isSearching ? "Other Results" : "Recipes"
    }

    /// One recipe with its actions: swipe (iPhone) or right-click (Mac) to pin or delete.
    private func recipeRow(_ row: RecipeSummary, isPinned: Bool) -> some View {
        rowLink(row, isPinned: isPinned)
            .swipeActions(edge: .leading) {
                pinButton(row.id, isPinned: isPinned)
                    .tint(.orange)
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
    }

    private func pinButton(_ id: UUID, isPinned: Bool) -> some View {
        Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") {
            withAnimation { model.setPinned(!isPinned, id) }
        }
    }

    /// iPhone: a link that pushes the recipe. Mac: a plain row; selecting it shows the recipe beside the list.
    private func rowLink(_ row: RecipeSummary, isPinned: Bool) -> some View {
        Group {
            #if os(macOS)
            RecipeRow(row: row, isPinned: isPinned)
                .tag(row.id)
            #else
            NavigationLink(value: row.id) {
                RecipeRow(row: row, isPinned: isPinned)
            }
            #endif
        }
        // Read the recipe while its row is on screen, so tapping it opens instantly.
        .onAppear { model.prefetch(row.id) }
        .onDisappear { model.cancelPrefetch(row.id) }
    }

    @ViewBuilder
    private var recipeList: some View {
        @Bindable var model = model

        list
            .listStyle(.plain)
            .refreshable { await model.syncFromDisk() }
            .overlay {
                if model.isLoaded && model.rows.isEmpty {
                    emptyState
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
                ToolbarItem(placement: .secondaryAction) {
                    Button("Filter", systemImage: model.selectedTags.isEmpty
                           ? "line.3.horizontal.decrease.circle"
                           : "line.3.horizontal.decrease.circle.fill") {
                        isFiltering = true
                    }
                    .disabled(model.availableTags.isEmpty && model.selectedTags.isEmpty)
                }
                #if DEBUG
                ToolbarItem(placement: .secondaryAction) {
                    DebugMenu()
                }
                #endif
                KeepAwakeToolbarItem()
                SettingsToolbarItem(isPresented: $isShowingSettings)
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

    @ViewBuilder
    private var emptyState: some View {
        if !model.query.isEmpty {
            ContentUnavailableView.search(text: model.query)
        } else if !model.selectedTags.isEmpty {
            ContentUnavailableView("No Matching Recipes", systemImage: "tag",
                                   description: Text("No recipe has all the selected tags."))
        } else {
            ContentUnavailableView {
                Label("No Recipes", systemImage: "fork.knife")
            } description: {
                Text("Recipes you add appear here.")
            } actions: {
                Button("New Recipe") { isCreating = true }
                    .buttonStyle(.glassProminent)
            }
        }
    }
}

/// One list row: thumbnail, title (with a pin when pinned), total time.
struct RecipeRow: View {
    let row: RecipeSummary
    var isPinned = false

    var body: some View {
        HStack(spacing: 12) {
            RecipeThumbnail(id: row.id, version: row.updatedAt, size: 56)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption.platformScaled)
                            .foregroundStyle(.orange)
                            .accessibilityLabel("Pinned")
                    }
                    Text(row.title)
                        .font(.headline.platformScaled)
                        .lineLimit(2)
                }
                if let minutes = row.totalMinutes {
                    Label(Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)),
                          systemImage: "clock")
                        .font(.subheadline.platformScaled)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Lazily loaded, cached thumbnail with a placeholder.
struct RecipeThumbnail: View {
    let id: UUID
    /// Changes when the recipe is saved, so an edited photo reloads.
    let version: Date
    let size: CGFloat

    @Environment(AppModel.self) private var model
    @Environment(\.displayScale) private var displayScale
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "fork.knife")
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: 10))
        .accessibilityHidden(true)
        .task(id: version) {
            image = await model.thumbnail(for: id, maxPixelSize: Int((size * displayScale).rounded(.up)))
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

/// Tag multi-select. A recipe must have **all** selected tags.
struct TagFilterSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetNavigationStack {
            List(model.availableTags, id: \.self) { tag in
                let isSelected = model.selectedTags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
                Button {
                    if isSelected {
                        model.selectedTags = model.selectedTags.filter { $0.caseInsensitiveCompare(tag) != .orderedSame }
                    } else {
                        model.selectedTags.insert(tag)
                    }
                } label: {
                    HStack {
                        Text(tag)
                            .foregroundStyle(.primary)
                        Spacer()
                        if isSelected {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                        }
                    }
                }
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .listRowFont()
            }
            .navigationTitle("Filter by Tags")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear") { model.selectedTags = [] }
                        .disabled(model.selectedTags.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
