#if !os(macOS)
import CookerzCore
import SwiftUI

/// iPhone: the recipe as a grouped list (photo banner, servings, ingredient groups, steps, source).
struct RecipeDetailList: View {
    /// The recipe as stored: title, summary, times and source.
    let recipe: Recipe
    let image: CGImage?
    let servings: ServingsControls?
    let rows: DetailRowContext

    var body: some View {
        let shown = rows.shown
        List {
            Group {
                if let image {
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

                if let servings {
                    Section("Servings") {
                        servings
                    }
                }

                ForEach(Array(shown.ingredientGroups.enumerated()), id: \.offset) { groupIndex, group in
                    if !group.ingredients.isEmpty {
                        Section(group.displayTitle) {
                            ForEach(Array(group.ingredients.enumerated()), id: \.offset) { index, ingredient in
                                let ref = IngredientRef(group: groupIndex, index: index)
                                DetailIngredientRow(ingredient: ingredient, ref: ref, context: rows)
                                    .id(DetailAnchor.ingredient(ref))
                                    .listRowBackground(rows.background(for: .ingredient(ref)))
                            }
                        }
                    }
                }

                if !shown.steps.isEmpty {
                    Section("Steps") {
                        ForEach(shown.steps.indices, id: \.self) { index in
                            DetailStepRow(index: index, context: rows)
                                .id(DetailAnchor.step(index))
                                .listRowBackground(rows.background(for: .step(index)))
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
}

/// The recipe photo as a full-bleed banner at the top of the list.
struct RecipePhoto: View {
    let image: CGImage

    var body: some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .scaledToFill()
            .frame(maxWidth: .infinity, minHeight: 200, maxHeight: 280)
            .clipped()
            .listRowInsets(EdgeInsets())
    }
}
#endif
