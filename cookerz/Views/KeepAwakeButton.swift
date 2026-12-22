import SwiftUI

/// Toolbar toggle that keeps the Mac (or the iPhone screen) awake while cooking.
/// The cup fills while it's on.
struct KeepAwakeToolbarItem: ToolbarContent {
    @Environment(KeepAwake.self) private var keepAwake

    var body: some ToolbarContent {
        @Bindable var keepAwake = keepAwake
        ToolbarItem(placement: .primaryAction) {
            Toggle(isOn: $keepAwake.isOn) {
                Label(KeepAwake.title,
                      systemImage: keepAwake.isOn ? "cup.and.heat.waves.fill" : "cup.and.heat.waves")
            }
            .toggleStyle(.button)
            .help(keepAwake.isOn ? "Keeping the device awake. Click to allow sleep again."
                                 : "Keep the device from going to sleep while you cook")
        }
    }
}
