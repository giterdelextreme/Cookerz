import CookerzCore
import SwiftUI

/// The Groceries tab: a searchable list, with + to add lines by hand. Lines are checked off like
/// recipe ingredients (grey, struck through) and slide to the bottom once checked.
struct GroceryListView: View {
    @Environment(AppModel.self) private var model
    @State private var searchText = ""
    @State private var isAddingItems = false
    @State private var isConfirmingClearAll = false
    @State private var isPuttingAway = false
    @State private var isShowingSettings = false

    var body: some View {
        NavigationStack {
            List {
                Group {
                    let sections = sections
                    Section {
                        ForEach(sections.toBuy, id: \.item.id) { row($0) }
                    }
                    if !sections.inPantry.isEmpty {
                        Section("Already in Pantry") {
                            ForEach(sections.inPantry, id: \.item.id) { row($0) }
                        }
                    }
                    if !sections.checked.isEmpty {
                        Section {
                            ForEach(sections.checked, id: \.item.id) { row($0) }
                        }
                    }
                    if model.groceries.items.isEmpty {
                        ContentUnavailableView(
                            "No Groceries",
                            systemImage: "cart",
                            description: Text("Add a recipe from its detail screen, or tap + to add an item.")
                        )
                        .frame(maxWidth: .infinity) // centred on the Mac too
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    } else if sections.toBuy.isEmpty, sections.inPantry.isEmpty, sections.checked.isEmpty {
                        ContentUnavailableView.search(text: searchText)
                            .frame(maxWidth: .infinity)
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                    }
                }
                .listRowFont()
            }
            .macFullWidthList()
            .navigationTitle("Groceries")
            .refreshable { await model.syncFromDisk() }
            .searchable(text: $searchText, prompt: "Search Groceries")
            .toolbar {
                #if os(macOS)
                // Mac: + and one ••• menu; Keep Awake is in the View menu, Settings is ⌘,.
                ToolbarItem(placement: .primaryAction) {
                    Button("Add Item", systemImage: "plus") { isAddingItems = true }
                        .help("Add items to the list")
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Put Away", systemImage: "cabinet") { isPuttingAway = true }
                            .disabled(!model.groceries.items.contains(where: \.isChecked))
                        Button("Clear Checked", systemImage: "checkmark.circle.badge.xmark") {
                            withAnimation { model.removeCheckedGroceries() }
                        }
                        .disabled(!model.groceries.items.contains(where: \.isChecked))
                        Menu("Remove Recipe", systemImage: "minus.circle") {
                            ForEach(model.groceries.sourceRecipes, id: \.id) { source in
                                Button(source.title) {
                                    withAnimation { model.removeGroceries(fromRecipe: source.id) }
                                }
                            }
                        }
                        .disabled(model.groceries.sourceRecipes.isEmpty)
                        Divider()
                        Button("Clear All", systemImage: "trash", role: .destructive) {
                            isConfirmingClearAll = true
                        }
                        .disabled(model.groceries.items.isEmpty)
                    }
                    .menuIndicator(.hidden)
                }
                #else
                ToolbarItem(placement: .primaryAction) {
                    Button("Add Item", systemImage: "plus") { isAddingItems = true }
                }
                KeepAwakeToolbarItem()
                ToolbarItem(placement: .secondaryAction) {
                    Button("Put Away", systemImage: "cabinet") { isPuttingAway = true }
                        .disabled(!model.groceries.items.contains(where: \.isChecked))
                }
                ToolbarItem(placement: .secondaryAction) {
                    Button("Clear Checked", systemImage: "checkmark.circle.badge.xmark") {
                        withAnimation { model.removeCheckedGroceries() }
                    }
                    .disabled(!model.groceries.items.contains(where: \.isChecked))
                }
                ToolbarItem(placement: .secondaryAction) {
                    Menu("Remove Recipe", systemImage: "minus.circle") {
                        ForEach(model.groceries.sourceRecipes, id: \.id) { source in
                            Button(source.title) {
                                withAnimation { model.removeGroceries(fromRecipe: source.id) }
                            }
                        }
                    }
                    .disabled(model.groceries.sourceRecipes.isEmpty)
                }
                ToolbarItem(placement: .secondaryAction) {
                    Button("Clear All", systemImage: "trash", role: .destructive) {
                        isConfirmingClearAll = true
                    }
                    .disabled(model.groceries.items.isEmpty)
                }
                SettingsToolbarItem(isPresented: $isShowingSettings)
                #endif
            }
            .sheet(isPresented: $isShowingSettings) {
                SettingsView()
            }
            .sheet(isPresented: $isAddingItems) {
                AddGroceryItemsSheet()
                    .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $isPuttingAway) {
                PutAwaySheet(items: model.groceries.displayOrder.filter(\.isChecked), pantry: model.pantry)
            }
            // "Clear All" lives in the overflow menu, which closes when tapped: present from the screen.
            .confirmDeletion(
                String(localized: "Clear the whole grocery list?"),
                isPresented: $isConfirmingClearAll,
                actionTitle: String(localized: "Clear All")
            ) {
                withAnimation { model.removeAllGroceries() }
            }
        }
    }

    /// Lines still to buy, lines the pantry fully covers, then checked lines; each with its pantry need
    /// (worked out once per render, from the full need minus the pantry). Only lines matching the search.
    private var sections: GrocerySections {
        let rows = model.groceries.displayOrder
            .filter { searchText.isEmpty || $0.name.localizedStandardContains(searchText) }
            .map { NeededItem(item: $0, need: $0.need(given: model.pantry)) }
        return GrocerySections(
            toBuy: rows.filter { !$0.item.isChecked && !$0.need.isCovered },
            inPantry: rows.filter { !$0.item.isChecked && $0.need.isCovered },
            checked: rows.filter(\.item.isChecked)
        )
    }

    private func row(_ row: NeededItem) -> some View {
        GroceryRow(item: row.item, need: row.need) { model.toggleGrocery(row.item.id) }
            .swipeActions {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    withAnimation { model.removeGrocery(row.item.id) }
                }
            }
    }
}

