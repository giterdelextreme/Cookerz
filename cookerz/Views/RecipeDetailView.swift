import CookerzCore
import SwiftUI

/// Detail screen: photo, ingredients by group (scalable), steps.
/// Ingredients found in the pantry carry a small cabinet marker (dimmed when there isn't enough).
///
/// Ingredients mentioned in steps are linked both ways: a blue mention in a step scrolls to
/// the ingredient; a blue ingredient name scrolls to the step(s) using it.
/// Durations in steps ("3 minutes") are orange and come with a clock button that starts a timer.
struct RecipeDetailView: View {
    let id: UUID
    /// Called after the recipe is deleted (the Mac clears its selection; iPhone pops back).
    var onDelete: (() -> Void)? = nil

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var recipe: Recipe?

    /// Reload trigger: the recipe, and how often it changed on disk since launch.
    private struct LoadKey: Equatable {
        var id: UUID
        var revision: Int
    }
    @State private var photo: CGImage?
    /// Servings currently shown; `nil` means "as stored". Never persisted unless the user saves.
    @State private var targetServings: Int?
    @State private var isEditing = false
    @State private var isConfirmingDelete = false
    @State private var isConfirmingRewrite = false
    @State private var loadError: String?
    /// Row briefly tinted after a jump. The token restarts the fade when the same row is hit twice.
    @State private var highlight: (anchor: DetailAnchor, token: UUID)?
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
    /// Ingredient row whose "which step?" popover is open (ingredient used in several steps).
    @State private var stepChoice: IngredientRef?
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
        #if os(macOS)
        // The header already shows the title in large type.
        .toolbar(removing: .title)
        .toolbar {
            if recipe != nil {
                macToolbar
            }
        }
        #else
        .toolbar {
            if recipe != nil {
                ToolbarItem(placement: .primaryAction) {
                    groceryButton
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Edit") { isEditing = true }
                }
                // Prominent once cooking has started, otherwise tucked in the menu.
                ToolbarItem(placement: model.progress(for: id).isEmpty ? .secondaryAction : .primaryAction) {
                    Button("Done Cooking", systemImage: "fork.knife.circle") { isFinishingCooking = true }
                }
                if !model.progress(for: id).isEmpty {
                    ToolbarItem(placement: .secondaryAction) {
                        Button("Reset Progress", systemImage: "arrow.counterclockwise") {
                            withAnimation { model.resetProgress(for: id) }
                        }
                    }
                }
                ToolbarItem(placement: .secondaryAction) {
                    let isPinned = model.isPinned(id)
                    Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") {
                        model.setPinned(!isPinned, id)
                    }
                }
                ToolbarItem(placement: .secondaryAction) {
                    Button("Delete", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                }
            }
        }
        #endif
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
        let servings = targetServings ?? recipe.servings
        let shown = derived.shown
        let progress = model.progress(for: recipe.id)

