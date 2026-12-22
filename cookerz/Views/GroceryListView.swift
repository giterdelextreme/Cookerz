import CookerzCore
import SwiftUI

/// The Groceries tab: a field to add lines by hand, then the list. Lines are checked off like
/// recipe ingredients (grey, struck through) and slide to the bottom once checked.
struct GroceryListView: View {
    @Environment(AppModel.self) private var model
    @State private var newItem = ""
    @FocusState private var isAddingItem: Bool
    @State private var isConfirmingClearAll = false
    @State private var isPuttingAway = false
    @State private var isShowingSettings = false

    var body: some View {
        NavigationStack {
            List {
                Group {
                    Section {
                        TextField("Add Item", text: $newItem)
                            .focused($isAddingItem)
                            .submitLabel(.done)
                            .onSubmit(addItem)
                    }
                    Section {
                        ForEach(model.groceries.displayOrder) { item in
                            GroceryRow(item: item) { model.toggleGrocery(item.id) }
                                .swipeActions {
                                    Button("Delete", systemImage: "trash", role: .destructive) {
                                        withAnimation { model.removeGrocery(item.id) }
                                    }
                                }
                        }
                    }
                    if model.groceries.items.isEmpty {
                        ContentUnavailableView(
                            "No Groceries", systemImage: "cart",
                            description: Text("Add a recipe from its detail screen, or type an item above.")
                        )
                        .frame(maxWidth: .infinity) // centred on the Mac too
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                }
                .listRowFont()
            }
            // Mac: centred column of readable width.
            .readableWidth()
            .navigationTitle("Groceries")
            .refreshable { await model.syncFromDisk() }
            .scrollDismissesKeyboard(.immediately)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Put Away", systemImage: "cabinet") { isPuttingAway = true }
                        .disabled(!model.groceries.items.contains(where: \.isChecked))
                }
                ToolbarItem(placement: .primaryAction) {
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
                KeepAwakeToolbarItem()
                SettingsToolbarItem(isPresented: $isShowingSettings)
                ToolbarItem(placement: .keyboard) {
                    Button("Done") { isAddingItem = false }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .sheet(isPresented: $isShowingSettings) {
                SettingsView()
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

    /// Adds the typed line and keeps the keyboard up for the next one.
    /// Submitting an empty field closes the keyboard instead.
    private func addItem() {
        if model.addGroceryItem(newItem) {
            newItem = ""
            isAddingItem = true
        } else {
            isAddingItem = false
        }
    }
}

/// One grocery line: check button, "500 g flour", and the recipes it's for underneath.
private struct GroceryRow: View {
    let item: GroceryItem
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
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // The whole row toggles, not just the circle.
        .contentShape(.rect)
        .onTapGesture { withAnimation { toggle() } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(item.isChecked ? Text("Checked") : Text("Not checked"))
        .accessibilityAction { withAnimation { toggle() } }
    }

    /// "500 g flour", struck through when checked (same look as a checked recipe ingredient).
    private var line: AttributedString {
        var line = AttributedString()
        if let amount = item.amount() { line += AttributedString(amount + " ") }
        line += AttributedString(item.name)
        if item.isChecked { line.strikethroughStyle = .single }
        return line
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
