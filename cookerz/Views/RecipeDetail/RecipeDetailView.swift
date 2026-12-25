import CookerzCore
import SwiftUI

/// Detail screen: photo, ingredients by group (scalable), steps.
/// Ingredients found in the pantry carry a small cabinet marker (dimmed when there isn't enough).
///
/// Ingredients mentioned in steps are linked both ways: a blue mention in a step scrolls to
/// the ingredient; a blue ingredient name scrolls to the step(s) using it.
/// Durations in steps ("3 minutes") are orange and come with a clock button that starts a timer.
///
/// This view owns the state and the loading; the layouts (`RecipeDetailList` on iPhone,
/// `MacRecipeDetail` on the Mac) and rows (`DetailIngredientRow`, `DetailStepRow`) only draw it.
struct RecipeDetailView: View {
    let id: UUID
    /// Called after the recipe is deleted (the Mac clears its selection; iPhone pops back).
    var onDelete: (() -> Void)?

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var recipe: Recipe?
    @State private var photo: CGImage?
    /// Servings currently shown; `nil` means "as stored". Never persisted unless the user saves.
    @State private var targetServings: Int?
    @State private var isEditing = false
    @State private var isConfirmingDelete = false
    @State private var loadError: String?
    /// Row briefly tinted after a jump. The token restarts the fade when the same row is hit twice.
    @State private var highlight: DetailHighlight?
    /// Ingredients a tapped step mention can mean (same name in several groups); drives the picker popover.
    @State private var mentionChoice: MentionChoice?
    /// Where the last tap in a step landed (step-text coordinates), to anchor the picker at the word.
    /// A plain reference, not observed: recording a tap must not re-render the whole recipe.
    @State private var lastStepTap = StepTapLocation()
    /// Scaling, mention links and durations, worked out once per recipe/servings change
    /// instead of on every tap.
    @State private var derived: DerivedContent?
    /// Pantry coverage per ingredient, worked out once per pantry or recipe change.
    @State private var stocks: [IngredientRef: PantryStock] = [:]
    /// Bumped whenever the recipe is added to or removed from the grocery list (drives the haptic).
    @State private var groceryChangeCount = 0
    @State private var isFinishingCooking = false

    var body: some View {
        Group {
            // The derived content is built off the main thread; until the first one is ready the
            // spinner stays (a servings change keeps showing the previous one for a moment).
            if let recipe, let derived, derived.source.id == recipe.id {
                content(for: recipe, derived: derived)
            } else if let loadError {
                ContentUnavailableView(
                    "Recipe Unavailable",
                    systemImage: "exclamationmark.triangle",
                    description: Text(loadError)
                )
            } else {
                ProgressView()
            }
        }
        .navigationTitle(recipe?.title ?? "")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        #if os(macOS)
        // The header already shows the title in large type.
        .toolbar(removing: .title)
        #endif
        .toolbar {
            if let recipe {
                RecipeDetailToolbar(
                    recipe: recipe,
                    targetServings: targetServings,
                    isEditing: $isEditing,
                    isFinishingCooking: $isFinishingCooking,
                    isConfirmingDelete: $isConfirmingDelete,
                    groceryChangeCount: $groceryChangeCount
                )
            }
        }
        // The Delete button lives in the overflow menu, which closes when tapped: present from the screen.
        .confirmDeletion(
            recipe.map { String(localized: "Delete “\($0.title)”?") } ?? String(localized: "Delete this recipe?"),
            isPresented: $isConfirmingDelete
        ) {
            Task {
                await model.delete(id)
                onDelete?()
                dismiss()
            }
        }
        .sheet(isPresented: $isEditing) {
            if let recipe {
                RecipeEditorView(original: recipe) { saved in
                    self.recipe = saved
                    targetServings = nil
                    // Editing can renumber steps and ingredients, so old checkmarks may point elsewhere.
                    model.resetProgress(for: id)
                    Task { photo = await model.photo(for: id) }
                }
            }
        }
        .sheet(isPresented: $isFinishingCooking) {
            if let recipe {
                DoneCookingSheet(recipe: displayed(recipe), pantry: model.pantry)
            }
        }
        .sensoryFeedback(.success, trigger: groceryChangeCount)
        .task(id: DerivedKey(recipe: recipe, servings: targetServings)) {
            guard let recipe else { return }
            // Already built by the load below (first open) or for these servings.
            if let derived, derived.source == recipe, derived.servings == targetServings { return }
            let built = await DerivedContent.build(recipe: recipe, servings: targetServings)
            guard !Task.isCancelled else { return }
            derived = built
            updateStocks()
        }
        .onChange(of: model.pantry) { updateStocks() }
        // Also reloads when another device changes this recipe (picked up by a refresh).
        .task(id: LoadKey(id: id, revision: model.recipeRevisions[id] ?? 0)) {
            await load()
        }
    }

