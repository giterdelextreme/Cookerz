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
    /// Sub-recipe waiting for delete confirmation (it still has ingredients).
    @State private var groupPendingRemoval: IngredientGroupDraft.ID?

    init(original: Recipe?, onSaved: @escaping (Recipe) -> Void = { _ in }) {
        self.original = original
        self.onSaved = onSaved
        // `draft` has no initial value at its declaration (required by the @State macro).
        self.draft = RecipeDraft(original ?? Recipe(title: ""))
    }

    var body: some View {
        SheetNavigationStack {
            Form {
                photoSection
                Section("Recipe") {
                    TextField("Title", text: $draft.title)
                        .font(.headline.platformScaled)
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
                ingredientSections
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

    /// One section per sub-recipe (ingredient group), then "Add Sub-recipe".
    /// With a single group the form looks like a plain ingredient list (no name field).
    @ViewBuilder
    private var ingredientSections: some View {
        let hasSeveralGroups = draft.groups.count > 1
        ForEach($draft.groups) { $group in
            Section {
                if hasSeveralGroups {
                    TextField("Sub-recipe name (e.g. Sauce)", text: $group.name)
                        .font(.headline.platformScaled)
                }
                ForEach($group.ingredients) { $ingredient in
                    IngredientEditorRow(ingredient: $ingredient)
                }
                .onDelete { group.ingredients.remove(atOffsets: $0) }
                .onMove { group.ingredients.move(fromOffsets: $0, toOffset: $1) }
                Button("Add Ingredient", systemImage: "plus") {
                    group.ingredients.append(IngredientDraft())
                }
                if hasSeveralGroups {
                    Button("Remove Sub-recipe", systemImage: "minus.circle", role: .destructive) {
                        removeGroup(group)
                    }
                    // On the button, so the prompt appears where it was tapped.
                    .confirmDeletion(
                        String(localized: "Remove this sub-recipe and its ingredients?"),
                        isPresented: Binding(
                            get: { groupPendingRemoval == group.id },
                            set: { if !$0 { groupPendingRemoval = nil } }
                        ),
                        actionTitle: String(localized: "Remove Sub-recipe")
                    ) {
                        let id = group.id
                        draft.groups.removeAll { $0.id == id }
                    }
                }
            } header: {
                Text(hasSeveralGroups ? draft.title(ofGroup: group.id) : String(localized: "Ingredients"))
            }
        }
        Section {
            Button("Add Sub-recipe", systemImage: "rectangle.stack.badge.plus") {
                draft.groups.append(IngredientGroupDraft())
            }
        } footer: {
            Text("Quantity, unit (g, kg, ml, dl, l, tsp, tbsp… or anything else), name and an optional note. Use sub-recipes to list the ingredients of each part separately, e.g. Dish and Sauce; the steps stay shared.")
        }
    }

    private func removeGroup(_ group: IngredientGroupDraft) {
        if group.ingredients.allSatisfy({ $0.ingredient == nil }) {
            draft.groups.removeAll { $0.id == group.id }
        } else {
            groupPendingRemoval = group.id
        }
    }

    private var stepsSection: some View {
        // Groups as they would be saved, so inserted markup matches what the detail view resolves.
        let groups = draft.ingredientGroups
        return Section {
            ForEach($draft.steps) { $step in
                HStack(alignment: .firstTextBaseline) {
                    TextField("Step", text: $step.text, selection: $step.selection, axis: .vertical)
                    IngredientInsertMenu(groups: groups) { markup in
                        step.insert(markup)
                    }
                }
            }
            .onDelete { draft.steps.remove(atOffsets: $0) }
            .onMove { draft.steps.move(fromOffsets: $0, toOffset: $1) }
            Button("Add Step", systemImage: "plus") {
                draft.steps.append(StepDraft())
            }
        } header: {
            Text("Steps")
        } footer: {
            Text("Ingredient names are linked automatically. To link one explicitly, write @{flour}, @{olive oil}, or @{Sauce/butter} for a specific sub-recipe, or use the @ button. Cooking times such as \"3 minutes\" get a timer automatically; to mark one explicitly, write ~{3 minutes}.")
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
                .font(.subheadline.platformScaled)
                .foregroundStyle(.secondary)
        }
    }
}

/// "@" button next to a step: lists the recipe's ingredients by sub-recipe and hands back
/// the markup for the one picked.
private struct IngredientInsertMenu: View {
    let groups: [IngredientGroup]
    let insert: (String) -> Void

    var body: some View {
        Menu {
            ForEach(Array(groups.enumerated()), id: \.offset) { groupIndex, group in
                Section(group.name) {
                    ForEach(Array(group.ingredients.enumerated()), id: \.offset) { index, ingredient in
                        Button(ingredient.name) {
                            insert(IngredientMentions.markup(for: IngredientRef(group: groupIndex, index: index), in: groups))
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "at")
                .accessibilityLabel("Insert Ingredient")
        }
        .buttonStyle(.borderless)
        .disabled(groups.isEmpty)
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
    /// Sub-recipes; always at least one (possibly unnamed) group while editing.
    var groups: [IngredientGroupDraft]
    var steps: [StepDraft]

    init(_ recipe: Recipe) {
        title = recipe.title
        summary = recipe.summary
        prepMinutes = recipe.prepMinutes
        cookMinutes = recipe.cookMinutes
        servings = recipe.servings
        tagsText = recipe.tags.joined(separator: ", ")
        sourceURLText = recipe.sourceURL?.absoluteString ?? ""
        groups = recipe.ingredientGroups.isEmpty
            ? [IngredientGroupDraft()]
            : recipe.ingredientGroups.map { IngredientGroupDraft($0) }
        steps = recipe.steps.map { StepDraft(text: $0) }
    }

    /// Groups as they will be saved: empty rows and empty groups dropped.
    var ingredientGroups: [IngredientGroup] {
        groups.compactMap(\.group)
    }

    /// Header for a group in a multi-group form: its name, or "Sub-recipe 2" while unnamed.
    func title(ofGroup id: IngredientGroupDraft.ID) -> String {
        guard let position = groups.firstIndex(where: { $0.id == id }) else { return "" }
        let name = groups[position].name.trimmed
        return name.isEmpty ? String(localized: "Sub-recipe \(position + 1)") : name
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
        recipe.ingredientGroups = ingredientGroups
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

struct IngredientGroupDraft: Identifiable {
    let id = UUID()
    var name = ""
    var ingredients: [IngredientDraft] = []

    init() {}

    init(_ group: IngredientGroup) {
        name = group.name
        ingredients = group.ingredients.map { IngredientDraft($0) }
    }

    /// `nil` when no ingredient row is filled in.
    var group: IngredientGroup? {
        let ingredients = ingredients.compactMap(\.ingredient)
        guard !ingredients.isEmpty else { return nil }
        return IngredientGroup(name: name.trimmed, ingredients: ingredients)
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
    /// Cursor / selection in the step's text field, used to insert ingredient markup.
    var selection: TextSelection?

    /// Replaces the selection (or appends, when there is none) with `markup`, adding
    /// spaces so it doesn't stick to neighbouring words, and puts the cursor after it.
    mutating func insert(_ markup: String) {
        var range = text.endIndex..<text.endIndex
        if case .selection(let selected)? = selection?.indices,
           selected.lowerBound >= text.startIndex, selected.upperBound <= text.endIndex {
            range = selected
        }
        var insertion = markup
        if range.lowerBound > text.startIndex, !text[text.index(before: range.lowerBound)].isWhitespace {
            insertion = " " + insertion
        }
        if range.upperBound == text.endIndex || !(text[range.upperBound].isWhitespace || text[range.upperBound].isPunctuation) {
            insertion += " "
        }
        let offset = text.distance(from: text.startIndex, to: range.lowerBound) + insertion.count
        text.replaceSubrange(range, with: insertion)
        selection = TextSelection(insertionPoint: text.index(text.startIndex, offsetBy: offset))
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
