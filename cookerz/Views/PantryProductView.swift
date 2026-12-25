import CookerzCore
import SwiftUI

/// Create / edit form for a pantry item and its packs. Works on a draft; nothing is saved until Save.
struct PantryProductView: View {
    let original: PantryProduct?
    /// New items only: the user picked an existing product instead of creating a duplicate.
    let onPickExisting: (PantryProduct.ID) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft: PantryProduct
    @State private var linkText: String

    init(original: PantryProduct?, onPickExisting: @escaping (PantryProduct.ID) -> Void = { _ in }) {
        self.original = original
        self.onPickExisting = onPickExisting
        let now = Recipe.timestamp()
        let product = original ?? PantryProduct(name: "", batches: [PantryBatch(addedAt: now)], createdAt: now)
        _draft = State(initialValue: product)
        _linkText = State(initialValue: product.buyURL?.absoluteString ?? "")
    }

    var body: some View {
        SheetNavigationStack {
            Form {
                Section("Item") {
                    TextField("Name", text: $draft.name)
                        .font(.headline.platformScaled)
                    TextField("Notes (brand, pack size…)", text: $draft.notes.orEmpty, axis: .vertical)
                        .lineLimit(1...4)
                }
                if !existingMatches.isEmpty {
                    Section {
                        ForEach(existingMatches) { product in
                            Button { onPickExisting(product.id) } label: {
                                LabeledContent(product.name) {
                                    Label("Add Pack", systemImage: "plus.circle")
                                }
                            }
                        }
                    } header: {
                        Text("Already in Your Pantry")
                    } footer: {
                        Text("Add a pack to an existing item instead of creating a new one.")
                    }
                }
                Section("Buy Link") {
                    TextField("https://…", text: $linkText)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                    if let url = Self.parseURL(linkText) {
                        Link(destination: url) {
                            Label("Open Buy Link", systemImage: "bag")
                        }
                    }
                }
                Section {
                    AmountFields(quantity: $draft.lowStockQuantity, unit: $draft.lowStockUnit.orEmpty)
                } header: {
                    Text("Running Low Below")
                } footer: {
                    Text("Leave empty to never warn. Use the same kind of unit as the packs (e.g. g or kg).")
                }
                ForEach($draft.batches) { $batch in
                    Section {
                        BatchFields(batch: $batch)
                    } header: {
                        HStack {
                            Text("Pack \((draft.batches.firstIndex { $0.id == batch.id } ?? 0) + 1)")
                            Spacer()
                            Button("Remove", role: .destructive) {
                                withAnimation { draft.batches.removeAll { $0.id == batch.id } }
                            }
                            .font(.caption.platformScaled)
                            .textCase(nil)
                        }
                    }
                }
                Section {
                    Button("Add Pack", systemImage: "plus") {
                        withAnimation {
                            let pack = PantryBatch(unit: draft.batches.last?.unit, addedAt: Recipe.timestamp())
                            draft.batches.append(pack)
                        }
                    }
                } footer: {
                    if draft.batches.isEmpty { Text("No packs: the item is out of stock.") }
                }
            }
            .navigationTitle(original == nil ? "New Item" : "Edit Item")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(trimmedName.isEmpty)
                }
            }
        }
    }

    private var trimmedName: String {
        draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// For a new item, existing products whose name contains what's typed (to avoid duplicates).
    private var existingMatches: [PantryProduct] {
        guard original == nil, trimmedName.count >= 2 else { return [] }
        var matches = model.pantry.products.filter { $0.name.localizedStandardContains(trimmedName) }
        if let exact = model.pantry.product(matching: trimmedName), !matches.contains(where: { $0.id == exact.id }) {
            matches.insert(exact, at: 0)
        }
        return Array(matches.prefix(5))
    }

    private func save() {
        var product = draft
        product.name = trimmedName
        product.notes = product.notes.nonBlank
        product.buyURL = Self.parseURL(linkText)
        product.lowStockUnit = product.lowStockUnit.nonBlank
        product.batches = product.batches.map { batch in
            var batch = batch
            batch.unit = batch.unit.nonBlank
            return batch
        }
        model.savePantryProduct(product)
        dismiss()
    }

    /// A web link from what was typed; adds `https://` when the scheme is missing.
    static func parseURL(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        let withScheme = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: withScheme), url.host() != nil else { return nil }
        return url
    }
}