        return ScrollViewReader { proxy in
            Group {
                #if os(macOS)
                macContent(for: recipe, derived: derived, servings: servings, progress: progress, proxy: proxy)
                #else
                listContent(for: recipe, derived: derived, servings: servings, progress: progress, proxy: proxy)
                #endif
            }
            // Step mentions are links with an internal URL; everything else (Source) opens normally.
            .environment(\.openURL, OpenURLAction { url in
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
            })
            .task(id: highlight?.token) {
                guard highlight != nil else { return }
                try? await Task.sleep(for: .seconds(1.5))
                withAnimation(.easeOut(duration: 0.4)) { highlight = nil }
            }
        }
    }

    /// iPhone: the recipe as a grouped list (photo banner, servings, ingredient groups, steps, source).
    private func listContent(
        for recipe: Recipe, derived: DerivedContent, servings: Int?, progress: CookingProgress, proxy: ScrollViewProxy
    ) -> some View {
        let shown = derived.shown
        let usages = derived.usages
        return List {
            Group {
                // The cached list thumbnail stands in until the full photo is decoded, so the
                // content doesn't jump down when it arrives.
                if let image = photo ?? model.thumbnails.image(for: recipe.id) {
                    Section {
                        RecipePhoto(image: image)
                    }
                }

                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(recipe.title)
                            .font(.title2.platformScaled.bold())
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
                        servingsControls(servings: servings, stored: stored, shown: shown)
                    }
                }

                ForEach(Array(shown.ingredientGroups.enumerated()), id: \.offset) { groupIndex, group in
                    if !group.ingredients.isEmpty {
                        Section(Self.title(of: group)) {
                            ForEach(Array(group.ingredients.enumerated()), id: \.offset) { index, ingredient in
                                let ref = IngredientRef(group: groupIndex, index: index)
                                ingredientRow(ingredient, ref: ref, usedIn: usages[ref] ?? [], in: shown,
                                              done: progress.doneIngredients.contains(ref), proxy: proxy)
                                    .id(DetailAnchor.ingredient(ref))
                                    .listRowBackground(rowBackground(.ingredient(ref)))
                            }
                        }
                    }
                }

                if !shown.steps.isEmpty {
                    Section("Steps") {
                        ForEach(Array(shown.steps.enumerated()), id: \.offset) { index, _ in
                            stepRow(index, derived: derived, recipeID: recipe.id,
                                    done: progress.doneSteps.contains(index), proxy: proxy)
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
            .listRowFont()
        }
    }

    /// The servings stepper, plus "Save as N Servings" once the count differs from the stored one.
    @ViewBuilder
    private func servingsControls(servings: Int, stored: Int, shown: Recipe) -> some View {
        ServingsStepper(servings: Binding(
            get: { servings },
            set: { targetServings = $0 == stored ? nil : $0 }
        ))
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

    /// One step: its number (tap to mark done), the text with mention links, and its timer buttons.
    private func stepRow(
        _ index: Int, derived: DerivedContent, recipeID: UUID, done: Bool, proxy: ScrollViewProxy
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            stepNumber(index, done: done, recipeID: recipeID, usages: derived.usages)
            VStack(alignment: .leading, spacing: 8) {
                stepText(derived.steps[index], index: index, in: derived.shown, done: done, proxy: proxy)
                let durations = derived.steps[index].durations
                if !durations.isEmpty {
                    // Not tappable when done; a running timer keeps going (and stays in the tray).
                    StepTimerButtons(recipe: derived.shown, stepIndex: index, durations: durations)
                        .disabled(done)
                        .opacity(done ? 0.5 : 1)
                }
            }
        }
    }

    #if os(macOS)
    /// Mac: a photo header the width of the window, then the ingredients in a card beside the
    /// steps (stacked when the window is narrow). The body is capped so lines stay readable.
    private func macContent(
        for recipe: Recipe, derived: DerivedContent, servings: Int?, progress: CookingProgress, proxy: ScrollViewProxy
    ) -> some View {
        let shown = derived.shown
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                MacRecipeHeader(recipe: recipe, image: photo ?? model.thumbnails.image(for: recipe.id))

                VStack(alignment: .leading, spacing: 32) {
                    SideBySide {
                        macIngredients(shown: shown, derived: derived, servings: servings,
                                       stored: recipe.servings, progress: progress, proxy: proxy)
                    } trailing: {
                        if !shown.steps.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                MacSectionTitle("Steps")
                                ForEach(Array(shown.steps.enumerated()), id: \.offset) { index, _ in
                                    stepRow(index, derived: derived, recipeID: recipe.id,
                                            done: progress.doneSteps.contains(index), proxy: proxy)
                                        // Wrap long steps instead of truncating them to one line.
                                        .fixedSize(horizontal: false, vertical: true)
                                        .padding(.vertical, 10)
                                        .padding(.horizontal, 12)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(rowBackground(.step(index)) ?? .clear, in: .rect(cornerRadius: 10))
                                        .id(DetailAnchor.step(index))
                                    if index < shown.steps.count - 1 {
                                        Divider().padding(.leading, 44)
                                    }
                                }
                            }
                        }
                    }

                    if let url = recipe.sourceURL {
                        Label {
                            Link(url.host() ?? url.absoluteString, destination: url)
                        } icon: {
                            Image(systemName: "link")
                        }
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 28)
                .frame(maxWidth: 1200, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .font(.platformBody)
        .multilineTextAlignment(.leading)
        .ignoresSafeArea(edges: .top)
    }

    /// Mac: servings and every ingredient group, in a soft rounded card.
    private func macIngredients(
        shown: Recipe, derived: DerivedContent, servings: Int?, stored: Int?, progress: CookingProgress,
        proxy: ScrollViewProxy
    ) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            MacSectionTitle("Ingredients")
            if let servings, let stored {
                VStack(alignment: .leading, spacing: 8) {
                    servingsControls(servings: servings, stored: stored, shown: shown)
                }
            }
            ForEach(Array(shown.ingredientGroups.enumerated()), id: \.offset) { groupIndex, group in
                if !group.ingredients.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        // A lone unnamed group needs no heading under "Ingredients".
                        if shown.ingredientGroups.count > 1 || !group.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(Self.title(of: group))
                                .font(.subheadline.platformScaled.weight(.semibold))
                                .foregroundStyle(.tint)
                                .textCase(.uppercase)
                                .padding(.bottom, 4)
                        }
                        ForEach(Array(group.ingredients.enumerated()), id: \.offset) { index, ingredient in
                            let ref = IngredientRef(group: groupIndex, index: index)
                            ingredientRow(ingredient, ref: ref, usedIn: derived.usages[ref] ?? [], in: shown,
                                          done: progress.doneIngredients.contains(ref), proxy: proxy)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.vertical, 5)
                                .padding(.horizontal, 8)
                                .background(rowBackground(.ingredient(ref)) ?? .clear, in: .rect(cornerRadius: 8))
                                .id(DetailAnchor.ingredient(ref))
                        }
                    }
                }
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: .rect(cornerRadius: 18))
    }
    #endif

    /// The recipe as shown: scaled to `targetServings` when the user changed them.
    private func displayed(_ recipe: Recipe) -> Recipe {
        targetServings.map { recipe.scaled(toServings: $0) } ?? recipe
    }

    /// Cart toggle: adds every ingredient (at the servings shown) to the grocery list, or, when the
    /// recipe is already there with something left to buy, removes its lines. Never duplicates.
    private var groceryButton: some View {
        let isInList = model.groceries.containsRecipe(id)
        return Button(isInList ? "Remove from Grocery List" : "Add to Grocery List",
                      systemImage: isInList ? "cart.fill" : "cart.badge.plus") {
            guard let recipe else { return }
            if isInList {
                model.removeGroceries(fromRecipe: recipe.id)
            } else if model.addToGroceries(displayed(recipe)) == 0 {
                return
            }
            groceryChangeCount += 1
        }
        .contentTransition(.symbolEffect(.replace))
    }

    #if os(macOS)
    /// Mac: groceries and Edit together, Done Cooking once cooking has started, keep-awake, then
    /// everything else in one ••• menu.
    @ToolbarContentBuilder
    private var macToolbar: some ToolbarContent {
        let isCooking = !model.progress(for: id).isEmpty
        ToolbarItemGroup(placement: .primaryAction) {
            groceryButton
            Button("Edit", systemImage: "pencil") { isEditing = true }
                .help("Edit this recipe")
        }
        if isCooking {
            ToolbarItem(placement: .primaryAction) {
                Button("Done Cooking", systemImage: "fork.knife.circle") { isFinishingCooking = true }
                    .help("Finish cooking and update the pantry")
            }
        }
        KeepAwakeToolbarItem()
        ToolbarItem(placement: .primaryAction) {
            Menu("More", systemImage: "ellipsis") {
                if !isCooking {
                    Button("Done Cooking", systemImage: "fork.knife.circle") { isFinishingCooking = true }
                } else {
                    Button("Reset Progress", systemImage: "arrow.counterclockwise") {
                        withAnimation { model.resetProgress(for: id) }
                    }
                }
                let isPinned = model.isPinned(id)
                Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") {
                    model.setPinned(!isPinned, id)
                }
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
            }
            .menuIndicator(.hidden)
        }
    }
    #endif

    // MARK: Ingredient links

    /// An ingredient line with a leading checkbox ("not needed anymore"), whose name is blue and
    /// tappable when steps use it: one step → scroll there; several → a "Which step?" popover listing them.
    private func ingredientRow(
        _ ingredient: Ingredient, ref: IngredientRef, usedIn steps: [Int], in recipe: Recipe,
        done: Bool, proxy: ScrollViewProxy
    ) -> some View {
        // Two buttons share the row, so both are borderless: each reacts only to its own tap.
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            CheckButton(isOn: done) { model.toggleIngredient(ref, recipeID: recipe.id) }
            ingredientLink(ingredient, ref: ref, usedIn: steps, in: recipe, done: done, proxy: proxy)
            if !done, let stock = stocks[ref] {
                PantryMarker(stock: stock)
            }
        }
    }

    @ViewBuilder
    private func ingredientLink(
        _ ingredient: Ingredient, ref: IngredientRef, usedIn steps: [Int], in recipe: Recipe,
        done: Bool, proxy: ScrollViewProxy
    ) -> some View {
        let label = Text(Self.ingredientLine(ingredient, linked: !steps.isEmpty, done: done))
            .foregroundStyle(done ? .secondary : .primary)
            // Mac buttons centre multi-line labels; long ingredient lines read better ragged right.
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        // A crossed-out ingredient is plain text: no jump to its steps.
        switch done ? 0 : steps.count {
        case 0:
            label
        case 1:
            Button { jump(to: .step(steps[0]), proxy: proxy) } label: { label }
                .buttonStyle(.borderless)
                .accessibilityHint("Shows step \(steps[0] + 1)")
        default:
            Button { stepChoice = ref } label: { label }
                .buttonStyle(.borderless)
                .accessibilityHint("Choose a step that uses it")
                .popover(
                    isPresented: Binding(get: { stepChoice == ref }, set: { if !$0 { stepChoice = nil } }),
                    attachmentAnchor: .rect(.bounds)
                ) {
                    ChoiceList(
                        title: "Which step?",
                        options: steps.map { step in
                            ChoiceList.Option(
                                id: step,
                                title: String(localized: "Step \(step + 1)"),
                                subtitle: IngredientMentions.plainText(recipe.steps[step])
                            )
                        }
                    ) { step in
                        stepChoice = nil
                        jump(to: .step(step), proxy: proxy)
                    }
                    .presentationCompactAdaptation(.popover)
                }
        }
    }

    /// Tapping a duration in a step: same as its clock button.
    private func toggleTimer(step: Int, slot: Int, in recipe: Recipe) {
        guard recipe.steps.indices.contains(step) else { return }
        let durations = IngredientMentions.durations(in: recipe.steps[step])
        guard durations.indices.contains(slot) else { return }
        model.timers.toggle(
            recipeID: recipe.id, recipeTitle: recipe.title, stepIndex: step, slot: slot,
            label: durations[slot].text, seconds: durations[slot].duration.seconds
        )
    }

    private func jump(to anchor: DetailAnchor, proxy: ScrollViewProxy) {
        withAnimation { proxy.scrollTo(anchor, anchor: .center) }
        highlight = (anchor, UUID())
    }

    private func rowBackground(_ anchor: DetailAnchor) -> Color? {
        highlight?.anchor == anchor ? Color.blue.opacity(0.18) : nil
    }

    /// A step's text with blue mention links. Taps are also tracked so that, when a mention is
    /// ambiguous, the "Which butter?" popover points at the tapped word.
    private func stepText(_ step: DerivedContent.Step, index: Int, in recipe: Recipe, done: Bool, proxy: ScrollViewProxy) -> some View {
        let tapPoint = lastStepTap.step == index ? lastStepTap.location : .zero
        return Text(done ? step.doneText : step.text)
            .foregroundStyle(done ? .secondary : .primary)
            .tint(done ? .secondary : .blue)
            .simultaneousGesture(SpatialTapGesture().onEnded { value in
                lastStepTap.step = index
                lastStepTap.location = value.location
            })
            .popover(
                isPresented: Binding(
                    get: { mentionChoice?.step == index },
                    set: { if !$0 { mentionChoice = nil } }
                ),
                attachmentAnchor: .rect(.rect(CGRect(origin: tapPoint, size: .zero).insetBy(dx: -4, dy: -10)))
            ) {
                if let choice = mentionChoice {
                    ChoiceList(
                        title: mentionChoiceTitle(choice, in: recipe),
                        options: choice.refs.enumerated().map { position, ref in
                            ChoiceList.Option(
                                id: position,
                                title: Self.title(of: recipe.ingredientGroups[ref.group]),
                                subtitle: recipe.ingredientGroups.ingredient(at: ref).map { QuantityFormatter.line(for: $0) } ?? ""
                            )
                        }
                    ) { position in
                        mentionChoice = nil
                        jump(to: .ingredient(choice.refs[position]), proxy: proxy)
                    }
                    .presentationCompactAdaptation(.popover)
                }
            }
    }

    /// The step's number; tapping it marks the step done (shown as a checkmark) and back.
    private func stepNumber(_ index: Int, done: Bool, recipeID: UUID, usages: [IngredientRef: [Int]]) -> some View {
        Button {
            withAnimation { model.toggleStep(index, recipeID: recipeID, usages: usages) }
        } label: {
            ZStack {
                // Keeps the column width stable whether the number or the checkmark shows.
                Text("\(index + 1)").hidden()
                if done {
                    Image(systemName: "checkmark.circle.fill")
                } else {
                    Text("\(index + 1)")
                }
            }
            .font(.headline.platformScaled)
            .foregroundStyle(.tint)
            .monospacedDigit()
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)
    }

    /// "Which butter?"
    private func mentionChoiceTitle(_ choice: MentionChoice, in recipe: Recipe) -> String {
        guard let first = choice.refs.first, let ingredient = recipe.ingredientGroups.ingredient(at: first) else { return "" }
        return String(localized: "Which \(ingredient.name)?")
    }

    /// Section title of a group; unnamed groups are "Ingredients".
    private static func title(of group: IngredientGroup) -> String {
        let name = group.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? String(localized: "Ingredients") : name
    }

    /// "200 g **flour** (sifted)" with the name blue when `linked`; grey and struck through when `done`.
    private static func ingredientLine(_ ingredient: Ingredient, linked: Bool, done: Bool) -> AttributedString {
        var name = AttributedString(ingredient.name)
        if linked && !done { name.foregroundColor = .blue }
        var line = AttributedString()
        if let amount = QuantityFormatter.amount(for: ingredient) { line += AttributedString(amount + " ") }
        line += name
        if let note = ingredient.note, !note.isEmpty { line += AttributedString(" (\(note))") }
        if done { line.strikethroughStyle = .single }
        return line
    }

    /// Step text with mentions turned into blue links and durations into orange ones (markup removed).
    /// When `done`, it's plain struck-through text: no links, no colours.
    fileprivate nonisolated static func stepText(_ step: String, step index: Int, groups: [IngredientGroup], done: Bool) -> AttributedString {
        var result = AttributedString()
        var timerSlot = 0
        for segment in IngredientMentions.segments(in: step, groups: groups) {
            switch segment {
            case .text(let text):
                result += AttributedString(text)
            case let .mention(text, refs):
                var mention = AttributedString(text)
                if !done {
                    mention.link = IngredientLink.url(for: refs, step: index)
                    mention.foregroundColor = .blue
                }
                result += mention
            case .timer(let text, _):
                var duration = AttributedString(text)
                if !done {
                    duration.link = TimerLink.url(step: index, slot: timerSlot)
                    duration.foregroundColor = Color("Highlight") // by name: this runs off the main actor
                }
                result += duration
                timerSlot += 1
            }
        }
        if done { result.strikethroughStyle = .single }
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

/// Last tap position in a step's text. A class so writing it doesn't invalidate the view.
private final class StepTapLocation {
    var step: Int?
    var location: CGPoint = .zero
}

/// What the cached content depends on.
private struct DerivedKey: Equatable {
    var recipe: Recipe?
    var servings: Int?
}

/// Everything the detail list derives from the recipe: the scaled recipe, which steps use which
/// ingredient, and each step's styled text (normal and done) and durations. Parsing step text
/// is the costly part, so it's done once here rather than on every body pass.
private nonisolated struct DerivedContent: Sendable {
    struct Step: Sendable {
        var text: AttributedString
        var doneText: AttributedString
        var durations: [(text: String, duration: StepDuration)]
    }

    let source: Recipe
    let servings: Int?
    let shown: Recipe
    let usages: [IngredientRef: [Int]]
    let steps: [Step]

    /// Parsing every step is the costly part: do it off the main thread.
    @concurrent
    static func build(recipe: Recipe, servings: Int?) async -> DerivedContent {
        DerivedContent(recipe: recipe, servings: servings)
    }

    init(recipe: Recipe, servings: Int?) {
        source = recipe
        self.servings = servings
        let shown = servings.map { recipe.scaled(toServings: $0) } ?? recipe
        self.shown = shown
        usages = IngredientMentions.usages(in: shown)
        steps = shown.steps.enumerated().map { index, step in
            Step(
                text: RecipeDetailView.stepText(step, step: index, groups: shown.ingredientGroups, done: false),
                doneText: RecipeDetailView.stepText(step, step: index, groups: shown.ingredientGroups, done: true),
                durations: IngredientMentions.durations(in: step)
            )
        }
    }
}

/// Scroll targets in the detail list.
private enum DetailAnchor: Hashable {
    case ingredient(IngredientRef)
    case step(Int)
}

/// An ambiguous step mention waiting for the reader to pick a group.
private struct MentionChoice: Equatable {
    var step: Int
    var refs: [IngredientRef]
}

/// Small popover menu: a title, then one tappable row per option (title + secondary line).
/// Used for "Which butter?" (ingredient in several groups) and "Which step?" (ingredient in several steps).
private struct ChoiceList: View {
    struct Option: Identifiable {
        var id: Int
        var title: String
        var subtitle: String
    }

    let title: String
    let options: [Option]
    let select: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.headline.platformScaled)
                .padding(.horizontal)
                .padding(.vertical, 12)
            ForEach(options) { option in
                Divider()
                Button { select(option.id) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(option.title)
                            .font(.body.platformScaled.weight(.semibold))
                        if !option.subtitle.isEmpty {
                            Text(option.subtitle)
                                .font(.subheadline.platformScaled)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.vertical, 10)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(minWidth: 240, idealWidth: 300)
    }
}

/// Internal URL carried by step mentions: `cookerz-ingredient://mention?step=2&ref=0.2&ref=1.0`.
private nonisolated enum IngredientLink {
    static let scheme = "cookerz-ingredient"

    static func url(for refs: [IngredientRef], step: Int) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "mention"
        components.queryItems = [URLQueryItem(name: "step", value: String(step))]
            + refs.map { URLQueryItem(name: "ref", value: "\($0.group).\($0.index)") }
        return components.url
    }

    /// The step index and ingredient refs of a mention URL; `nil` for any other URL.
    static func parse(_ url: URL) -> (step: Int, refs: [IngredientRef])? {
        guard url.scheme == scheme,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let step = items.first(where: { $0.name == "step" })?.value.flatMap({ Int($0) }) else { return nil }
        let refs = items.filter { $0.name == "ref" }.compactMap { item -> IngredientRef? in
            let parts = (item.value ?? "").split(separator: ".").compactMap { Int($0) }
            return parts.count == 2 ? IngredientRef(group: parts[0], index: parts[1]) : nil
        }
        return refs.isEmpty ? nil : (step, refs)
    }
}

