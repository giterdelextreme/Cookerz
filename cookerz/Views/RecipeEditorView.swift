import CookerzCore
import PhotosUI
import SwiftUI

/// Create / edit form. Works on a draft copy; nothing is written until Save.
struct RecipeEditorView: View {
    /// `nil` when creating a new recipe.
    let original: Recipe?
    let onSaved: (Recipe) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var draft: RecipeDraft
    @State private var photoChange: PhotoChange = .keep
    @State private var photoPreview: CGImage?
    @State private var pickerItem: PhotosPickerItem?
    @State private var isProcessingPhoto = false
    @State private var isShowingCamera = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(original: Recipe?, onSaved: @escaping (Recipe) -> Void = { _ in }) {
        self.original = original
        self.onSaved = onSaved
        // `draft` has no initial value at its declaration (required by the @State macro).
        self.draft = RecipeDraft(original ?? Recipe(title: ""))
    }

    var body: some View {
        NavigationStack {
            Form {
                photoSection
                Section("Recipe") {
                    TextField("Title", text: $draft.title)
                        .font(.headline)
                    TextField("Description", text: $draft.summary, axis: .vertical)
                        .lineLimit(2...5)
                }
                Section("Details") {
                    OptionalNumberField(title: "Prep time (min)", value: $draft.prepMinutes)
                    OptionalNumberField(title: "Cook time (min)", value: $draft.cookMinutes)
                    OptionalNumberField(title: "Servings", value: $draft.servings)
                    TextField("Tags (comma-separated)", text: $draft.tagsText)
                        .autocorrectionDisabled()
                    TextField("Source URL", text: $draft.sourceURLText)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                }
                ingredientsSection
                stepsSection
            }
            .navigationTitle(original == nil ? "New Recipe" : "Edit Recipe")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!draft.isValid || isSaving || isProcessingPhoto)
                }
            }
            .alert("Error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
            .onChange(of: pickerItem) { _, item in
                guard let item else { return }
                Task { await loadPickedPhoto(item) }
            }
            #if os(iOS)
            .fullScreenCover(isPresented: $isShowingCamera) {
                CameraPicker { image in
                    Task { await processCameraImage(image) }
                }
                .ignoresSafeArea()
            }
            #endif
            .task {
                // Show the existing photo when editing.
                if let original, photoPreview == nil {
                    photoPreview = await model.photo(for: original.id)
                }
            }
        }
    }

    // MARK: Sections

    private var photoSection: some View {
        Section {
            if let photoPreview {
                Image(decorative: photoPreview, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, minHeight: 160, maxHeight: 220)
                    .clipped()
                    .listRowInsets(EdgeInsets())
            }
            if isProcessingPhoto {
                ProgressView("Processing photo…")
            }
            PhotosPicker(selection: $pickerItem, matching: .images, photoLibrary: .shared()) {
                Label(photoPreview == nil ? "Choose Photo" : "Replace Photo", systemImage: "photo.on.rectangle")
            }
            #if os(iOS)
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Take Photo", systemImage: "camera") { isShowingCamera = true }
            }
            #endif
            if photoPreview != nil {
                Button("Remove Photo", systemImage: "trash", role: .destructive) {
                    photoChange = .remove
                    photoPreview = nil
                    pickerItem = nil
                }
            }
        }
    }

    private var ingredientsSection: some View {
        Section {
            ForEach($draft.ingredients) { $ingredient in
                IngredientEditorRow(ingredient: $ingredient)
            }
            .onDelete { draft.ingredients.remove(atOffsets: $0) }
            .onMove { draft.ingredients.move(fromOffsets: $0, toOffset: $1) }
            Button("Add Ingredient", systemImage: "plus") {
                draft.ingredients.append(IngredientDraft())
            }
        } header: {
            Text("Ingredients")
        } footer: {
            Text("Quantity, unit (g, kg, ml, dl, l, tsp, tbsp… or anything else), name and an optional note.")
        }
    }

    private var stepsSection: some View {
        Section("Steps") {
            ForEach($draft.steps) { $step in
                TextField("Step", text: $step.text, axis: .vertical)
            }
            .onDelete { draft.steps.remove(atOffsets: $0) }
            .onMove { draft.steps.move(fromOffsets: $0, toOffset: $1) }
            Button("Add Step", systemImage: "plus") {
                draft.steps.append(StepDraft())
            }
        }
    }

    // MARK: Photo handling

    private func loadPickedPhoto(_ item: PhotosPickerItem) async {
        isProcessingPhoto = true
        defer { isProcessingPhoto = false }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else { return }
            await apply(try await PhotoProcessing.images(from: data))
        } catch {
            errorMessage = "Could not use this photo: \(error.localizedDescription)"
        }
    }

    #if os(iOS)
    private func processCameraImage(_ image: UIImage) async {
        isProcessingPhoto = true
        defer { isProcessingPhoto = false }
        do {
            await apply(try await PhotoProcessing.images(from: image))
        } catch {
            errorMessage = "Could not use this photo: \(error.localizedDescription)"
        }
    }
    #endif

    private func apply(_ images: RecipeImages) async {
        photoChange = .replace(images)
        photoPreview = await PhotoProcessing.decode(images.photo)
    }

    // MARK: Saving

    private func save() {
        let recipe = draft.makeRecipe(basedOn: original)
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await model.save(recipe, photo: photoChange)
                onSaved(recipe)
                dismiss()
            } catch {
                errorMessage = "Could not save the recipe: \(error.localizedDescription)"
            }
        }
    }
}