/// Quick restock of an existing item: one pack, pre-filled like the last one.
/// The expiry is guessed from the last dated pack's shelf life.
struct AddPackSheet: View {
    let product: PantryProduct

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var batch: PantryBatch

    init(product: PantryProduct) {
        self.product = product
        let last = product.batches.max { $0.addedAt < $1.addedAt }
        _batch = State(initialValue: PantryBatch(
            quantity: last?.quantity,
            unit: last?.unit,
            expiresOn: Self.suggestedExpiry(for: product),
            addedAt: Recipe.timestamp()
        ))
    }

    /// Today plus the shelf life of the product's newest dated pack (its expiry − the day it was added).
    static func suggestedExpiry(for product: PantryProduct?) -> PantryDay? {
        guard let last = product?.batches.filter({ $0.expiresOn != nil }).max(by: { $0.addedAt < $1.addedAt }),
              let expiry = last.expiresOn else { return nil }
        return PantryDay.today().adding(days: max(0, expiry.days(since: PantryDay(last.addedAt))))
    }

    var body: some View {
        SheetNavigationStack {
            Form {
                Section {
                    BatchFields(batch: $batch)
                } footer: {
                    if let amount = product.amount() {
                        Text("You have \(amount).")
                    }
                }
            }
            .navigationTitle("Add \(product.name)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { add() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func add() {
        // Re-read: the product may have changed since the sheet opened.
        guard var current = model.pantry.product(id: product.id) else { return dismiss() }
        var batch = batch
        batch.unit = batch.unit.nonBlank
        current.batches.append(batch)
        model.savePantryProduct(current)
        dismiss()
    }
}

/// Amount, unit, and optional expiry and opened dates of one pack.
struct BatchFields: View {
    @Binding var batch: PantryBatch

    var body: some View {
        AmountFields(quantity: $batch.quantity, unit: $batch.unit.orEmpty)
        OptionalDayPicker(title: "Expires", day: $batch.expiresOn, defaultDay: PantryDay.today().adding(days: 7))
        OptionalDayPicker(title: "Opened", day: $batch.openedOn, defaultDay: .today())
    }
}

/// "Quantity" and "Unit" side by side.
struct AmountFields: View {
    @Binding var quantity: Double?
    @Binding var unit: String

    var body: some View {
        HStack {
            TextField("Quantity", value: $quantity, format: .number)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
            Divider()
            TextField("Unit (g, ml, jar…)", text: $unit)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
        }
    }
}

/// One row: the title, the date when set, and a switch; off means "no date"
/// (e.g. rice that never gets opened).
struct OptionalDayPicker: View {
    let title: LocalizedStringKey
    @Binding var day: PantryDay?
    let defaultDay: PantryDay

    var body: some View {
        LabeledContent(title) {
            HStack {
                if let current = day {
                    let date = Binding {
                        current.date(hour: 12) ?? .now
                    } set: {
                        day = PantryDay($0)
                    }
                    DatePicker(title, selection: date, displayedComponents: .date)
                        .labelsHidden()
                }
                Toggle(title, isOn: Binding(
                    get: { day != nil },
                    set: { day = $0 ? (day ?? defaultDay) : nil }
                ))
                .labelsHidden()
            }
        }
    }
}

extension Binding where Value == String? {
    /// Edits an optional string as plain text (empty ↔ `nil` is handled when saving).
    var orEmpty: Binding<String> {
        Binding<String>(get: { wrappedValue ?? "" }, set: { wrappedValue = $0 })
    }
}

extension Optional where Wrapped == String {
    /// Trimmed, or `nil` when blank.
    var nonBlank: String? {
        guard let text = self?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}

#Preview {
    PantryProductView(original: nil)
        .environment(AppModel(library: nil))
}
