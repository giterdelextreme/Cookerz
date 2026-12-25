#if os(macOS)
import CookerzCore
import SwiftUI

/// Mac: a photo header the width of the window, then the ingredients in a card beside the
/// steps (stacked when the window is narrow). The body is capped so lines stay readable.
struct MacRecipeDetail: View {
    /// The recipe as stored: title, summary, times and source.
    let recipe: Recipe
    let image: CGImage?
    let servings: ServingsControls?
    let rows: DetailRowContext

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                MacRecipeHeader(recipe: recipe, image: image)

                VStack(alignment: .leading, spacing: 32) {
                    SideBySide {
                        ingredients
                    } trailing: {
                        steps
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

    /// Servings and every ingredient group, in a soft rounded card.
    private var ingredients: some View {
        let shown = rows.shown
        return VStack(alignment: .leading, spacing: 20) {
            MacSectionTitle("Ingredients")
            if let servings {
                VStack(alignment: .leading, spacing: 8) {
                    servings
                }
            }
            ForEach(Array(shown.ingredientGroups.enumerated()), id: \.offset) { groupIndex, group in
                if !group.ingredients.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        // A lone unnamed group needs no heading under "Ingredients".
                        if shown.ingredientGroups.count > 1 || group.isNamed {
                            Text(group.displayTitle)
                                .font(.subheadline.platformScaled.weight(.semibold))
                                .foregroundStyle(.tint)
                                .textCase(.uppercase)
                                .padding(.bottom, 4)
                        }
                        ForEach(Array(group.ingredients.enumerated()), id: \.offset) { index, ingredient in
                            let ref = IngredientRef(group: groupIndex, index: index)
                            DetailIngredientRow(ingredient: ingredient, ref: ref, context: rows)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.vertical, 5)
                                .padding(.horizontal, 8)
                                .background(
                                    rows.background(for: .ingredient(ref)) ?? .clear,
                                    in: .rect(cornerRadius: 8)
                                )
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

    @ViewBuilder private var steps: some View {
        let shown = rows.shown
        if !shown.steps.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                MacSectionTitle("Steps")
                ForEach(shown.steps.indices, id: \.self) { index in
                    DetailStepRow(index: index, context: rows)
                        // Wrap long steps instead of truncating them to one line.
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(rows.background(for: .step(index)) ?? .clear, in: .rect(cornerRadius: 10))
                        .id(DetailAnchor.step(index))
                    if index < shown.steps.count - 1 {
                        Divider().padding(.leading, 44)
                    }
                }
            }
        }
    }
}

/// Mac: the photo as a wide header with the title, summary and times over a soft dark fade.
/// Without a photo, a band in the app's aubergine instead.
struct MacRecipeHeader: View {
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
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.2),
                        .init(color: .black.opacity(0.45), location: 0.55),
                        .init(color: .black.opacity(0.8), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                LinearGradient(
                    colors: [.brandPlum, .brandAubergine],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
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
struct SideBySide<Leading: View, Trailing: View>: View {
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
struct MacSectionTitle: View {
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
