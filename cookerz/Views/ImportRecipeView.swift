import CookerzCore
import SwiftUI

/// Creates a recipe from pasted recipe JSON, typically produced by an AI assistant with the
/// Cookerz prompt (`RecipeImport.aiPrompt`, also in `docs/ai-recipe-prompt.md`).
///
/// The form itself never contains a text editor: JSON is pasted with the Paste button, and
/// viewed or edited on a separate full-screen page. A long JSON therefore can't take over the
/// form's scrolling or push the controls out of reach.
struct ImportRecipeView: View {
    /// Called with the new recipe's id after it is saved.
    let onImported: (UUID) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    /// Validation of `text`, refreshed shortly after it stops changing; `nil` while empty.
    @State private var parsed: Result<Recipe, any Error>?
    @State private var errorMessage: String?
    @State private var isSaving = false
    @State private var didCopyPrompt = false

    var body: some View {
        SheetNavigationStack {
            Form {
                Section {
                    Button(didCopyPrompt ? "Prompt Copied" : "Copy AI Prompt",
                           systemImage: didCopyPrompt ? "checkmark" : "doc.on.doc") {
                        copyPrompt()
                    }
                } footer: {
                    Text("""
                        Paste the prompt into an AI assistant, add the recipe text after it, \
                        then paste the JSON it answers here.
                        """)
                }

                Section {
                    PasteButton(payloadType: String.self) { strings in
                        Task { @MainActor in text = strings.joined(separator: "\n") }
                    }
                    .frame(maxWidth: .infinity)
                    NavigationLink {
                        JSONEditorPage(text: $text, parsed: parsed)
                    } label: {
                        LabeledContent(text.isEmpty ? "Type JSON" : "View or Edit JSON") {
                            if !text.isEmpty {
                                Text("^[\(text.split(whereSeparator: \.isNewline).count) line](inflect: true)")
                            }
                        }
                    }
                    if !text.isEmpty {
                        Button("Clear", systemImage: "xmark.circle", role: .destructive) { text = "" }
                    }
                } header: {
                    Text("Recipe JSON")
                }

                if let parsed {
                    Section("Preview") {
                        switch parsed {
                        case .success(let recipe):
                            RecipeImportPreview(recipe: recipe)
                        case .failure(let error):
                            ImportErrorLabel(error: error)
                        }
                    }
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Paste Recipe JSON")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import") { importRecipe() }
                        .disabled(!canImport || isSaving)
                }
            }
            .task(id: text) {
                errorMessage = nil
                // Debounce: parsing a big JSON on every keystroke would make typing sluggish.
                if parsed != nil { try? await Task.sleep(for: .milliseconds(250)) }
                guard !Task.isCancelled else { return }
                parsed = Self.parse(text)
            }
        }
    }

    private var canImport: Bool {
        if case .success? = parsed { true } else { false }
    }

    static func parse(_ text: String) -> Result<Recipe, any Error>? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return Result { try RecipeImport.recipe(fromPasted: text) }
    }

    private func copyPrompt() {
        copyToPasteboard(RecipeImport.aiPrompt)
        didCopyPrompt = true
    }

    /// Validates the JSON, saves it as a new recipe and hands its id back.
    private func importRecipe() {
        let recipe: Recipe
        do {
            recipe = try RecipeImport.recipe(fromPasted: text)
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await model.save(recipe)
                dismiss()
                onImported(recipe.id)
            } catch {
                errorMessage = "Could not save the recipe: \(error.localizedDescription)"
            }
        }
    }
}

/// Full-screen JSON editor: the text view gets the whole screen (and scrolls on its own),
/// with the validation status pinned at the bottom, above the keyboard.
private struct JSONEditorPage: View {
    @Binding var text: String
    /// Validation from the import sheet (debounced there).
    let parsed: Result<Recipe, any Error>?

    @FocusState private var isFocused: Bool

    var body: some View {
        TextEditor(text: $text)
            .font(.system(.footnote, design: .monospaced).platformScaled)
            .focused($isFocused)
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .scrollDismissesKeyboard(.interactively)
            .padding(.horizontal, 8)
            .safeAreaInset(edge: .bottom) {
                if let parsed {
                    Group {
                        switch parsed {
                        case .success(let recipe):
                            Label("Valid: \(recipe.title)", systemImage: "checkmark.circle")
                                .foregroundStyle(.green)
                        case .failure(let error):
                            ImportErrorLabel(error: error)
                        }
                    }
                    .font(.footnote.platformScaled)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.vertical, 10)
                    .background(.bar)
                }
            }
            .navigationTitle("Recipe JSON")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if isFocused {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { isFocused = false }
                    }
                }
            }
    }
}

struct ImportErrorLabel: View {
    let error: any Error

    var body: some View {
        Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
            .foregroundStyle(.red)
    }
}

/// Summary of what will be imported: title, sub-recipes, counts.
struct RecipeImportPreview: View {
    let recipe: Recipe

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(recipe.title)
                .font(.headline.platformScaled)
                .foregroundStyle(.primary)
            let groupNames = recipe.ingredientGroups.map(\.name).filter { !$0.isEmpty }
            if !groupNames.isEmpty {
                Label(groupNames.joined(separator: ", "), systemImage: "square.stack")
            }
            Label(
                """
                ^[\(recipe.ingredients.count) ingredient](inflect: true) · \
                ^[\(recipe.steps.count) step](inflect: true)
                """,
                systemImage: "list.bullet"
            )
            if let servings = recipe.servings {
                Label("^[\(servings) serving](inflect: true)", systemImage: "person.2")
            }
        }
        .font(.subheadline.platformScaled)
        .foregroundStyle(.secondary)
    }
}

/// Puts `string` on the system pasteboard (iOS and Mac).
func copyToPasteboard(_ string: String) {
    #if canImport(UIKit)
    UIPasteboard.general.string = string
    #elseif canImport(AppKit)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(string, forType: .string)
    #endif
}