/// Internal URL carried by step durations: `cookerz-timer://start?step=2&slot=0`.
private nonisolated enum TimerLink {
    static let scheme = "cookerz-timer"

    static func url(step: Int, slot: Int) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "start"
        components.queryItems = [
            URLQueryItem(name: "step", value: String(step)),
            URLQueryItem(name: "slot", value: String(slot)),
        ]
        return components.url
    }

    /// The step index and duration slot of a timer URL; `nil` for any other URL.
    static func parse(_ url: URL) -> (step: Int, slot: Int)? {
        guard url.scheme == scheme,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let step = items.first(where: { $0.name == "step" })?.value.flatMap({ Int($0) }),
              let slot = items.first(where: { $0.name == "slot" })?.value.flatMap({ Int($0) }) else { return nil }
        return (step, slot)
    }
}

/// One clock button per duration of a step.
private struct StepTimerButtons: View {
    let recipe: Recipe
    let stepIndex: Int
    let durations: [(text: String, duration: StepDuration)]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(durations.indices, id: \.self) { slot in
                StepTimerButton(
                    recipe: recipe, stepIndex: stepIndex, slot: slot,
                    text: durations[slot].text, duration: durations[slot].duration
                )
            }
        }
    }
}

/// Clock capsule of one duration: "⏱ 3 min" → tap starts; while running it counts down and a
/// tap pauses (tap again resumes); once finished it rings ("Done") and a tap dismisses it.
private struct StepTimerButton: View {
    let recipe: Recipe
    let stepIndex: Int
    let slot: Int
    let text: String
    let duration: StepDuration

