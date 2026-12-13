import CookerzCore
import SwiftUI

/// Creates a recipe from pasted recipe JSON, typically produced by an AI assistant with the
/// Cookerz prompt (`RecipeImport.aiPrompt`, also in `docs/ai-recipe-prompt.md`).
struct ImportRecipeView: View {
    /// Called with the new recipe's id after it is saved.
    let onImported: (UUID) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var errorMessage: String?
    @State private var isSaving = false
    @State private var didCopyPrompt = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button(didCopyPrompt ? "Prompt Copied" : "Copy AI Prompt",
                           systemImage: didCopyPrompt ? "checkmark" : "doc.on.doc") {
                        copyPrompt()
                    }
                } footer: {
                    Text("Paste the prompt into an AI assistant, add the recipe text after it, then paste the JSON it answers below.")
                }

                Section("Recipe JSON") {
                    TextEditor(text: $text)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(minHeight: 220)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    PasteButton(payloadType: String.self) { strings in
                        Task { @MainActor in text = strings.joined(separator: "\n") }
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
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
                }
            }
            .onChange(of: text) { errorMessage = nil }
        }
    }

    private func copyPrompt() {
        #if canImport(UIKit)
        UIPasteboard.general.string = RecipeImport.aiPrompt
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(RecipeImport.aiPrompt, forType: .string)
        #endif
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
