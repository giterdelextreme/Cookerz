//
//  ContentView.swift
//  cookerz
//
//  Created by Alan Wicht on 13.12.2026.
//

import SwiftUI

/// Root view: the recipe list plus app-wide error alerts.
struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        RecipeListView()
            .alert("Something Went Wrong", isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            )) {
                Button("OK") { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
    }
}

#Preview {
    ContentView()
        .environment(AppModel(library: nil))
}
