//
//  CookerzApp.swift
//  cookerz
//
//  Created by Alan Wicht on 13.12.2026.
//

import SwiftUI

@main
struct CookerzApp: App {
    @State private var model = AppModel.makeDefault()
    @State private var keepAwake = KeepAwake()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
                .environment(keepAwake)
                #if os(macOS)
                .frame(minWidth: 760, minHeight: 520)
                #endif
                // Pick up changes made on other devices whenever the app comes back.
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        Task { await model.syncFromDisk() }
                        Task { await model.importSharedLinks() }
                    }
                }
                // Links shared from Safari & co. while the app wasn't running.
                .task { await model.importSharedLinks() }
        }
        #if os(macOS)
        .defaultSize(width: 1180, height: 780)
        .commands {
            // View menu: the Mac has no pull-to-refresh, and keep-awake gets a shortcut.
            CommandGroup(after: .toolbar) {
                Toggle(KeepAwake.title, isOn: $keepAwake.isOn)
                    .keyboardShortcut("k", modifiers: [.command, .shift])
                Button("Refresh") { Task { await model.syncFromDisk() } }
                    .keyboardShortcut("r")
                Divider()
            }
        }
        #endif

        #if os(macOS)
        Settings {
            SettingsView()
                .environment(model)
                // Mac text is small by default (13 pt); make it a little larger.
                .font(.platformBody)
        }
        #endif
    }
}
