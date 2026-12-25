//
//  ContentView.swift
//  cookerz
//
//  Created by Alan Wicht on 13.12.2026.
//

import CookerzCore
import SwiftUI

/// Root view: Recipes, Groceries and Pantry. iPhone: tabs, each with the cooking timer tray.
/// Mac: a sidebar window like Mail (see `MacRootView`). Also shows app-wide error alerts.
struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var tab = AppTab.recipes

    var body: some View {
        root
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

    @ViewBuilder private var root: some View {
        #if os(macOS)
        MacRootView(tab: $tab)
        #else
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
        // Loads the keyboard just after launch so the first tap into a field doesn't freeze.
        .background(KeyboardWarmup().frame(width: 0, height: 0))
        #endif
    }
}

enum AppTab: Hashable, CaseIterable {
    case recipes, groceries, pantry

    var title: LocalizedStringKey {
        switch self {
        case .recipes: "Recipes"
        case .groceries: "Groceries"
        case .pantry: "Pantry"
        }
    }

    var systemImage: String {
        switch self {
        case .recipes: "book"
        case .groceries: "cart"
        case .pantry: "cabinet"
        }
    }
}

#if os(macOS)
/// Mac window: sidebar | recipe list | recipe for Recipes, and sidebar | list for Groceries and
/// Pantry. Each column owns its toolbar buttons, so they sit above the content they act on.
private struct MacRootView: View {
    @Binding var tab: AppTab
    @Environment(AppModel.self) private var model
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    /// The recipe open in the detail column.
    @State private var recipeSelection: UUID?

    var body: some View {
        // Two split views sharing one sidebar: Groceries and Pantry have no third column.
        switch tab {
        case .recipes:
            NavigationSplitView(columnVisibility: $columnVisibility) {
                sidebar
            } content: {
                RecipeListView(selection: $recipeSelection)
                    .navigationSplitViewColumnWidth(min: 280, ideal: 330, max: 440)
            } detail: {
                NavigationStack {
                    Group {
                        if let recipeSelection {
                            RecipeDetailView(id: recipeSelection) { self.recipeSelection = nil }
                                .id(recipeSelection)
                        } else {
                            ContentUnavailableView(
                                "No Recipe Selected",
                                systemImage: "fork.knife",
                                description: Text("Choose a recipe in the list.")
                            )
                        }
                    }
                    .safeAreaInset(edge: .bottom, spacing: 0) { TimerTray() }
                }
            }
        case .groceries:
            NavigationSplitView(columnVisibility: $columnVisibility) {
                sidebar
            } detail: {
                GroceryListView()
                    .safeAreaInset(edge: .bottom, spacing: 0) { TimerTray() }
            }
        case .pantry:
            NavigationSplitView(columnVisibility: $columnVisibility) {
                sidebar
            } detail: {
                PantryListView()
                    .safeAreaInset(edge: .bottom, spacing: 0) { TimerTray() }
            }
        }
    }

    private var sidebar: some View {
        List(selection: Binding<AppTab?>(get: { tab }, set: { if let new = $0 { tab = new } })) {
            Section {
                ForEach(AppTab.allCases, id: \.self) { item in
                    Label(item.title, systemImage: item.systemImage)
                        .badge(badge(for: item))
                        .tag(item)
                }
            } header: {
                SidebarBrand()
            }
        }
        .font(.platformBody)
        .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
        #if DEBUG
        .safeAreaInset(edge: .bottom) {
            HStack {
                DebugMenu()
                    .menuStyle(.button)
                    .buttonStyle(.borderless)
                    .fixedSize()
                Spacer()
            }
            .padding(12)
        }
        #endif
    }

    private func badge(for item: AppTab) -> Int {
        switch item {
        case .recipes: 0
        case .groceries: model.groceries.toBuyCount(given: model.pantry)
        // Expired or expiring within the reminder window.
        case .pantry: model.pantry.expiring(warningDays: model.pantryReminders.leadDays).count
        }
    }
}

/// The small logo and name at the top of the Mac sidebar.
private struct SidebarBrand: View {
    var body: some View {
        HStack(spacing: 10) {
            // The app's own icon, so the sidebar matches the Dock.
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 30, height: 30)
            Text("Cookerz")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
        }
        .textCase(nil)
        .padding(.bottom, 8)
        .accessibilityElement(children: .combine)
    }
}
#endif

#Preview {
    ContentView()
        .environment(AppModel(library: nil))
        .environment(KeepAwake())
}
