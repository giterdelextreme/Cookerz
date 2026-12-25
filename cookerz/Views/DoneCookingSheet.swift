import CookerzCore
import SwiftUI

/// After cooking: reviews what to take out of the pantry, then subtracts it and clears the
/// recipe's checkmarks. Amounts are those shown (scaled). Ingredients whose units can't be
/// compared with the pantry's start unselected; entering a comparable amount fixes that.
struct DoneCookingSheet: View {
    /// The recipe as displayed (already scaled).
    let recipe: Recipe

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [Row]

    struct Row: Identifiable {
        var deduction: PantryDeduction
        var include: Bool
        var id: UUID { deduction.id }
    }

    init(recipe: Recipe, pantry: Pantry) {
        self.recipe = recipe
        _rows = State(initialValue: pantry.deductionPlan(for: recipe.ingredients).map { deduction in
            let comparable = deduction.quantity != nil
                && pantry.product(id: deduction.productID)?.available(in: deduction.unit) != nil
            return Row(deduction: deduction, include: comparable)
        })
    }

    var body: some View {
        SheetNavigationStack {
            Form {
                if rows.isEmpty {
                    ContentUnavailableView(
                        "Nothing From Your Pantry",
                        systemImage: "cabinet",
                        description: Text("""
                            None of this recipe's ingredients are in your pantry. \
                            Finishing clears the checkmarks.
                            """)
                    )
                } else {
                    Section {
                        ForEach($rows) { $row in
                            DeductionRow(row: $row, product: model.pantry.product(id: row.deduction.productID))
                        }
                    } footer: {
                        Text("Uncheck what you didn't use, or change the amounts. Packs expiring first are used first.")
                    }
                }
            }
            .navigationTitle("Done Cooking")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Finish") { finish() }
                }
            }
        }
    }

    private func finish() {
        let deductions = rows.filter(\.include).map { row in
            var deduction = row.deduction
            deduction.unit = deduction.unit.nonBlank
            return deduction
        }
        model.finishCooking(recipeID: recipe.id, deductions: deductions)
        dismiss()
    }
}

/// "Flour — you have 1.2 kg, leaves 800 g", with editable amount when selected.
private struct DeductionRow: View {
    @Binding var row: DoneCookingSheet.Row
    let product: PantryProduct?

    var body: some View {
        Toggle(isOn: $row.include.animation()) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.deduction.ingredientName)
                Text(detail)
                    .font(.caption.platformScaled)
                    .foregroundStyle(isComparable || !row.include ? Color.secondary : Color.orange)
            }
        }
        if row.include {
            AmountFields(quantity: $row.deduction.quantity, unit: $row.deduction.unit.orEmpty)
        }
    }

    private var isComparable: Bool {
        row.deduction.quantity != nil && product?.available(in: row.deduction.unit.nonBlank) != nil
    }

    private var detail: String {
        guard let product else { return "" }
        let have = product.amount() ?? String(localized: "some")
        guard row.include else { return String(localized: "\(product.name): you have \(have)") }
        guard isComparable else {
            return String(localized: "\(product.name): you have \(have). Enter an amount in a matching unit.")
        }
        var after = Pantry(products: [product])
        var deduction = row.deduction
        deduction.unit = deduction.unit.nonBlank
        after.apply([deduction])
        let left = after.products.first.flatMap { $0.hasStock ? $0.amount() : nil } ?? String(localized: "none")
        return String(localized: "\(product.name): \(have) → \(left)")
    }
}
