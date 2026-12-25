import CookerzCore
import SwiftUI

/// The Pantry tab: everything at home, soonest-expiring first. Each row is a product whose
/// packs are summed ("1.2 kg"); expired items are red, those expiring soon orange.
struct PantryListView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var searchText = ""
    @State private var filter = PantryFilter.all
    @State private var sheet: PantrySheet?
    @State private var productToDelete: PantryProduct?
    @State private var isShowingSettings = false

    var body: some View {
        NavigationStack {
            List {
                Group {
                    if !model.pantry.products.isEmpty {
                        Section {
                            Picker("Show", selection: $filter) {
                                ForEach(PantryFilter.allCases) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                        }
                    }
                    if filter != .low, searchText.isEmpty, !model.pantry.lowStock.isEmpty {
                        runningLowSection
                    }
                    Section {
                        ForEach(shownProducts) { product in
                            Button { sheet = .edit(product.id) } label: {
                                PantryRow(product: product, warningDays: model.pantryReminders.leadDays)
                            }
                            .foregroundStyle(.primary)
                            #if os(macOS)
                            // A plain row, not a grey push button; the whole row stays clickable.
                            .buttonStyle(.plain)
                            .contentShape(.rect)
                            #endif
                            .swipeActions(edge: .leading) {
                                Button("Add Pack", systemImage: "plus") { sheet = .addPack(product.id) }
                                    .tint(.green)
                            }
                            .swipeActions(edge: .trailing) {
                                Button("Delete", systemImage: "trash") { productToDelete = product }
                                    .tint(.red)
                                Button("Add to Groceries", systemImage: "cart.badge.plus") {
                                    model.addToGroceries([product])
                                }
                                .tint(.blue)
                            }
                            .contextMenu { contextMenu(for: product) }
                            // On the row, so the prompt appears where it was swiped or right-clicked.
                            .confirmDeletion(
                                String(localized: "Delete “\(product.name)”?"),
                                isPresented: Binding(
                                    get: { productToDelete?.id == product.id },
                                    set: { if !$0 { productToDelete = nil } }
                                ),
                                message: String(localized: "This removes the item and all its packs.")
                            ) {
                                withAnimation { model.deletePantryProduct(product.id) }
                            }
                        }
                    }
                    if shownProducts.isEmpty {
                        emptyState
                            .frame(maxWidth: .infinity) // centred on the Mac too
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                    }
                }
                .listRowFont()
            }
            .macFullWidthList()
            .navigationTitle("Pantry")
            .refreshable { await model.syncFromDisk() }
            .searchable(text: $searchText, prompt: "Search Pantry")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add Item", systemImage: "plus") { sheet = .new }
                }
                #if os(macOS)
                // Mac: Keep Awake is in the View menu, Settings is ⌘,.
                ToolbarItem(placement: .primaryAction) {
                    Button("Expiry Reminders", systemImage: "bell") { sheet = .reminders }
                        .help("Expiry reminders")
                }
                #else
                ToolbarItem(placement: .secondaryAction) {
                    Button("Expiry Reminders", systemImage: "bell") { sheet = .reminders }
                }
                KeepAwakeToolbarItem()
                SettingsToolbarItem(isPresented: $isShowingSettings)
                #endif
            }
            .sheet(isPresented: $isShowingSettings) {
                SettingsView()
            }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .new:
                    PantryProductView(original: nil) { self.sheet = .addPack($0) }
                case .edit(let id):
                    if let product = model.pantry.product(id: id) {
                        PantryProductView(original: product)
                    }
                case .addPack(let id):
                    if let product = model.pantry.product(id: id) {
                        AddPackSheet(product: product)
                    }
                case .reminders:
                    PantryRemindersView()
                }
            }
        }
    }

    /// Products matching the search and filter: soonest expiry first, undated next, out of stock last.
    private var shownProducts: [PantryProduct] {
        let today = PantryDay.today()
        let days = model.pantryReminders.leadDays
        return model.pantry.products
            .filter { searchText.isEmpty || $0.name.localizedStandardContains(searchText) }
            .filter { product in
                switch filter {
                case .all: true
                case .expiring: product.expiryStatus(today: today, warningDays: days) != .fresh
                case .low: product.isLowStock
                }
            }
            .sorted { lhs, rhs in
                if lhs.hasStock != rhs.hasStock { return lhs.hasStock }
                switch (lhs.earliestExpiry, rhs.earliestExpiry) {
                case let (lhsExpiry?, rhsExpiry?) where lhsExpiry != rhsExpiry: return lhsExpiry < rhsExpiry
                case (.some, nil): return true
                case (nil, .some): return false
                default: return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
            }
    }

    private var runningLowSection: some View {
        let low = model.pantry.lowStock
        return Section {
            // Items already on the list (unchecked) are skipped.
            Button("Add All to Groceries", systemImage: "cart.badge.plus") { model.addToGroceries(low) }
            Button("Show Them", systemImage: "line.3.horizontal.decrease") {
                withAnimation { filter = .low }
            }
        } header: {
            Text("Running Low")
        } footer: {
            Text(low.map(\.name).formatted(.list(type: .and)))
        }
    }

    @ViewBuilder
    private func contextMenu(for product: PantryProduct) -> some View {
        Button("Add Pack", systemImage: "plus") { sheet = .addPack(product.id) }
        Button("Add to Groceries", systemImage: "cart.badge.plus") { model.addToGroceries([product]) }
        if let url = product.buyURL {
            Button("Buy", systemImage: "bag") { openURL(url) }
        }
        Button("Delete", systemImage: "trash", role: .destructive) { productToDelete = product }
    }

    @ViewBuilder private var emptyState: some View {
        if model.pantry.products.isEmpty {
            ContentUnavailableView(
                "Empty Pantry",
                systemImage: "cabinet",
                description: Text("Add what you have at home with +, or put groceries away from the Groceries tab.")
            )
        } else if !searchText.isEmpty {
            ContentUnavailableView.search(text: searchText)
        } else {
            ContentUnavailableView(filter == .low ? "Nothing Running Low" : "Nothing Expiring Soon",
                                   systemImage: "checkmark.circle")
        }
    }
}

