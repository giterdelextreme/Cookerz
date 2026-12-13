import CookerzCore
import SwiftUI

/// Detail screen: photo, ingredients by group (scalable), steps.
///
/// Ingredients mentioned in steps are linked both ways: a blue mention in a step scrolls to
/// the ingredient; a blue ingredient name scrolls to the step(s) using it.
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
    /// Row briefly tinted after a jump. The token restarts the fade when the same row is hit twice.
    @State private var highlight: (anchor: DetailAnchor, token: UUID)?
    /// Ingredients a tapped step mention can mean (same name in several groups); drives the picker.
    @State private var mentionChoice: [IngredientRef]?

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

        let usages = IngredientMentions.usages(in: shown)

        return ScrollViewReader { proxy in
            List {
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

                ForEach(Array(shown.ingredientGroups.enumerated()), id: \.offset) { groupIndex, group in
                    if !group.ingredients.isEmpty {
                        Section(Self.title(of: group)) {
                            ForEach(Array(group.ingredients.enumerated()), id: \.offset) { index, ingredient in
                                let ref = IngredientRef(group: groupIndex, index: index)
                                ingredientRow(ingredient, usedIn: usages[ref] ?? [], proxy: proxy)
                                    .id(DetailAnchor.ingredient(ref))
                                    .listRowBackground(rowBackground(.ingredient(ref)))
                            }
                        }
                    }
                }

                if !shown.steps.isEmpty {
                    Section("Steps") {
                        ForEach(Array(shown.steps.enumerated()), id: \.offset) { index, step in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text("\(index + 1)")
                                    .font(.headline)
                                    .foregroundStyle(.tint)
                                    .monospacedDigit()
                                Text(Self.stepText(step, groups: shown.ingredientGroups))
                                    .tint(.blue)
                            }
                            .id(DetailAnchor.step(index))
                            .listRowBackground(rowBackground(.step(index)))
                        }
                    }
                }

                if let url = recipe.sourceURL {
                    Section("Source") {
                        Link(url.host() ?? url.absoluteString, destination: url)
                    }
                }
            }
            // Step mentions are links with an internal URL; everything else (Source) opens normally.
            .environment(\.openURL, OpenURLAction { url in
                guard let refs = IngredientLink.refs(from: url) else { return .systemAction }
                if refs.count == 1 {
                    jump(to: .ingredient(refs[0]), proxy: proxy)
                } else {
                    mentionChoice = refs
                }
                return .handled
            })
            .confirmationDialog(
                mentionChoiceTitle(in: shown),
                isPresented: Binding(get: { mentionChoice != nil }, set: { if !$0 { mentionChoice = nil } }),
                titleVisibility: .visible,
                presenting: mentionChoice
            ) { refs in
                ForEach(refs, id: \.self) { ref in
                    Button(choiceLabel(for: ref, in: shown)) {
                        jump(to: .ingredient(ref), proxy: proxy)
                    }
                }
            }
            .task(id: highlight?.token) {
                guard highlight != nil else { return }
                try? await Task.sleep(for: .seconds(1.5))
                withAnimation(.easeOut(duration: 0.4)) { highlight = nil }
            }
        }
    }

    // MARK: Ingredient links

    /// An ingredient line whose name is blue and tappable when steps use it:
    /// one step → scroll there; several → a menu of steps.
    @ViewBuilder
    private func ingredientRow(_ ingredient: Ingredient, usedIn steps: [Int], proxy: ScrollViewProxy) -> some View {
        let label = Text(Self.ingredientLine(ingredient, linked: !steps.isEmpty))
            .foregroundStyle(.primary)
        switch steps.count {
        case 0:
            label
        case 1:
            Button { jump(to: .step(steps[0]), proxy: proxy) } label: { label }
                .accessibilityHint("Shows step \(steps[0] + 1)")
        default:
            Menu {
                ForEach(steps, id: \.self) { step in
                    Button("Step \(step + 1)") { jump(to: .step(step), proxy: proxy) }
                }
            } label: {
                label
            }
            .accessibilityHint("Choose a step that uses it")
        }
    }

    private func jump(to anchor: DetailAnchor, proxy: ScrollViewProxy) {
        withAnimation { proxy.scrollTo(anchor, anchor: .center) }
        highlight = (anchor, UUID())
    }

    private func rowBackground(_ anchor: DetailAnchor) -> Color? {
        highlight?.anchor == anchor ? Color.blue.opacity(0.18) : nil
    }

    private func mentionChoiceTitle(in recipe: Recipe) -> String {
        guard let ref = mentionChoice?.first, let ingredient = recipe.ingredientGroups.ingredient(at: ref) else { return "" }
        return "Which \(ingredient.name)?"
    }

    /// "Sauce · 30 g butter"
    private func choiceLabel(for ref: IngredientRef, in recipe: Recipe) -> String {
        guard let ingredient = recipe.ingredientGroups.ingredient(at: ref) else { return "" }
        return "\(Self.title(of: recipe.ingredientGroups[ref.group])) · \(QuantityFormatter.line(for: ingredient))"
    }

    /// Section title of a group; unnamed groups are "Ingredients".
    private static func title(of group: IngredientGroup) -> String {
        let name = group.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? String(localized: "Ingredients") : name
    }

    /// "200 g **flour** (sifted)" with the name blue when `linked`.
    private static func ingredientLine(_ ingredient: Ingredient, linked: Bool) -> AttributedString {
        var name = AttributedString(ingredient.name)
        if linked { name.foregroundColor = .blue }
        var line = AttributedString()
        if let amount = QuantityFormatter.amount(for: ingredient) { line += AttributedString(amount + " ") }
        line += name
        if let note = ingredient.note, !note.isEmpty { line += AttributedString(" (\(note))") }
        return line
    }

    /// Step text with mentions turned into blue links (markup removed).
    private static func stepText(_ step: String, groups: [IngredientGroup]) -> AttributedString {
        var result = AttributedString()
        for segment in IngredientMentions.segments(in: step, groups: groups) {
            switch segment {
            case .text(let text):
                result += AttributedString(text)
            case let .mention(text, refs):
                var mention = AttributedString(text)
                mention.link = IngredientLink.url(for: refs)
                mention.foregroundColor = .blue
                result += mention
            }
        }
        return result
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

/// Scroll targets in the detail list.
private enum DetailAnchor: Hashable {
    case ingredient(IngredientRef)
    case step(Int)
}

/// Internal URL carried by step mentions: `cookerz-ingredient://mention?ref=0.2&ref=1.0`.
private enum IngredientLink {
    static let scheme = "cookerz-ingredient"

    static func url(for refs: [IngredientRef]) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "mention"
        components.queryItems = refs.map { URLQueryItem(name: "ref", value: "\($0.group).\($0.index)") }
        return components.url
    }

    static func refs(from url: URL) -> [IngredientRef]? {
        guard url.scheme == scheme,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        let refs = items.compactMap { item -> IngredientRef? in
            let parts = (item.value ?? "").split(separator: ".").compactMap { Int($0) }
            return parts.count == 2 ? IngredientRef(group: parts[0], index: parts[1]) : nil
        }
        return refs.isEmpty ? nil : refs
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
