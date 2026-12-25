#if os(iOS)
import SwiftUI

// The iPhone recipe list is a stack, not a `List` (see `RecipeListView`), so its rows draw
// what a plain list row would: insets, chevron, separator and the pressed highlight.

/// Where a row's separator starts, like a list's: under the text the row marks with
/// `stackRowSeparatorLeading()` (the last one marked wins), or at the row's leading edge.
private struct SeparatorLeadingKey: PreferenceKey {
    static let defaultValue: Anchor<CGPoint>? = nil

    static func reduce(value: inout Anchor<CGPoint>?, nextValue: () -> Anchor<CGPoint>?) {
        value = nextValue() ?? value
    }
}

extension View {
    /// Starts the row's separator at this view's leading edge.
    func stackRowSeparatorLeading() -> some View {
        anchorPreference(key: SeparatorLeadingKey.self, value: .leading) { $0 }
    }

    /// A plain list row's insets and full-width background.
    fileprivate func stackRowInsets(separator: Bool, background: some ShapeStyle) -> some View {
        padding(.vertical, StackListMetrics.verticalInset)
            .overlayPreferenceValue(SeparatorLeadingKey.self, alignment: .bottom) { anchor in
                if separator {
                    GeometryReader { proxy in
                        Divider()
                            .padding(.leading, anchor.map { proxy[$0].x } ?? 0)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                }
            }
            .padding(.horizontal, StackListMetrics.horizontalInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .background(background)
    }

    /// A row that isn't a button (heading, filter), inset like a plain list row.
    func stackListRow() -> some View {
        stackRowInsets(separator: false, background: Color(.systemBackground))
    }
}

private enum StackListMetrics {
    static let verticalInset: CGFloat = 15
    static let horizontalInset: CGFloat = 16
}

/// A navigation row: the label, a chevron, the separator below, and the gray highlight while pressed.
struct StackListRowStyle: ButtonStyle {
    var showsSeparator = true

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.forward")
                .font(.body.weight(.semibold))
                .imageScale(.small)
                .foregroundStyle(.tertiary)
        }
        .stackRowInsets(
            separator: showsSeparator,
            background: configuration.isPressed ? Color(.systemFill) : Color(.systemBackground)
        )
    }
}
#endif
