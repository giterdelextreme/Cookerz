import Foundation
import Testing
@testable import CookerzCore

@Suite("Step durations")
struct StepDurationsTests {

    /// Durations found in `text`, as (matched text, seconds, upper seconds).
    private func found(_ text: String) -> [(String, Int, Int?)] {
        StepDurations.matches(in: text).map { (String(text[$0.range]), $0.duration.seconds, $0.duration.upperSeconds) }
    }

    private func single(_ text: String) -> StepDuration? {
        let matches = StepDurations.matches(in: text)
        return matches.count == 1 ? matches[0].duration : nil
    }

    // MARK: English

    @Test(arguments: [
        ("Simmer for 3 minutes.", 180),
        ("Boil for 3 hours", 10_800),
        ("Rest 30 sec", 30),
        ("Wait 45 seconds", 45),
        ("Cook 2 min", 120),
        ("Bake 1 hr", 3600),
        ("Bake 2 hrs", 7200),
        ("Bake for 1.5 hours", 5400),
        ("Bake for 1½ hours", 5400),
        ("Bake for 1 1/2 hours", 5400),
        ("Bake for ½ hour", 1800),
        ("Simmer for five minutes", 300),
        ("Simmer for twelve minutes", 720),
        ("Stir for a minute", 60),
        ("Bake for an hour", 3600),
        ("Bake for half an hour", 1800),
        ("Bake for a half hour", 1800),
        ("Bake for an hour and a half", 5400),
        ("Bake for 1 hour 30 minutes", 5400),
        ("Bake for 2 hours and 15 minutes", 8100),
        ("Bake for 1h30", 5400),
        ("Bake for 1 h 30", 5400),
        ("Cook 5 minutes 30 seconds", 330),
        ("Leave for a quarter hour", 900),
        ("Leave for three quarters of an hour", 2700),
    ])
    func english(text: String, seconds: Int) {
        #expect(single(text)?.seconds == seconds, "\(text)")
    }

    // MARK: French

    @Test(arguments: [
        ("Laisser mijoter 3 minutes.", 180),
        ("Cuire 2 heures", 7200),
        ("Cuire 1 h 30", 5400),
        ("Cuire 1h30", 5400),
        ("Cuire 1,5 heure", 5400),
        ("Attendre 30 secondes", 30),
        ("Cuire 10 mn", 600),
        ("Cuire une heure", 3600),
        ("Cuire une demi-heure", 1800),
        ("Cuire 1 heure et demie", 5400),
        ("Reposer un quart d'heure", 900),
        ("Reposer un quart d’heure", 900),
        ("Cuire douze minutes", 720),
        ("Cuire deux heures", 7200),
    ])
    func french(text: String, seconds: Int) {
        #expect(single(text)?.seconds == seconds, "\(text)")
    }

    // MARK: Ranges

    @Test(arguments: [
        ("Cook 10-15 min", 600, 900),
        ("Cook 10–15 minutes", 600, 900),
        ("Cook 10 to 15 minutes", 600, 900),
        ("Cuire 10 à 15 minutes", 600, 900),
        ("Cook for 6 or 7 minutes per side", 360, 420),
        ("Cook between 10 and 15 minutes", 600, 900),
        ("Cuire entre 10 et 15 minutes", 600, 900),
        ("Bake 1 h to 1 h 30", 3600, 5400),
        ("Bake 5 min - 10 min", 300, 600),
        ("Bake 1-2 hours", 3600, 7200),
    ])
    func ranges(text: String, lower: Int, upper: Int) {
        let duration = single(text)
        #expect(duration?.seconds == lower, "\(text)")
        #expect(duration?.upperSeconds == upper, "\(text)")
    }

    @Test func matchedTextCoversTheWholePhrase() {
        #expect(found("Simmer for 3 minutes.").map(\.0) == ["3 minutes"])
        #expect(found("Cook 10 to 15 minutes, stirring").map(\.0) == ["10 to 15 minutes"])
        #expect(found("Cuire une demi-heure").map(\.0) == ["une demi-heure"])
        #expect(found("Bake for an hour and a half.").map(\.0) == ["an hour and a half"])
    }

    @Test func severalDurationsInOneStep() {
        let result = found("Brown for 2 minutes, then simmer for 1 h 30 and rest 10 min.")
        #expect(result.map(\.0) == ["2 minutes", "1 h 30", "10 min"])
        #expect(result.map(\.1) == [120, 5400, 600])
    }

    // MARK: Not durations

    @Test(arguments: [
        "Add 3 eggs",
        "Preheat the oven to 180°C",
        "Préchauffer le four à 180",
        "Add 200 g flour",
        "Add 1 c. à s. of oil",
        "Add 1 c. à c. de sel",
        "Cook for a few minutes",
        "Cook 0 minutes",
        "Serve at 7 pm",
        "Use 2 cups",
        "Add the minced garlic",
    ])
    func notDurations(text: String) {
        #expect(StepDurations.matches(in: text).isEmpty, "\(text)")
    }

    @Test func refusesAbsurdlyLongDurations() {
        #expect(StepDurations.matches(in: "Leave 100 hours").isEmpty)
        #expect(single("Leave 48 hours")?.seconds == 48 * 3600)
    }

    // MARK: Parse & labels

    @Test func parseReadsMarkupContent() {
        #expect(StepDurations.parse("3 minutes") == StepDuration(seconds: 180))
        #expect(StepDurations.parse("10 to 15 min") == StepDuration(seconds: 600, upperSeconds: 900))
        #expect(StepDurations.parse("soon") == nil)
    }

    @Test func labels() {
        #expect(StepDurations.label(seconds: 45) == "45 s")
        #expect(StepDurations.label(seconds: 180) == "3 min")
        #expect(StepDurations.label(seconds: 150) == "2 min 30 s")
        #expect(StepDurations.label(seconds: 3600) == "1 h")
        #expect(StepDurations.label(seconds: 5400) == "1 h 30")
        #expect(StepDurations.label(seconds: 3900) == "1 h 05")
        #expect(StepDurations.label(for: StepDuration(seconds: 600, upperSeconds: 900)) == "10–15 min")
        #expect(StepDurations.label(for: StepDuration(seconds: 3600, upperSeconds: 5400)) == "1 h–1 h 30")
    }
}
