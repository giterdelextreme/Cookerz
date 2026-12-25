#if DEBUG
import CookerzCore
import SwiftUI

extension AppModel {
    /// Replaces the library with `count` generated recipes and reports how long it took.
    func seedRecipes(count: Int) async -> String {
        guard let library else { return "No library" }
        let clock = ContinuousClock()
        do {
            let elapsed = try await clock.measure {
                try await library.store.deleteAll()
                await library.images?.removeAll()
                try await RecipeGenerator().seed(count: count, into: library)
            }
            thumbnails.removeAll()
            await refresh()
            let seconds = elapsed.formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1)))
            return "Seeded \(count.formatted()) recipes in \(seconds)."
        } catch {
            return "Seeding failed: \(error.localizedDescription)"
        }
    }

    func deleteAllRecipes() async -> String {
        guard let library else { return "No library" }
        do {
            try await library.store.deleteAll()
            try await library.rebuildIndex()
            thumbnails.removeAll()
            await refresh()
            return "All recipes deleted."
        } catch {
            return "Delete failed: \(error.localizedDescription)"
        }
    }

    /// Full rebuild plus a timed search, to compare against Instruments numbers.
    func measureIndex() async -> String {
        guard let library else { return "No library" }
        let clock = ContinuousClock()
        do {
            let rebuild = try await clock.measure { try await library.rebuildIndex() }
            var searches: [Duration] = []
            for query in ["t", "to", "tom", "tomato", "cr", "crème", "pas", "lemon cake"] {
                searches.append(try await clock.measure { _ = try await library.search(query) })
            }
            let average = searches.reduce(.zero, +) / searches.count
            await refresh()
            return """
                \(rows.count.formatted()) recipes
                Index rebuild: \(rebuild.formatted(.units(allowed: [.seconds, .milliseconds], width: .narrow)))
                Avg prefix search: \(average.formatted(.units(allowed: [.milliseconds, .microseconds], width: .narrow)))
                """
        } catch {
            return "Measure failed: \(error.localizedDescription)"
        }
    }
}

/// Debug-only tools: seed fake data, wipe, and quick timings.
struct DebugMenu: View {
    @Environment(AppModel.self) private var model
    @State private var isWorking = false
    @State private var report: String?

    var body: some View {
        Menu("Debug", systemImage: "ladybug") {
            Button("Seed 1,000 Recipes") { run { await model.seedRecipes(count: 1_000) } }
            Button("Seed 10,000 Recipes") { run { await model.seedRecipes(count: 10_000) } }
            Button("Measure Index & Search") { run { await model.measureIndex() } }
            Button("Delete All Recipes", role: .destructive) { run { await model.deleteAllRecipes() } }
        }
        .disabled(isWorking)
        .overlay {
            if isWorking { ProgressView() }
        }
        .alert("Debug", isPresented: Binding(get: { report != nil }, set: { if !$0 { report = nil } })) {
            Button("OK") { report = nil }
        } message: {
            Text(report ?? "")
        }
    }

    private func run(_ action: @escaping () async -> String) {
        isWorking = true
        Task {
            report = await action()
            isWorking = false
        }
    }
}
#endif