    private func load() async {
        let start = ContinuousClock.now
        // The photo decodes alongside; until it's ready the list thumbnail stands in.
        async let loadedPhoto = model.photo(for: id)
        do {
            let loaded = try await model.load(id)
            // Built here too, so the recipe and its content appear together in one update.
            let built = await DerivedContent.build(recipe: loaded, servings: targetServings)
            guard !Task.isCancelled else { return }
            recipe = loaded
            derived = built
            updateStocks()
            model.logTiming("Open recipe", since: start)
        } catch {
            loadError = error.localizedDescription
        }
        photo = await loadedPhoto
    }

    private func updateStocks() {
        guard let shown = derived?.shown else {
            stocks = [:]
            return
        }
        var result: [IngredientRef: PantryStock] = [:]
        for (groupIndex, group) in shown.ingredientGroups.enumerated() {
            for (index, ingredient) in group.ingredients.enumerated() {
                if let stock = model.pantry.stock(for: ingredient) {
                    result[IngredientRef(group: groupIndex, index: index)] = stock
                }
            }
        }
        stocks = result
    }

    private func content(for recipe: Recipe, derived: DerivedContent) -> some View {
        ScrollViewReader { proxy in
            let rows = DetailRowContext(
                derived: derived,
                progress: model.progress(for: recipe.id),
                stocks: stocks,
                highlighted: highlight?.anchor,
                mentionChoice: $mentionChoice,
                lastStepTap: lastStepTap
            ) { anchor in
                jump(to: anchor, proxy: proxy)
            }
            // The cached list thumbnail stands in until the full photo is decoded, so the
            // content doesn't jump down when it arrives.
            let image = photo ?? model.thumbnails.image(for: recipe.id)
            let servings = servingsControls(for: recipe, shown: derived.shown)
            Group {
                #if os(macOS)
                MacRecipeDetail(recipe: recipe, image: image, servings: servings, rows: rows)
                #else
                RecipeDetailList(recipe: recipe, image: image, servings: servings, rows: rows)
                #endif
            }
            // Step mentions are links with an internal URL; everything else (Source) opens normally.
            .environment(\.openURL, OpenURLAction { url in
                handleLink(url, in: derived.shown, proxy: proxy)
            })
            .task(id: highlight?.token) {
                guard highlight != nil else { return }
                try? await Task.sleep(for: .seconds(1.5))
                withAnimation(.easeOut(duration: 0.4)) { highlight = nil }
            }
        }
    }

    /// The servings stepper and "Save as N Servings"; `nil` when the recipe has no servings.
    private func servingsControls(for recipe: Recipe, shown: Recipe) -> ServingsControls? {
        guard let stored = recipe.servings else { return nil }
        return ServingsControls(stored: stored, targetServings: $targetServings) {
            saveScaled(shown)
        }
    }

    /// Handles a tapped step link: a duration toggles its timer, a mention jumps to its
    /// ingredient (or asks which one, when several groups share the name).
    private func handleLink(_ url: URL, in shown: Recipe, proxy: ScrollViewProxy) -> OpenURLAction.Result {
        if let (step, slot) = TimerLink.parse(url) {
            toggleTimer(step: step, slot: slot, in: shown)
            return .handled
        }
        guard let (step, refs) = IngredientLink.parse(url) else { return .systemAction }
        if refs.count == 1 {
            jump(to: .ingredient(refs[0]), proxy: proxy)
        } else {
            // Present on the next turn of the main actor, so the tap location recorded by the
            // step's gesture (same touch) is in place to anchor the popover at the word.
            Task { @MainActor in
                mentionChoice = MentionChoice(step: step, refs: refs)
            }
        }
        return .handled
    }

    /// The recipe as shown: scaled to `targetServings` when the user changed them.
    private func displayed(_ recipe: Recipe) -> Recipe {
        targetServings.map { recipe.scaled(toServings: $0) } ?? recipe
    }

    /// Tapping a duration in a step: same as its clock button.
    private func toggleTimer(step: Int, slot: Int, in recipe: Recipe) {
        guard recipe.steps.indices.contains(step) else { return }
        let durations = IngredientMentions.durations(in: recipe.steps[step])
        guard durations.indices.contains(slot) else { return }
        model.timers.toggle(
            StepTimerSlot(recipe: recipe, stepIndex: step, slot: slot),
            label: durations[slot].text,
            seconds: durations[slot].duration.seconds
        )
    }

    private func jump(to anchor: DetailAnchor, proxy: ScrollViewProxy) {
        withAnimation { proxy.scrollTo(anchor, anchor: .center) }
        highlight = DetailHighlight(anchor: anchor)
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

    /// Reload trigger: the recipe, and how often it changed on disk since launch.
    private struct LoadKey: Equatable {
        var id: UUID
        var revision: Int
    }
}
