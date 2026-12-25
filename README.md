<p align="center">
  <img src="docs/assets/banner.svg" alt="Cookerz: your recipes, groceries and pantry" width="100%">
</p>

<p align="center">
  <img alt="iOS 27+" src="https://img.shields.io/badge/iOS-27%2B-5E2750?style=flat-square&logo=apple&logoColor=white">
  <img alt="macOS 26.6+" src="https://img.shields.io/badge/macOS-26.6%2B-5E2750?style=flat-square&logo=apple&logoColor=white">
  <img alt="SwiftUI" src="https://img.shields.io/badge/SwiftUI-Liquid%20Glass-80396F?style=flat-square&logo=swift&logoColor=white">
  <img alt="No dependencies" src="https://img.shields.io/badge/dependencies-none-FF9A3C?style=flat-square">
  <a href="LICENSE"><img alt="License: AGPL-3.0" src="https://img.shields.io/badge/license-AGPL--3.0-3C1936?style=flat-square"></a>
</p>

<p align="center">
  <b>A native, lightweight cooking app for iPhone and Mac.</b><br>
  Collect recipes from anywhere, cook with timers at hand, and shop with a list that knows what's already in your kitchen.<br>
  No account, no subscription, no server. Your data stays on your device or in your own iCloud Drive.
</p>

---

## 📸 Screenshots

<!-- Drop iPhone captures into docs/assets/screenshots/ with these names and replace the placeholders below:
     <img src="docs/assets/screenshots/recipes.png" width="250" alt="Recipes"> -->

<table align="center">
  <tr>
    <td align="center" width="250"><br><br><br>🍲<br><i>Recipes</i><br><sub>screenshot coming soon</sub><br><br><br><br></td>
    <td align="center" width="250"><br><br><br>🛒<br><i>Groceries</i><br><sub>screenshot coming soon</sub><br><br><br><br></td>
    <td align="center" width="250"><br><br><br>🥫<br><i>Pantry</i><br><sub>screenshot coming soon</sub><br><br><br><br></td>
  </tr>
</table>

## ✨ Features

### 📖 Recipes
- Structured ingredients, steps, times, servings, tags and a photo
- **Sub-recipes**: split ingredients into groups like "Dish" and "Sauce"
- **Linked ingredients**: tap an ingredient in a step to find it in the list, and the other way round
- Pin favourites and arrange the list by drag and drop
- Instant full-text search that ignores accents and case

### 📥 Import from anywhere
- **From a link**: paste a recipe page's URL and Cookerz reads it (no AI needed)
- **From the share sheet**: share a page from Safari or any app to Cookerz on iPhone
- **From an AI assistant**: paste recipe JSON made with the [Cookerz prompt](docs/ai-recipe-prompt.md) or [skill](docs/skills/cookerz-recipe/)
- US units (cups, oz, °F…) are converted to metric automatically

### 👩‍🍳 While cooking
- **Smart scaling**: change the servings and amounts become practical kitchen units
- **Step timers**: tap a duration in a step to start a timer; run several at once
- Check off ingredients and steps as you go
- **Keep awake**: the screen stays on while you cook

### 🛒 Grocery list
- Add a recipe in one tap; the same ingredient from several recipes becomes one line
- **Knows your pantry**: subtracts what you already have, so you only buy what's missing
- Quick-add items by hand ("2 onions"); checked items go to the pantry with **Put Away**

### 🥫 Pantry
- Track what's at home with amounts, expiry and opened dates
- Expiring items are colour-coded and you get reminders before they go off
- **Done Cooking** subtracts what a recipe used, earliest-expiring first

### ☁️ Sync and Mac
- Sync through a folder in **your own iCloud Drive**, and share it with your household
- Full **Mac app** with a three-column layout and keyboard shortcuts
- Works offline, with no analytics or tracking

<sub>Every feature is described in detail in [docs/FEATURES.md](docs/FEATURES.md).</sub>

## 🗺️ Roadmap

- [ ] 📅 **Meal calendar** tied to the pantry and the grocery list
- [ ] 🎬 **Instagram Reel import**: turn a cooking reel into a recipe
- [ ] 📦 **AltStore distribution**, with automatic re-signing

## 🛠️ Build

Requires **Xcode 27.2+**. Open `cookerz.xcodeproj` and run the `cookerz` scheme on an iPhone or a Mac.

Architecture, storage format and tests are covered in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## 📄 License

Cookerz is free software under the [GNU AGPL-3.0](LICENSE).

<p align="center">
  <img src="docs/assets/icon.svg" alt="Cookerz app icon" width="64">
</p>
