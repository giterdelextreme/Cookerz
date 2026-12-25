import CookerzCore
import SwiftUI

/// Small popover menu: a title, then one tappable row per option (title + secondary line).
/// Used for "Which butter?" (ingredient in several groups) and "Which step?" (ingredient in several steps).
struct ChoiceList: View {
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

/// "Prep 10 min · Cook 25 min · vegetarian, quick"
struct MetadataLine: View {
    let recipe: Recipe

    var body: some View {
        let parts = [
            recipe.prepMinutes.map { "Prep \(format($0))" },
            recipe.cookMinutes.map { "Cook \(format($0))" }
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
struct PantryMarker: View {
    let stock: PantryStock

    var body: some View {
        Image(systemName: stock == .notEnough ? "cabinet" : "cabinet.fill")
            .font(.caption.platformScaled)
            .foregroundStyle(stock == .notEnough ? Color.secondary : Color.green)
            .accessibilityLabel(stock == .notEnough ? Text("In pantry, not enough") : Text("In pantry"))
    }
}

/// Servings picker. iPhone: the standard stepper. Mac: the standard stepper's arrows are tiny
/// and sit at the far edge, so use large − / + buttons around the count instead.
struct ServingsStepper: View {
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

/// The servings stepper, plus "Save as N Servings" once the count differs from the stored one.
struct ServingsControls: View {
    /// Servings the recipe is written for.
    let stored: Int
    @Binding var targetServings: Int?
    /// Rewrites the recipe at the servings shown.
    let save: () -> Void

    @State private var isConfirmingRewrite = false

    var body: some View {
        ServingsStepper(servings: Binding(
            get: { targetServings ?? stored },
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
                Button("Save Scaled Quantities", action: save)
            } message: {
                Text("The stored quantities are replaced with the scaled, rounded amounts.")
            }
        }
    }
}