enum PantryFilter: String, CaseIterable, Identifiable {
    case all, expiring, low

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .all: "All"
        case .expiring: "Expiring"
        case .low: "Running Low"
        }
    }
}

/// Which sheet the Pantry tab shows. Switching cases swaps the sheet (e.g. new item → add pack).
private enum PantrySheet: Identifiable, Hashable {
    case new
    case edit(PantryProduct.ID)
    case addPack(PantryProduct.ID)
    case reminders

    var id: Self { self }
}

/// "Flour · 1.2 kg · 2 packs" with the earliest expiry on the right, and how much of it is going bad.
private struct PantryRow: View {
    let product: PantryProduct
    let warningDays: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(product.name)
                        .foregroundStyle(product.hasStock ? .primary : .secondary)
                    if product.isLowStock {
                        Image(systemName: "arrow.down.circle.fill")
                            .foregroundStyle(.orange)
                            .accessibilityLabel("Running low")
                    }
                }
                Text(detail)
                    .font(.caption.platformScaled)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let expiry = product.earliestExpiry {
                VStack(alignment: .trailing, spacing: 2) {
                    ExpiryText(day: expiry, warningDays: warningDays)
                        .font(.callout.platformScaled)
                    // With several packs, say how much is actually going bad.
                    if product.batches.count > 1, let urgent = product.urgentAmount(warningDays: warningDays) {
                        Text(expiry < .today() ? "\(urgent) expired" : "\(urgent) to use")
                            .font(.caption.platformScaled)
                            .foregroundStyle(expiry < .today() ? .red : .orange)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        guard product.hasStock else { return String(localized: "Out of stock") }
        var parts: [String] = []
        if let amount = product.amount() { parts.append(amount) }
        if product.batches.count > 1 { parts.append(String(localized: "\(product.batches.count) packs")) }
        return parts.isEmpty ? String(localized: "In stock") : parts.joined(separator: " · ")
    }
}

/// An expiry date: "Expired Dec 12" in red, "Today" / "Tomorrow" / "In 2 days" in orange, else the date.
struct ExpiryText: View {
    let day: PantryDay
    let warningDays: Int

    var body: some View {
        let today = PantryDay.today()
        switch day.status(today: today, warningDays: warningDays) {
        case .expired:
            Text("Expired \(Self.format(day))").foregroundStyle(.red)
        case .expiringSoon:
            Text(Self.relative(day, today: today)).foregroundStyle(.orange)
        case .fresh:
            Text(Self.format(day)).foregroundStyle(.secondary)
        }
    }

    private static func relative(_ day: PantryDay, today: PantryDay) -> String {
        switch day.days(since: today) {
        case 0: String(localized: "Today")
        case 1: String(localized: "Tomorrow")
        case let days: String(localized: "In \(days) days")
        }
    }

    /// "Dec 16", with the year when it isn't this year.
    static func format(_ day: PantryDay) -> String {
        guard let date = day.date(hour: 12) else { return day.string }
        if day.year == PantryDay.today().year {
            return date.formatted(.dateTime.month(.abbreviated).day())
        }
        return date.formatted(.dateTime.year().month(.abbreviated).day())
    }
}

/// Reminder settings: on/off and how many days ahead.
private struct PantryRemindersView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var reminders = model.pantryReminders
        SheetNavigationStack {
            Form {
                Section {
                    Toggle("Remind Me", isOn: Binding(
                        get: { reminders.isEnabled },
                        set: { enabled in Task { await reminders.setEnabled(enabled) } }
                    ))
                    Stepper(value: $reminders.leadDays, in: 0...30) {
                        LabeledContent("Days Before Expiry", value: reminders.leadDays.formatted())
                    }
                } footer: {
                    Text("""
                        A notification at 9:00 lists what expires. \
                        Items within this many days are also shown in orange.
                        """)
                }
            }
            .navigationTitle("Expiry Reminders")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

#Preview {
    PantryListView()
        .environment(AppModel(library: nil))
        .environment(KeepAwake())
}
