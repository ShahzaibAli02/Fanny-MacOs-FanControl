# macOS Fan Control Utility

A sleek, native SwiftUI macOS application designed for real-time monitoring and manual/automated control of MacBook fan speeds. Compatible with both Intel and Apple Silicon (M1/M2/M3/M4/M5+) architectures.

![Main dashboard](screenshot.png)

![Dashboard with temperature history](screenshot1.png)

![Rules engine and setup details](screnshoot2.png)


It features a dual-component design: a sandboxed SwiftUI GUI front-end that communicates with a privileged command-line helper (`smc-helper`) to securely read and write System Management Controller (SMC) registers.

---

## Features

- **Real-Time RPM Monitor**: Displays actual fan speeds with a custom rotating vector fan blade animation that responds to changes in RPM.
- **Auto-Trigger Rules Engine**: Set custom, automated temperature rules for **CPU**, **GPU**, or **Battery** (e.g., _if CPU ≥ 75°C, override all fans to 80%_). Multiple active rules are evaluated dynamically, prioritizing the highest safety speed, and automatically returning control to macOS once the sensors cool down.
- **Stable Automatic Response**: Independently configurable rise (default 6%/s) and fall (default 3%/s) command rates, cooling hysteresis (default 5°C), a target deadband (default 4%), and an 8-second cooling confirmation reduce audible target hunting while retaining a prompt thermal response. Requests of 90% or more bypass the rate limit.
- **Manual Mode Controls**: Precise target speed adjustment sliders.
- **Quick Presets**: Set speed thresholds instantly using the **Min**, **20%**, **50%**, **80%**, or **Max** buttons.
- **Linked Fan Tuning**: Option to sync adjustments across all system fans simultaneously.
- **System Metrics**: Monitors battery and sensor temperatures alongside active speed states.
- **Safety Mode**: Instantly yields control back to macOS automatic management when closed or reset.
- **Native macOS localization**: Automatically follows the system or per-app language setting, with English, French, German, Spanish, and Simplified Chinese included. English and French have been manually verified; the other translations still need native-speaker review.

---

## 📂 Project Architecture & Code Structure

The codebase is organized into clean, single-responsibility files conforming to MVVM patterns:

- 📂 **`Core/`**: Core drivers (`SMC.swift`) managing the raw AppleSMC register reads/writes and Silicon unlocking sequences.
- 📂 **`Models/`**: Shared structs (`FanJSON.swift`) describing deserialized telemetry packages and auto-rules.
- 📂 **`ViewModels/`**: Orchestration logic (`FanViewModel.swift`) querying sensors, checking authorization, persisting rules, and evaluating automatic triggers.
- 📂 **`Views/`**: Reusable SwiftUI layout pieces.
  - `SpinningFanView.swift`: Animated vector fan widget.
  - `TempMetricCard.swift`: Temperature telemetry indicators.
  - `FanControlRow.swift`: Single-fan state picking and speed slider row.
  - `RulesEngineView.swift`: Dynamic rules addition board.
  - `ContentView.swift`: Window layout coordinator.
- 📂 **`App/`**: Application Entry Scene (`FanControlApp.swift`) coordinating regular activation and system Menu Bar Extra tray access.
- 📂 **`Helper/`**: Privilege operations wrapper (`main.swift`) serving as a setuid execution client.

---

## Prerequisites

- **Operating System**: macOS 14.0 Sonoma or newer.
- **Build Tools**: Swift compiler (installed via Xcode or Xcode Command Line Tools).

---

## 🛠️ Build and Compilation

Clone the repository and run the automated packager script inside the project directory:

```bash
# Make the build script executable
chmod +x build.sh

# Compile and package the application bundle
./build.sh
```

This compiles `smc-helper` and `FanControl`, drafts the app metadata (`Info.plist`), and processes the visual assets to output a standard application bundle: **`Fan Control.app`**. It normally also creates **`Fan Control.dmg`**. If the local macOS environment cannot create a disk image, it creates **`Fan Control.zip`** instead; unzip it and move the app to Applications.

By default, the build script pins the app and helper binaries to macOS 14.0 and creates a Universal 2 bundle for both Intel and Apple Silicon Macs. You can override those defaults when needed:

```bash
MACOS_DEPLOYMENT_TARGET=14.0 ARCHS="arm64" ./build.sh
```

For a local build without the original developer's signing certificate, use an ad hoc signature:

```bash
ARCHS="arm64" SIGNING_IDENTITY="-" ./build.sh
```

---

## 🚀 How to Run the App

1. **Launch the Application**:
   Open the application bundle in Finder or launch it from your terminal:

   ```bash
   open "Fan Control.app"
   ```

2. **Configure Privilege Setup (Required Once)**:
   Writing custom values to the SMC requires administrative permission. On the first launch, follow these steps to configure access:
   - Click the orange **"Authorize & Enable Fan Adjustments"** button in the app window.
   - Enter your macOS administrator password when prompted.

   _Alternatively, you can manually set the privileged helper permissions using the command-line:_

   ```bash
   sudo chown root:wheel "Fan Control.app/Contents/MacOS/smc-helper"
   sudo chmod +s "Fan Control.app/Contents/MacOS/smc-helper"
   ```

---

## 🔒 Safety & System Restoration

To return your fans to macOS automatic controller management:

- Select **Auto** in the mode picker for individual fans.
- Click the **"Reset All to Auto"** button at the top/bottom of the window.
- Quitting the app (including logout and `kill`) returns the fans to Auto first. After a crash or
  a force quit, the fans stay where they were until Fan Control is opened again, which releases them.
- If the temperature readings stop for 10 seconds, or the Mac goes to sleep, the app also hands
  the fans back to macOS.

---

## 📄 License

This project is open-source software licensed under the [MIT License](LICENSE).

## Fork and upstream handoff notes

For the full change record, safety notes, local validation, and the proposed
upstream pull-request split for this fork, see [docs/FORK_CHANGELOG.md](docs/FORK_CHANGELOG.md).

Translation coverage and the standard macOS localization workflow are described
in [docs/LOCALIZATION.md](docs/LOCALIZATION.md).