/// One editable ingredient: quantity + unit + name on the first line, note below.
private struct IngredientEditorRow: View {
    @Binding var ingredient: IngredientDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Qty", value: $ingredient.quantity, format: .number)
                    .frame(maxWidth: 56)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                TextField("Unit", text: $ingredient.unit)
                    .frame(maxWidth: 64)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                TextField("Ingredient", text: $ingredient.name)
            }
            TextField("Note (optional)", text: $ingredient.note)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

/// Integer field that can be left empty.
private struct OptionalNumberField: View {
    let title: LocalizedStringKey
    @Binding var value: Int?

    var body: some View {
        TextField(title, value: $value, format: .number)
            #if os(iOS)
            .keyboardType(.numberPad)
            #endif
    }
}

// MARK: - Draft model

/// Editable copy of a recipe. Ingredients and steps get stable identities for the form.
struct RecipeDraft {
    var title: String
    var summary: String
    var prepMinutes: Int?
    var cookMinutes: Int?
    var servings: Int?
    var tagsText: String
    var sourceURLText: String
    var ingredients: [IngredientDraft]
    var steps: [StepDraft]

    init(_ recipe: Recipe) {
        title = recipe.title
        summary = recipe.summary
        prepMinutes = recipe.prepMinutes
        cookMinutes = recipe.cookMinutes
        servings = recipe.servings
        tagsText = recipe.tags.joined(separator: ", ")
        sourceURLText = recipe.sourceURL?.absoluteString ?? ""
        ingredients = recipe.ingredients.map { IngredientDraft($0) }
        steps = recipe.steps.map { StepDraft(text: $0) }
    }

    var isValid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Builds the recipe to save, keeping identity, creation date and fields the form doesn't edit (notes).
    func makeRecipe(basedOn original: Recipe?) -> Recipe {
        var recipe = original ?? Recipe(title: "")
        recipe.title = title.trimmed
        recipe.summary = summary.trimmed
        recipe.prepMinutes = prepMinutes.flatMap { $0 > 0 ? $0 : nil }
        recipe.cookMinutes = cookMinutes.flatMap { $0 > 0 ? $0 : nil }
        recipe.servings = servings.flatMap { $0 > 0 ? $0 : nil }
        recipe.tags = Self.uniqueTags(from: tagsText)
        recipe.sourceURL = URL(string: sourceURLText.trimmed).flatMap { $0.scheme == nil ? nil : $0 }
        recipe.ingredients = ingredients.compactMap(\.ingredient)
        recipe.steps = steps.map(\.text.trimmed).filter { !$0.isEmpty }
        recipe.updatedAt = Recipe.timestamp()
        return recipe
    }

    /// Comma-separated input, trimmed, de-duplicated case-insensitively, order kept.
    static func uniqueTags(from text: String) -> [String] {
        var seen = Set<String>()
        return text.split(separator: ",")
            .map { String($0).trimmed }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
}

struct IngredientDraft: Identifiable {
    let id = UUID()
    var quantity: Double?
    var unit = ""
    var name = ""
    var note = ""

    init() {}

    init(_ ingredient: Ingredient) {
        quantity = ingredient.quantity
        unit = ingredient.unit ?? ""
        name = ingredient.name
        note = ingredient.note ?? ""
    }

    /// `nil` for rows left empty.
    var ingredient: Ingredient? {
        let name = name.trimmed
        guard !name.isEmpty else { return nil }
        return Ingredient(
            quantity: quantity,
            unit: unit.trimmed.isEmpty ? nil : unit.trimmed,
            name: name,
            note: note.trimmed.isEmpty ? nil : note.trimmed
        )
    }
}

struct StepDraft: Identifiable {
    let id = UUID()
    var text = ""
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
