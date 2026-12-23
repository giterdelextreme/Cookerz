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
    @State private var tab = AppTab.recipes

    private enum AppTab: Hashable {
        case recipes, groceries, pantry
    }

    var body: some View {
        TabView(selection: $tab) {
            Tab("Recipes", systemImage: "book", value: .recipes) {
                RecipeListView()
                    .safeAreaInset(edge: .bottom, spacing: 0) { TimerTray() }
            }
            Tab("Groceries", systemImage: "cart", value: .groceries) {
                GroceryListView()
                    .safeAreaInset(edge: .bottom, spacing: 0) { TimerTray() }
            }
            .badge(model.groceries.toBuyCount(given: model.pantry))
            Tab("Pantry", systemImage: "cabinet", value: .pantry) {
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
        // A shared link was imported, or needs attention: both are handled on the Recipes tab.
        .onChange(of: model.sharedRecipeToOpen) { _, id in
            if id != nil { tab = .recipes }
        }
        .onChange(of: model.failedSharedLinks) { _, links in
            if !links.isEmpty { tab = .recipes }
        }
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
