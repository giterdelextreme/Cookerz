import CookerzCore
import SwiftUI

/// One list row: thumbnail, title (with a pin when pinned), total time.
struct RecipeRow: View {
    let row: RecipeSummary
    var isPinned = false

    var body: some View {
        HStack(spacing: 12) {
            RecipeThumbnail(id: row.id, version: row.updatedAt, size: 56)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption.platformScaled)
                            .foregroundStyle(Color.highlight)
                            .accessibilityLabel("Pinned")
                    }
                    Text(row.title)
                        .font(.headline.platformScaled)
                        .lineLimit(2)
                        #if os(iOS)
                        .stackRowSeparatorLeading()
                        #endif
                }
                if let minutes = row.totalMinutes {
                    let time = Duration.seconds(minutes * 60)
                        .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
                    Label(time, systemImage: "clock")
                        .font(.subheadline.platformScaled)
                        .foregroundStyle(.secondary)
                        #if os(iOS)
                        // Like a list row's, whose separator starts under the time's text.
                        .labelStyle(SeparatorUnderTitleLabelStyle())
                        #endif
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Lazily loaded, cached thumbnail with a placeholder.
struct RecipeThumbnail: View {
    let id: UUID
    /// Changes when the recipe is saved, so an edited photo reloads.
    let version: Date
    let size: CGFloat

    @Environment(AppModel.self) private var model
    @Environment(\.displayScale) private var displayScale
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "fork.knife")
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: 10))
        .accessibilityHidden(true)
        .task(id: version) {
            image = await model.thumbnail(for: id, maxPixelSize: Int((size * displayScale).rounded(.up)))
        }
    }
}

#if os(iOS)
/// A label laid out like one in a list row (wider icon column), whose title, not its icon,
/// marks where the row's separator starts.
private struct SeparatorUnderTitleLabelStyle: LabelStyle {
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth = 23
    @ScaledMetric(relativeTo: .subheadline) private var spacing = 18

    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: spacing) {
            configuration.icon
                .frame(width: iconWidth)
            configuration.title
                .stackRowSeparatorLeading()
        }
    }
}
#endif
