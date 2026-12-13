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

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
        }
    }
}
