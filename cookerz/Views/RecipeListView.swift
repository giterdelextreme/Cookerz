import CookerzCore
import SwiftUI

/// Root screen: searchable list of recipes with thumbnails and a tag filter.
struct RecipeListView: View {
    @Environment(AppModel.self) private var model
    @State private var isCreating = false
    @State private var isFiltering = false
    @State private var isImporting = false
    @State private var isShowingSettings = false
    /// Navigation path, so an imported recipe can be opened right away.
    @State private var path: [UUID] = []

    /// Changing either value re-runs the (debounced) search.
    private struct SearchKey: Equatable {
        var query: String
        var tags: Set<String>
    }

    var body: some View {
        @Bindable var model = model

        NavigationStack(path: $path) {
            List {
                if !model.selectedTags.isEmpty {
                    ActiveFilterRow(tags: model.selectedTags.sorted()) {
                        model.selectedTags = []
                    }
                }
                ForEach(model.rows) { row in
                    NavigationLink(value: row.id) {
                        RecipeRow(row: row)
                    }
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            Task { await model.delete(row.id) }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .refreshable { await model.syncFromDisk() }
            .overlay {
                if model.hasStarted && model.rows.isEmpty {
                    emptyState
                }
            }
            .navigationTitle("Recipes")
            .navigationDestination(for: UUID.self) { id in
                RecipeDetailView(id: id)
            }
            .searchable(text: $model.query, prompt: "Title, ingredient, tag…")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("New Recipe", systemImage: "plus") { isCreating = true }
                }
                ToolbarItem(placement: .secondaryAction) {
                    Button("Paste Recipe JSON", systemImage: "doc.on.clipboard") { isImporting = true }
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
                SettingsToolbarItem(isPresented: $isShowingSettings)
            }
            .sheet(isPresented: $isShowingSettings) {
                SettingsView()
            }
            .sheet(isPresented: $isCreating) {
                RecipeEditorView(original: nil)
            }
            .sheet(isPresented: $isImporting) {
                ImportRecipeView { id in path = [id] }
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

/// One list row: thumbnail, title, total time.
struct RecipeRow: View {
    let row: RecipeSummary

    var body: some View {
        HStack(spacing: 12) {
            RecipeThumbnail(id: row.id, version: row.updatedAt, size: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.headline)
                    .lineLimit(2)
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
