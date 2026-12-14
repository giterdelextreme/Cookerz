//
//  cookerzApp.swift
//  cookerz
//
//  Created by Alan Wicht on 13.12.2026.
//

import SwiftUI

@main
struct cookerzApp: App {
    @State private var model = AppModel.makeDefault()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
                // Pick up changes made on other devices whenever the app comes back.
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { Task { await model.syncFromDisk() } }
                }
        }
    }
}
