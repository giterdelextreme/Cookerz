import SwiftUI

extension View {
    /// Asks before something is deleted, with the same look everywhere: a title, an optional
    /// message, a red action button and Cancel.
    ///
    /// Attach it to the view that triggered the delete (the swiped or right-clicked row, or the
    /// button), so on iPad and Mac the prompt points at the spot the user acted on. Toolbar
    /// overflow-menu items are the exception: the menu is gone once tapped, so attach those to the screen.
    func confirmDeletion(
        _ title: String,
        isPresented: Binding<Bool>,
        actionTitle: String = String(localized: "Delete"),
        message: String? = nil,
        perform delete: @escaping () -> Void
    ) -> some View {
        confirmationDialog(title, isPresented: isPresented, titleVisibility: .visible) {
            Button(actionTitle, role: .destructive, action: delete)
            Button("Cancel", role: .cancel) {}
        } message: {
            if let message {
                Text(message)
            }
        }
    }
}