/// The grocery list split into its three sections.
private struct GrocerySections {
    /// Still to buy (the pantry doesn't cover them).
    var toBuy: [NeededItem]
    /// Unchecked, but the pantry already has enough.
    var inPantry: [NeededItem]
    var checked: [NeededItem]
}

/// Quick entry for hand-typed lines: the keyboard stays up so several can be typed in a row,
/// and the ones added so far are listed underneath. Submitting an empty field closes the sheet.
private struct AddGroceryItemsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var newItem = ""
    @State private var added: [String] = []
    @FocusState private var isFocused: Bool

    var body: some View {
        SheetNavigationStack {
            Form {
                Section {
                    TextField("Item, e.g. 2 lemons", text: $newItem)
                        .focused($isFocused)
                        .submitLabel(.next)
                        .onSubmit(addItem)
                }
                if !added.isEmpty {
                    Section("Added") {
                        ForEach(Array(added.enumerated()), id: \.offset) { _, line in
                            Label(line, systemImage: "checkmark")
                        }
                    }
                }
            }
            .listRowFont()
            .navigationTitle("Add Items")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        // A line typed but not yet submitted is kept, not lost.
                        _ = model.addGroceryItem(newItem)
                        dismiss()
                    }
                }
            }
            .onAppear { isFocused = true }
        }
    }

    /// Adds the typed line and keeps the keyboard up for the next one.
    private func addItem() {
        let line = newItem.trimmingCharacters(in: .whitespacesAndNewlines)
        if model.addGroceryItem(newItem) {
            withAnimation { added.insert(line, at: 0) }
            newItem = ""
            isFocused = true
        } else {
            dismiss()
        }
    }
}

private struct NeededItem {
    let item: GroceryItem
    let need: GroceryNeed
}

/// One grocery line: check button, "500 g flour" (minus what the pantry has), the recipes it's for
/// underneath, and a pantry note with a cabinet marker when the pantry covers some or all of it.
private struct GroceryRow: View {
    let item: GroceryItem
    let need: GroceryNeed
    let toggle: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            CheckButton(isOn: item.isChecked, action: toggle)
            VStack(alignment: .leading, spacing: 2) {
                Text(line)
                    .foregroundStyle(item.isChecked ? .secondary : .primary)
                if let sources {
                    Text(sources)
                        .font(.caption.platformScaled)
                        .foregroundStyle(.secondary)
                }
                if let pantryNote {
                    Text(pantryNote)
                        .font(.caption.platformScaled)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if need != .notInPantry {
                Image(systemName: need.isCovered ? "cabinet.fill" : "cabinet")
                    .font(.caption.platformScaled)
                    .foregroundStyle(need.isCovered ? Color.green : Color.secondary)
                    .accessibilityHidden(true) // the pantry note says it
            }
        }
        // The whole row toggles, not just the circle.
        .contentShape(.rect)
        .onTapGesture { withAnimation { toggle() } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(item.isChecked ? Text("Checked") : Text("Not checked"))
        .accessibilityAction { withAnimation { toggle() } }
    }

    /// "500 g flour" or "onion ×2", struck through when checked (same look as a checked recipe ingredient).
    private var line: AttributedString {
        var line = AttributedString(item.label(need))
        if item.isChecked { line.strikethroughStyle = .single }
        if need.isCovered { line.foregroundColor = .secondary }
        return line
    }

    /// What the pantry changes about this line: "Need 2 · you have 1", "You have 3",
    /// or a reminder to check when the amounts can't be compared.
    private var pantryNote: String? {
        let have = need.have
        switch need {
        case .notInPantry:
            return nil
        case .covered:
            return have.map { String(localized: "You have \($0)") } ?? String(localized: "In your pantry")
        case .partly:
            let total = item.amount() ?? ""
            return have.map { String(localized: "Need \(total) · you have \($0)") }
                ?? String(localized: "Need \(total)")
        case .checkAmount:
            return have.map { String(localized: "In pantry (\($0)) · check the amount") }
                ?? String(localized: "In pantry · check the amount")
        }
    }

    /// Which recipes need this line. When several did, each one's share is shown:
    /// "Cake (200 g), Bread (300 g)". `nil` for lines typed by hand.
    private var sources: String? {
        let recipeIDs = item.contributions.compactMap(\.recipeID).reduce(into: [UUID]()) { ids, id in
            if !ids.contains(id) { ids.append(id) }
        }
        guard recipeIDs.count > 1 else { return item.recipeTitles.first }
        return recipeIDs.map { id in
            // This recipe's contributions alone, summed the same way as the whole line.
            let share = GroceryItem(name: item.name, contributions: item.contributions.filter { $0.recipeID == id })
            let title = share.contributions.first?.recipeTitle ?? ""
            return share.amount().map { "\(title) (\($0))" } ?? title
        }
        .formatted(.list(type: .and, width: .narrow))
    }
}

#Preview {
    GroceryListView()
        .environment(AppModel(library: nil))
        .environment(KeepAwake())
}
