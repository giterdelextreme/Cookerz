import SwiftUI

/// The round check-off button used for recipe ingredients and grocery lines:
/// an empty circle, or a filled tinted checkmark when checked.
/// Borderless, so it reacts only to its own tap when it shares a list row with other buttons.
struct CheckButton: View {
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button {
            withAnimation { action() }
        } label: {
            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .imageScale(.large)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
    }
}
