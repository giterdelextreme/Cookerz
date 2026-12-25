import CookerzCore
import SwiftUI

/// After shopping: moves checked grocery lines into the pantry. Each line becomes a pack of the
/// matching pantry item (or a new item), with the amount bought and an optional expiry date.
/// Lines left unselected stay on the grocery list. Lines typed by hand that match no pantry item
/// (laundry detergent, dish soap…) start unselected.
struct PutAwaySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var lines: [Line]

    struct Line: Identifiable {
        let id: GroceryItem.ID
        var name: String
        /// Existing pantry item it will be added to; `nil` creates a new item.
        var target: String?
        var include = true
        var quantity: Double?
        var unit: String?
        var expiresOn: PantryDay?
    }

    init(items: [GroceryItem], pantry: Pantry) {
        _lines = State(initialValue: items.map { item in
            // What was bought: the need minus the pantry. Lines needing several kinds of units
            // ("100 g + 2 tbsp") keep the first; it can be edited.
            let amount = (item.need(given: pantry).toBuy ?? item.totals).first
            let product = pantry.product(matching: item.name)
            return Line(
                id: item.id,
                name: item.name,
                target: product?.name,
                // Typed by hand and unknown to the pantry: likely non-food (detergent, soap…), so off by default.
                include: !(item.isManual && product == nil),
                quantity: amount?.quantity,
                unit: amount?.unit,
                // The item's usual shelf life, else a week: easy to adjust, or switch off for non-perishables.
                expiresOn: AddPackSheet.suggestedExpiry(for: product) ?? PantryDay.today().adding(days: 7)
            )
        })
    }

    var body: some View {
        SheetNavigationStack {
            Form {
                ForEach($lines) { $line in
                    Section {
                        Toggle(isOn: $line.include.animation()) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(line.name)
                                Text(line.target.map { "→ \($0)" } ?? String(localized: "New pantry item"))
                                    .font(.caption.platformScaled)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if line.include {
                            AmountFields(quantity: $line.quantity, unit: $line.unit.orEmpty)
                            OptionalDayPicker(
                                title: "Expires",
                                day: $line.expiresOn,
                                defaultDay: PantryDay.today().adding(days: 7)
                            )
                        }
                    }
                }
            }
            .navigationTitle("Put Away")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Put Away") { putAway() }
                        .disabled(!lines.contains(where: \.include))
                }
            }
        }
    }

    private func putAway() {
        let chosen = lines.filter(\.include).map { line in
            PutAwayLine(
                groceryID: line.id,
                name: line.name,
                quantity: line.quantity,
                unit: line.unit.nonBlank,
                expiresOn: line.expiresOn
            )
        }
        withAnimation { model.putAway(chosen) }
        dismiss()
    }
}
