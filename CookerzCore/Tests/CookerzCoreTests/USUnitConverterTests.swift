import Testing
@testable import CookerzCore

@Suite("US unit converter")
struct USUnitConverterTests {

    private func convert(_ quantity: Double, _ unit: String, _ name: String) -> Ingredient {
        USUnitConverter.convert(Ingredient(quantity: quantity, unit: unit, name: name))
    }

    @Test func cupsOfDryIngredientsBecomeGrams() {
        #expect(convert(1, "cup", "all-purpose flour") == Ingredient(quantity: 125, unit: "g", name: "all-purpose flour"))
        #expect(convert(0.5, "cups", "sugar") == Ingredient(quantity: 100, unit: "g", name: "sugar"))
        #expect(convert(1, "cup", "packed brown sugar") == Ingredient(quantity: 215, unit: "g", name: "packed brown sugar"))
        #expect(convert(1, "cup", "milk chocolate chips") == Ingredient(quantity: 170, unit: "g", name: "milk chocolate chips"))
        #expect(convert(1, "cup", "cream cheese") == Ingredient(quantity: 230, unit: "g", name: "cream cheese"))
    }

    @Test func cupsOfLiquidsAndUnknownsBecomeVolumes() {
        #expect(convert(1, "cup", "milk") == Ingredient(quantity: 2.4, unit: "dl", name: "milk"))
        #expect(convert(0.25, "cup", "rice vinegar") == Ingredient(quantity: 0.6, unit: "dl", name: "rice vinegar"))
        #expect(convert(2, "cups", "peanut oil") == Ingredient(quantity: 4.7, unit: "dl", name: "peanut oil"))
        #expect(convert(1, "cup", "frozen peas") == Ingredient(quantity: 2.4, unit: "dl", name: "frozen peas"))
        #expect(convert(5, "cups", "chicken broth") == Ingredient(quantity: 1.18, unit: "l", name: "chicken broth"))
    }

    @Test func weightsAndOtherVolumes() {
        #expect(convert(8, "oz", "cream cheese") == Ingredient(quantity: 225, unit: "g", name: "cream cheese"))
        #expect(convert(1.5, "lb", "ground beef") == Ingredient(quantity: 680, unit: "g", name: "ground beef"))
        #expect(convert(3, "lbs", "potatoes") == Ingredient(quantity: 1.36, unit: "kg", name: "potatoes"))
        #expect(convert(2, "sticks", "butter") == Ingredient(quantity: 225, unit: "g", name: "butter"))
        #expect(convert(8, "oz", "milk") == Ingredient(quantity: 2.4, unit: "dl", name: "milk"))
        #expect(convert(1, "fl oz", "lemon juice") == Ingredient(quantity: 2, unit: "tbsp", name: "lemon juice"))
        #expect(convert(1, "quart", "water") == Ingredient(quantity: 9.5, unit: "dl", name: "water"))
    }

    @Test func spoonsMetricAndPiecesStay() {
        #expect(convert(1, "tbsp", "olive oil") == Ingredient(quantity: 1, unit: "tbsp", name: "olive oil"))
        #expect(convert(2, "Tablespoons", "butter") == Ingredient(quantity: 2, unit: "tbsp", name: "butter"))
        #expect(convert(200, "g", "flour") == Ingredient(quantity: 200, unit: "g", name: "flour"))
        #expect(convert(2, "clove", "garlic") == Ingredient(quantity: 2, unit: "clove", name: "garlic"))
        #expect(USUnitConverter.convert(Ingredient(name: "salt")) == Ingredient(name: "salt"))
    }

    @Test func temperaturesInSteps() {
        #expect(USUnitConverter.convertText("Preheat the oven to 350°F.") == "Preheat the oven to 175 °C.")
        #expect(USUnitConverter.convertText("Bake at 425 degrees F for ~{20 minutes}.") == "Bake at 220 °C for ~{20 minutes}.")
        #expect(USUnitConverter.convertText("Heat to 350 F") == "Heat to 175 °C")
        #expect(USUnitConverter.convertText("Fry at 325-350°F") == "Fry at 165–175 °C")
        #expect(USUnitConverter.convertText("Preheat to 350°F (180°C).") == "Preheat to 180 °C.")
        #expect(USUnitConverter.convertText("Preheat to 180°C/350°F.") == "Preheat to 180 °C.")
        #expect(USUnitConverter.convertText("Use 2 F eggs at 180°C") == "Use 2 F eggs at 180°C")
        #expect(USUnitConverter.convertText("Preheat the oven to 375 degrees F (190 degrees C).") == "Preheat the oven to 190 °C.")
    }

    @Test func lengthsInSteps() {
        #expect(USUnitConverter.convertText("Grease a 9x13-inch pan.") == "Grease a 23×33 cm pan.")
        #expect(USUnitConverter.convertText("a 9 by 5 inch loaf pan") == "a 23×13 cm loaf pan")
        #expect(USUnitConverter.convertText("Cut into 1-inch pieces") == "Cut into 3 cm pieces")
        #expect(USUnitConverter.convertText("Slice ½ inch thick") == "Slice 1 cm thick")
        #expect(USUnitConverter.convertText("Roll to 1/4 inch") == "Roll to 0.5 cm")
        #expect(USUnitConverter.convertText("Mix the @{flour} in two inches of water") == "Mix the @{flour} in two inches of water")
    }

    @Test func packageSizesInNotes() {
        #expect(USUnitConverter.convertText("28 ounce") == "795 g")
        #expect(USUnitConverter.convertText("one 6-oz. can") == "one 170 g can")
    }

    @Test func pastedJSONIsConverted() throws {
        let json = """
        {"title": "Cookies",
         "ingredientGroups": [{"name": "", "ingredients": [
            {"quantity": 2, "unit": "cups", "name": "flour"},
            {"quantity": 1, "unit": "stick", "name": "butter", "note": "cut into 1-inch cubes"}]}],
         "steps": ["Bake at 375°F for ~{10 minutes}."]}
        """
        let recipe = try RecipeImport.recipe(fromPasted: json)
        #expect(recipe.ingredients == [
            Ingredient(quantity: 250, unit: "g", name: "flour"),
            Ingredient(quantity: 115, unit: "g", name: "butter", note: "cut into 3 cm cubes"),
        ])
        #expect(recipe.steps == ["Bake at 190 °C for ~{10 minutes}."])
    }
}
