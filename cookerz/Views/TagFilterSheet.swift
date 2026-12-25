import SwiftUI

/// Tag multi-select. A recipe must have **all** selected tags.
struct TagFilterSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetNavigationStack {
            List(model.availableTags, id: \.self) { tag in
                let isSelected = model.selectedTags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
                Button {
                    if isSelected {
                        model.selectedTags = model.selectedTags
                            .filter { $0.caseInsensitiveCompare(tag) != .orderedSame }
                    } else {
                        model.selectedTags.insert(tag)
                    }
                } label: {
                    HStack {
                        Text(tag)
                            .foregroundStyle(.primary)
                        Spacer()
                        if isSelected {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                        }
                    }
                }
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .listRowFont()
            }
            .navigationTitle("Filter by Tags")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear") { model.selectedTags = [] }
                        .disabled(model.selectedTags.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
