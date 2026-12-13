import CookerzCore
import SwiftUI

/// Detail screen: photo, ingredients (scalable), steps.
struct RecipeDetailView: View {
    let id: UUID

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var recipe: Recipe?
    @State private var photo: CGImage?
    /// Servings currently shown; `nil` means "as stored". Never persisted unless the user saves.
    @State private var targetServings: Int?
    @State private var isEditing = false
    @State private var isConfirmingDelete = false
    @State private var isConfirmingRewrite = false
    @State private var loadError: String?

    var body: some View {
        Group {
            if let recipe {
                content(for: recipe)
            } else if let loadError {
                ContentUnavailableView("Recipe Unavailable", systemImage: "exclamationmark.triangle",
                                       description: Text(loadError))
            } else {
                ProgressView()
            }
        }
        .navigationTitle(recipe?.title ?? "")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if recipe != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button("Edit") { isEditing = true }
                }
                ToolbarItem(placement: .secondaryAction) {
                    Button("Delete", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                }
            }
        }
        .confirmationDialog("Delete this recipe?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete Recipe", role: .destructive) {
                Task {
                    await model.delete(id)
                    dismiss()
                }
            }
        }
        .sheet(isPresented: $isEditing) {
            if let recipe {
                RecipeEditorView(original: recipe) { saved in
                    self.recipe = saved
                    targetServings = nil
                    Task { photo = await model.photo(for: id) }
                }
            }
        }
        .task(id: id) {
            do {
                recipe = try await model.load(id)
                photo = await model.photo(for: id)
            } catch {
                loadError = error.localizedDescription
            }
        }
    }

    private func content(for recipe: Recipe) -> some View {
        let servings = targetServings ?? recipe.servings
        let shown = targetServings.map { recipe.scaled(toServings: $0) } ?? recipe

        return List {
            if let photo {
                Section {
                    Image(decorative: photo, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity, minHeight: 200, maxHeight: 280)
                        .clipped()
                        .listRowInsets(EdgeInsets())
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(recipe.title)
                        .font(.title2.bold())
                    if !recipe.summary.isEmpty {
                        Text(recipe.summary)
                            .foregroundStyle(.secondary)
                    }
                    MetadataLine(recipe: recipe)
                }
                .padding(.vertical, 4)
            }

            if let servings, let stored = recipe.servings {
                Section("Servings") {
                    Stepper(value: Binding(
                        get: { servings },
                        set: { targetServings = $0 == stored ? nil : $0 }
                    ), in: 1...99) {
                        Text("^[\(servings) serving](inflect: true)")
                    }
                    if let targetServings {
                        Button("Save as \(targetServings) Servings", systemImage: "square.and.arrow.down") {
                            isConfirmingRewrite = true
                        }
                        .confirmationDialog(
                            "Rewrite the recipe for \(targetServings) servings?",
                            isPresented: $isConfirmingRewrite,
                            titleVisibility: .visible
                        ) {
                            Button("Save Scaled Quantities") { saveScaled(shown) }
                        } message: {
                            Text("The stored quantities are replaced with the scaled, rounded amounts.")
                        }
                    }
                }
            }

            if !shown.ingredients.isEmpty {
                Section("Ingredients") {
                    ForEach(Array(shown.ingredients.enumerated()), id: \.offset) { _, ingredient in
                        Text(QuantityFormatter.line(for: ingredient))
                    }
                }
            }

            if !recipe.steps.isEmpty {
                Section("Steps") {
                    ForEach(Array(recipe.steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text("\(index + 1)")
                                .font(.headline)
                                .foregroundStyle(.tint)
                                .monospacedDigit()
                            Text(step)
                        }
                    }
                }
            }

            if let url = recipe.sourceURL {
                Section("Source") {
                    Link(url.host() ?? url.absoluteString, destination: url)
                }
            }
        }
    }

    /// Persists the scaled quantities as the recipe's new baseline.
    private func saveScaled(_ scaled: Recipe) {
        var updated = scaled
        updated.updatedAt = Recipe.timestamp()
        Task {
            do {
                try await model.save(updated)
                recipe = updated
                targetServings = nil
            } catch {
                model.errorMessage = "Could not save: \(error.localizedDescription)"
            }
        }
    }
}

/// "Prep 10 min · Cook 25 min · vegetarian, quick"
private struct MetadataLine: View {
    let recipe: Recipe

    var body: some View {
        let parts = [
            recipe.prepMinutes.map { "Prep \(format($0))" },
            recipe.cookMinutes.map { "Cook \(format($0))" },
        ].compactMap { $0 }

        VStack(alignment: .leading, spacing: 4) {
            if !parts.isEmpty {
                Label(parts.joined(separator: " · "), systemImage: "clock")
            }
            if !recipe.tags.isEmpty {
                Label(recipe.tags.joined(separator: ", "), systemImage: "tag")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }

    private func format(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}
