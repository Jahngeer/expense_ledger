# 💰 Expense Ledger

![Flutter](https://shields.io)
![Dart](https://shields.io)
![Material 3](https://shields.io)
![Offline First](https://shields.io)

**Expense Ledger** is a modern, offline-first personal finance and peer-to-peer debt management mobile application built with **Flutter** and **Material 3**. Designed for speed, clarity, and reliability, it empowers users to track daily expenses and manage receivables/payables seamlessly without requiring an internet connection.

---

## 🎯 Problem & Solution

* **The Problem:** Keeping track of daily out-of-pocket expenses alongside informal lending and borrowing (*Udhaar* / peer-to-peer debts) often leads to forgotten transactions and cluttered notes.
* **The Solution:** Expense Ledger unifies daily expense tracking and debt management into a single, intuitive interface with real-time balance summaries, instant search/filtering, and reliable local data persistence.

---

## ✨ Key Features

* ** Branded Splash Experience:** Features a custom 5-second animated splash screen with a deep teal/indigo gradient and custom launcher icon.
* ** Real-Time Financial Summary Dashboard:** Displays an instant overview of **Total Expenses**, **Receivable (Money to Receive)**, and **Payable (Money to Pay)** in **PKR (Rs.)**.
* ** Dual-View Segmented Navigation:** Seamlessly switch between **Expenses** (daily spending) and **Debts** (lent/borrowed records).
* ** Quick Entry Modal Bottom Sheet:** Add transactions in seconds with transaction type selection (*Expense*, *Lent/Receivable*, *Borrowed/Payable*), title/person name, numeric amount validation, and optional notes.
* ** Intuitive Gesture Controls:** Swipe-to-delete or tap to settle entries with an instant **Undo** snackbar to prevent accidental data loss.
* ** Offline-First Data Persistence:** Uses `shared_preferences` with structured JSON serialization so all financial records remain safely stored across app restarts.
* ** Adaptive Material 3 Theme:** Clean, responsive UI supporting both light and dark modes with color-coded transaction indicators.

---

## 🛠️ Tech Stack & Architecture

* **Framework:** Flutter (Cross-platform Android, iOS & Desktop support)
* **Language:** Dart
* **UI Design System:** Material 3 (Adaptive Light/Dark Color Schemes)
* **Local Persistence:** `shared_preferences` (JSON-encoded local storage)
* **Branding & Assets:** `flutter_launcher_icons` (Automated multi-resolution launcher icon generation)
* **Quality Assurance:** Flutter Widget & Unit Testing (`flutter_test`, `flutter analyze`)

---

## 📂 Project Structure

```text
expense_ledger/
├── android/                  # Android native configuration & custom launcher icons
├── assets/
│   ├── icon/
│   │   └── app_icon.png      # High-resolution 1024x1024 custom app icon
│   └── screenshots/          # App UI screenshots for documentation
├── lib/
│   └── main.dart             # App entry point, Splash Screen, State Management & UI
├── test/
│   └── widget_test.dart      # Automated widget and logic tests
├── pubspec.yaml              # Project dependencies and asset configurations
└── README.md                 # Project documentation
```

---

## 📸 App Screenshots

> *Tip: Add your captured screenshots inside `assets/screenshots/` with the filenames below to display them automatically.*

| Splash Screen | Dashboard & Expenses | Add Transaction |
| :---: | :---: | :---: |
| ![Splash Screen](assets/screenshots/splash.png) | ![Dashboard](assets/screenshots/dashboard.png) | ![Add Entry](assets/screenshots/add_entry.png) |

---

##  Getting Started

Follow these steps to run the project locally on your machine:

1. **Clone the repository:**
   ```bash
   git clone https://github.com
   cd expense_ledger
   ```

2. **Install dependencies:**
   ```bash
   flutter pub get
   ```

3. **Run static analysis & automated tests:**
   ```bash
   flutter analyze
   flutter test
   ```

4. **Launch the app:**
   ```bash
   flutter run
   ```

---

## 🗺️ Future Roadmap

* [ ] Export monthly expense & debt ledgers to **PDF** and **CSV/Excel** reports.
* [ ] Interactive spending analytics with category-wise pie/bar charts.
* [ ] Biometric / PIN app lock for enhanced financial privacy.
* [ ] Optional cloud backup & restore integration.

---

## 👨‍💻 Author & Contact

**Jahngeer Khan** — *Flutter Mobile App Developer*

* 🐙 **GitHub:** [github.com/jahngeer](https://github.com)
* 🔗 **LinkedIn:** [linkedin.com/in/jahngeer-khan](https://www.linkedin.com/in/jahngeer-khan-40a60817b)
* 💼 **Fiverr:** [fiverr.com/jahngeer_dev](https://www.fiverr.com/jahngeer_dev)
* ✉️ **Email:** jahngeerk@gmail.com

---

⭐ *If you find this project useful or inspiring, feel free to give it a star on GitHub!*
