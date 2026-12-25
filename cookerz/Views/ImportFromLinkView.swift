import CookerzCore
import ImageIO
import SwiftUI

/// Creates a recipe from a web page: the page's machine-readable recipe (schema.org JSON-LD)
/// is read without any AI. When a page has none, its text can be copied with the AI prompt
/// for the "Paste Recipe JSON" flow.
struct ImportFromLinkView: View {
    /// Link to fetch right away (e.g. one shared from another app that failed to import).
    var initialURL: URL?
    /// Called with the new recipe's id after it is saved.
    let onImported: (UUID) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private enum Phase {
        case idle
        case loading
        case found(WebRecipeImporter.Result)
        case failed(any Error)
    }

    @State private var address = ""
    /// The link whose result `phase` shows.
    @State private var fetchedURL: URL?
    @State private var phase = Phase.idle
    @State private var isSaving = false
    @State private var saveError: String?
    @State private var didCopyPrompt = false

    var body: some View {
        SheetNavigationStack {
            Form {
                Section {
                    TextField("https://…", text: $address)
                        .textContentType(.URL)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                        .onSubmit(find)
                    PasteButton(payloadType: String.self) { strings in
                        Task { @MainActor in
                            address = strings.joined(separator: " ")
                            find()
                        }
                    }
                    .frame(maxWidth: .infinity)
                    Button("Find Recipe", systemImage: "magnifyingglass", action: find)
                        .disabled(enteredURL == nil || isLoading)
                } header: {
                    Text("Web Page")
                } footer: {
                    Text("Works with most recipe websites, without AI.")
                }

                resultSection

                if let saveError {
                    Section {
                        Label(saveError, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Import from Link")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import") { importRecipe() }
                        .disabled(foundResult == nil || isSaving)
                }
            }
            .task {
                if let initialURL, fetchedURL == nil {
                    address = initialURL.absoluteString
                    find()
                }
            }
        }
    }

    @ViewBuilder private var resultSection: some View {
        switch phase {
        case .idle:
            EmptyView()
        case .loading:
            Section {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Looking for a recipe…")
                        .foregroundStyle(.secondary)
                }
            }
        case .found(let result):
            Section("Preview") {
                HStack(alignment: .top, spacing: 12) {
                    RecipeImportPreview(recipe: result.recipe)
                    Spacer(minLength: 0)
                    if let thumbnail = result.images.flatMap({ Self.image(from: $0.thumbnail) }) {
                        Image(decorative: thumbnail, scale: 1)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 72, height: 72)
                            .clipShape(.rect(cornerRadius: 8))
                    }
                }
            }
        case .failed(let error):
            Section {
                ImportErrorLabel(error: error)
                if case WebRecipeError.noRecipeFound(let pageText) = error, let fetchedURL {
                    Button(didCopyPrompt ? "Copied" : "Copy AI Prompt with Page Text",
                           systemImage: didCopyPrompt ? "checkmark" : "doc.on.doc") {
                        copyToPasteboard(RecipeImport.aiPrompt + "Source: \(fetchedURL.absoluteString)\n\n" + pageText)
                        didCopyPrompt = true
                    }
                }
            } footer: {
                if case WebRecipeError.noRecipeFound = error {
                    Text("""
                        This page has no machine-readable recipe. Paste the copied text into an AI assistant, \
                        then import its answer with “Paste Recipe JSON”.
                        """)
                }
            }
        }
    }

    private var enteredURL: URL? {
        WebRecipeImporter.firstWebURL(in: address)
    }

    private var isLoading: Bool {
        if case .loading = phase { true } else { false }
    }

    private var foundResult: WebRecipeImporter.Result? {
        if case .found(let result) = phase { result } else { nil }
    }

    private func find() {
        guard let url = enteredURL, !isLoading else { return }
        fetchedURL = url
        phase = .loading
        saveError = nil
        didCopyPrompt = false
        Task {
            do {
                let result = try await WebRecipeImporter.importRecipe(from: url)
                if fetchedURL == url { phase = .found(result) }
            } catch {
                if fetchedURL == url { phase = .failed(error) }
            }
        }
    }

    /// Saves the found recipe (with its photo) and hands its id back.
    private func importRecipe() {
        guard let result = foundResult else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await model.save(result.recipe, photo: result.images.map { .replace($0) } ?? .keep)
                dismiss()
                onImported(result.recipe.id)
            } catch {
                saveError = "Could not save the recipe: \(error.localizedDescription)"
            }
        }
    }

    private static func image(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
