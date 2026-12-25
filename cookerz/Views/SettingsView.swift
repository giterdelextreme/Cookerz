import SwiftUI
import UniformTypeIdentifiers

/// "Settings" entry (gear icon) in every tab's overflow menu; opens `SettingsView`.
struct SettingsToolbarItem: ToolbarContent {
    @Binding var isPresented: Bool

    var body: some ToolbarContent {
        #if os(macOS)
        // Settings is its own window on the Mac (also Cookerz ▸ Settings…, ⌘,).
        ToolbarItem(placement: .primaryAction) {
            SettingsLink {
                Label("Settings", systemImage: "gearshape")
            }
            .help("Settings")
        }
        #else
        ToolbarItem(placement: .secondaryAction) {
            Button("Settings", systemImage: "gearshape") { isPresented = true }
        }
        #endif
    }
}

/// Where the data lives: on this device, or in an iCloud Drive folder (possibly shared).
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isPickingFolder = false
    @State private var isConfirmingStop = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Location") {
                        Text(model.folderURL?.lastPathComponent ?? "This Device")
                    }
                    if let problem = model.folderProblem {
                        Label(problem, systemImage: "exclamationmark.icloud")
                            .foregroundStyle(.orange)
                    }
                    if model.isSwitchingStorage {
                        HStack {
                            ProgressView()
                            Text("Copying recipes, groceries and pantry…")
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Storage")
                } footer: {
                    Text("""
                        Pick a folder in iCloud Drive to use the same recipes, grocery list and pantry \
                        on all your devices. To share with someone, share that folder from the Files app, \
                        then pick it in Cookerz on their device.
                        """)
                }

                Section {
                    Button(model.folderURL == nil ? "Choose iCloud Folder…" : "Change iCloud Folder…",
                           systemImage: "folder.badge.gearshape") {
                        isPickingFolder = true
                    }
                    if model.folderURL != nil || model.folderProblem != nil {
                        Button("Stop Using iCloud Folder", systemImage: "icloud.slash", role: .destructive) {
                            isConfirmingStop = true
                        }
                        // On the button, so the prompt appears where it was tapped.
                        .confirmDeletion(
                            String(localized: "Stop using the iCloud folder?"),
                            isPresented: $isConfirmingStop,
                            actionTitle: String(localized: "Stop Using Folder"),
                            message: String(localized: """
                                Its recipes, groceries and pantry are copied to this device first. \
                                The folder itself is not changed, and other devices keep using it.
                                """)
                        ) {
                            Task { await model.useLocal() }
                        }
                    }
                }
                .disabled(model.isSwitchingStorage)

                Section("Sync") {
                    Button {
                        Task { await model.syncFromDisk() }
                    } label: {
                        HStack {
                            Label("Check for Changes", systemImage: "arrow.clockwise")
                            Spacer()
                            if model.isSyncing { ProgressView() }
                        }
                    }
                    .disabled(model.isSyncing || model.isSwitchingStorage)
                    if let lastSynced = model.lastSynced {
                        LabeledContent("Last Checked") {
                            Text(lastSynced, format: .dateTime.hour().minute().second())
                        }
                    }
                    if model.pendingDownloads > 0 {
                        LabeledContent("Still Downloading", value: model.pendingDownloads.formatted())
                    }
                }
            }
            .navigationTitle("Settings")
            #if os(macOS)
            .formStyle(.grouped)
            .frame(width: 460)
            .fixedSize(horizontal: false, vertical: true)
            #else
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            #endif
            .fileImporter(isPresented: $isPickingFolder, allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let url):
                    Task { await model.useFolder(url) }
                case .failure(let error):
                    model.errorMessage = "Could not pick the folder: \(error.localizedDescription)"
                }
            }
        }
    }
}
