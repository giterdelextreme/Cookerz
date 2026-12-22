//
//  ContentView.swift
//  cookerz
//
//  Created by Alan Wicht on 13.12.2026.
//

import CookerzCore
import SwiftUI

/// Root view: Recipes, Groceries and Pantry tabs (a sidebar on the Mac), each with the cooking timer tray, and app-wide error alerts.
struct ContentView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        TabView {
            Tab("Recipes", systemImage: "book") {
                RecipeListView()
                    .safeAreaInset(edge: .bottom, spacing: 0) { TimerTray() }
            }
            Tab("Groceries", systemImage: "cart") {
                GroceryListView()
                    .safeAreaInset(edge: .bottom, spacing: 0) { TimerTray() }
            }
            .badge(model.groceries.uncheckedCount)
            Tab("Pantry", systemImage: "cabinet") {
                PantryListView()
                    .safeAreaInset(edge: .bottom, spacing: 0) { TimerTray() }
            }
            // Expired or expiring within the reminder window.
            .badge(model.pantry.expiring(warningDays: model.pantryReminders.leadDays).count)
        }
        // Mac: the tabs become a sidebar, like Mail or Notes (iPhone keeps its tab bar).
        .tabViewStyle(.sidebarAdaptable)
        #if os(iOS)
        // Loads the keyboard just after launch so the first tap into a field doesn't freeze.
        .background(KeyboardWarmup().frame(width: 0, height: 0))
        #endif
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
        .environment(KeepAwake())
}