    @Environment(AppModel.self) private var model

    var body: some View {
        let timers = model.timers
        let timer = timers.timer(recipeID: recipe.id, stepIndex: stepIndex, slot: slot)
        Button {
            timers.toggle(recipeID: recipe.id, recipeTitle: recipe.title, stepIndex: stepIndex, slot: slot,
                          label: text, seconds: duration.seconds)
        } label: {
            label(for: timer)
        }
        .buttonStyle(.borderless)
        .contextMenu {
            if let timer {
                Button("Restart", systemImage: "arrow.counterclockwise") { timers.restart(timer.id) }
                Button("Start Another", systemImage: "plus") { start() }
                Button("Cancel Timer", systemImage: "xmark", role: .destructive) { timers.remove(timer.id) }
            } else {
                Button("Start Timer", systemImage: "timer") { start() }
            }
        }
        .accessibilityLabel(accessibilityLabel(for: timer))
    }

    private func start() {
        model.timers.start(recipeID: recipe.id, recipeTitle: recipe.title, stepIndex: stepIndex, slot: slot,
                           label: text, seconds: duration.seconds)
    }

    @ViewBuilder
    private func label(for timer: CookingTimer?) -> some View {
        HStack(spacing: 5) {
            switch timer?.state {
            case nil:
                Image(systemName: "timer")
                Text(StepDurations.label(for: duration))
            case .running(let ends)?:
                Image(systemName: "timer")
                Text(timerInterval: Date.now...max(Date.now, ends), countsDown: true)
                Image(systemName: "pause.fill")
                    .font(.caption2.platformScaled)
            case .paused(let remaining)?:
                Image(systemName: "timer")
                Text(CookingTimer.clock(remaining))
                Image(systemName: "play.fill")
                    .font(.caption2.platformScaled)
            case .finished?:
                Image(systemName: "bell.fill")
                    .symbolEffect(.wiggle, options: .repeating)
                Text("Done")
            }
        }
        .font(.subheadline.platformScaled.weight(.semibold))
        .monospacedDigit()
        .foregroundStyle(timer?.isFinished == true ? Color.white : Color.highlight)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(timer?.isFinished == true ? Color.highlight : Color.highlight.opacity(0.15)))
        .contentShape(Capsule())
    }

    private func accessibilityLabel(for timer: CookingTimer?) -> String {
        let length = StepDurations.label(for: duration)
        switch timer?.state {
        case nil: return String(localized: "Start \(length) timer")
        case .running?: return String(localized: "\(length) timer running, double-tap to pause")
        case .paused?: return String(localized: "\(length) timer paused, double-tap to resume")
        case .finished?: return String(localized: "\(length) timer done, double-tap to dismiss")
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
        .font(.subheadline.platformScaled)
        .foregroundStyle(.secondary)
    }

    private func format(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

/// Shows that an ingredient is in the pantry: filled when there's enough (or the amounts can't
/// be compared), dimmed outline when there isn't enough.
private struct PantryMarker: View {
    let stock: PantryStock

    var body: some View {
        Image(systemName: stock == .notEnough ? "cabinet" : "cabinet.fill")
            .font(.caption.platformScaled)
            .foregroundStyle(stock == .notEnough ? Color.secondary : Color.green)
            .accessibilityLabel(stock == .notEnough ? Text("In pantry, not enough") : Text("In pantry"))
    }
}

/// The recipe photo. iPhone: full-bleed banner. Mac: the whole photo, centred with rounded
/// corners and never upscaled much (the stored detail image is ~1024 px).
private struct RecipePhoto: View {
    let image: CGImage

    var body: some View {
        #if os(macOS)
        Image(decorative: image, scale: 1)
            .resizable()
            .scaledToFit()
            .frame(maxHeight: 380)
            .clipShape(.rect(cornerRadius: 12))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        #else
        Image(decorative: image, scale: 1)
            .resizable()
            .scaledToFill()
            .frame(maxWidth: .infinity, minHeight: 200, maxHeight: 280)
            .clipped()
            .listRowInsets(EdgeInsets())
        #endif
    }
}

/// Servings picker. iPhone: the standard stepper. Mac: the standard stepper's arrows are tiny
/// and sit at the far edge, so use large − / + buttons around the count instead.
private struct ServingsStepper: View {
    @Binding var servings: Int
    private let range = 1...99

    var body: some View {
        #if os(macOS)
        HStack(spacing: 14) {
            Button("Fewer Servings", systemImage: "minus") { servings -= 1 }
                .disabled(servings <= range.lowerBound)
            Text("^[\(servings) serving](inflect: true)")
                .font(.title3.platformScaled)
                .monospacedDigit()
                .frame(minWidth: 110)
            Button("More Servings", systemImage: "plus") { servings += 1 }
                .disabled(servings >= range.upperBound)
            Spacer()
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        .controlSize(.large)
        #else
        Stepper(value: $servings, in: range) {
            Text("^[\(servings) serving](inflect: true)")
        }
        #endif
    }
}

#if os(macOS)
/// Mac: the photo as a wide header with the title, summary and times over a soft dark fade.
/// Without a photo, a band in the app's aubergine instead.
private struct MacRecipeHeader: View {
    let recipe: Recipe
    let image: CGImage?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let image {
                Color.clear
                    .overlay {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .scaledToFill()
                    }
                    .clipped()
                // Darkest behind the text, so the title and summary stay readable on any photo.
                LinearGradient(stops: [
                    .init(color: .clear, location: 0.2),
                    .init(color: .black.opacity(0.45), location: 0.55),
                    .init(color: .black.opacity(0.8), location: 1),
                ], startPoint: .top, endPoint: .bottom)
            } else {
                LinearGradient(colors: [.brandPlum, .brandAubergine],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(recipe.title)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .lineLimit(3)
                if !recipe.summary.isEmpty {
                    Text(recipe.summary)
                        .font(.title3.platformScaled)
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(3)
                }
                MetadataLine(recipe: recipe)
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.3), radius: 6, y: 1)
            .padding(.horizontal, 36)
            .padding(.bottom, 26)
            .frame(maxWidth: 1200, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .frame(height: image == nil ? 230 : 380)
        .frame(maxWidth: .infinity)
    }
}

/// Two columns (a fixed-width leading one beside the rest) when there's room; stacked otherwise.
private struct SideBySide<Leading: View, Trailing: View>: View {
    var threshold: CGFloat = 820
    var leadingWidth: CGFloat = 350
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    @State private var isWide = true

    var body: some View {
        // AnyLayout keeps the children's identity (and state) when switching.
        let layout = isWide
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 36))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 32))
        layout {
            leading
                .frame(width: isWide ? leadingWidth : nil)
            trailing
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Bool.self) { $0.size.width >= threshold } action: { isWide = $0 }
    }
}

/// "Ingredients", "Steps": the Mac recipe's section headings.
private struct MacSectionTitle: View {
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.system(size: 22, weight: .bold, design: .rounded))
            .padding(.bottom, 4)
    }
}
#endif
