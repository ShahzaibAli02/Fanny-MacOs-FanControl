import SwiftUI
import AppKit

/// Owns the view model so it exists before any scene, and hands the fans back to macOS
/// before the app quits (KNOWN_ISSUES P0-1).
final class AppDelegate: NSObject, NSApplicationDelegate {
    let viewModel = FanViewModel()

    /// How long quitting waits for the reset. It normally takes well under a second; the
    /// limit covers a reset queued behind a slow Apple Silicon unlock.
    private static let terminationTimeout: TimeInterval = 20

    private var signalSources: [DispatchSourceSignal] = []
    private var isWaitingToTerminate = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Before any window appears, so the Dock icon doesn't flash in accessory mode (UI-11).
        viewModel.applyActivationPolicy()
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "png"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApplication.shared.applicationIconImage = icon
        }
        installTerminationSignalHandlers()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if isWaitingToTerminate { return .terminateLater }

        var didReply = false
        let finish = {
            guard !didReply else { return }
            didReply = true
            sender.reply(toApplicationShouldTerminate: true)
        }
        let mustWait = viewModel.prepareForTermination {
            finish()
        }
        guard mustWait else { return .terminateNow }

        isWaitingToTerminate = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.terminationTimeout) {
            if !didReply {
                FileHandle.standardError.write(Data("Fan Control: quitting before the fan reset finished\n".utf8))
            }
            finish()
        }
        return .terminateLater
    }

    /// `kill` (SIGTERM), Ctrl-C (SIGINT) and a closed terminal (SIGHUP) quit through
    /// `applicationShouldTerminate`, so they release the fans too. `kill -9` and crashes
    /// can't be handled in-process; the next launch releases fans left forced, and the
    /// Phase 3 daemon closes the gap.
    private func installTerminationSignalHandlers() {
        for signalNumber in [SIGTERM, SIGINT, SIGHUP] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler {
                // Not `terminate` directly: this handler is a main-queue block, and while it
                // runs, `.terminateLater`'s wait can't run other main-queue blocks, so the
                // reset's completion and the 20 s limit never fired and the app hung on
                // SIGTERM (found on an M1 Pro). A run-loop block leaves the main queue free.
                RunLoop.main.perform {
                    NSApplication.shared.terminate(nil)
                }
            }
            source.resume()
            signalSources.append(source)
        }
    }
}

@main
struct FanControlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    private var viewModel: FanViewModel { appDelegate.viewModel }

    var body: some Scene {
        WindowGroup(id: MainWindow.id) {
            ContentView(viewModel: viewModel)
                .preferredColorScheme(.dark)
                .onAppear {
                    viewModel.setAppActive(scenePhase == .active)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    viewModel.setAppActive(newPhase == .active)
                }
        }
        .windowStyle(HiddenTitleBarWindowStyle())
        .defaultSize(width: 960, height: 900)

        MenuBarExtra {
            MenuBarMenu(viewModel: viewModel)
        } label: {
            MenuBarLabel(viewModel: viewModel)
        }
    }
}

enum MainWindow {
    static let id = "main"
}

/// The menu bar icon and its optional live text.
private struct MenuBarLabel: View {
    @ObservedObject var viewModel: FanViewModel

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "fanblades")
            if let title = viewModel.menuBarTitle {
                // Fixed-width digits keep the item from changing width every second (UI-4).
                Text(verbatim: title)
                    .monospacedDigit()
            }
        }
    }
}

private struct MenuBarMenu: View {
    @ObservedObject var viewModel: FanViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            Text(viewModel.displayedOwner.menuDescription)

            ForEach(viewModel.fans) { fan in
                Button(L10n.format(
                    "%@ — %d RPM (%@)",
                    fan.name,
                    fan.currentSpeed,
                    L10n.text(FanMath.isAutomaticMode(fan.mode) ? "Auto" : "Manual")
                )) {
                    openMainWindow()
                }
            }

            if let battery = viewModel.batteryTemp {
                Button(L10n.format("Battery temperature: %.1f°C", battery)) {
                    openMainWindow()
                }
            }

            if viewModel.isSensorDataStale {
                Text("Sensor data stale")
            }

            Divider()

            Button("Open Fan Control Center...") {
                openMainWindow()
            }

            Button("Reset All to Auto") {
                viewModel.resetAll()
            }
            .disabled(!viewModel.isAuthorized)

            Divider()

            Group {
                Button("Manual: 20% Speed") {
                    viewModel.setAllToPercentage(0.20)
                }

                Button("Manual: 40% Speed") {
                    viewModel.setAllToPercentage(0.40)
                }

                Button("Manual: 50% Speed") {
                    viewModel.setAllToPercentage(0.50)
                }

                Button("Manual: 80% Speed") {
                    viewModel.setAllToPercentage(0.80)
                }

                Button("Manual: MAX Speed") {
                    viewModel.setAllToPercentage(1.00)
                }
            }
            // Writes need the authorized helper (UI-1); a fanless Mac has nothing to set.
            .disabled(!viewModel.isAuthorized || viewModel.fans.isEmpty)

            Divider()

            Menu("Show in Menu Bar") {
                Toggle("Fan Speed", isOn: $viewModel.menuBarShowsFanSpeed)
                Toggle("CPU Temperature", isOn: $viewModel.menuBarShowsCPUTemp)
                Toggle("GPU Temperature", isOn: $viewModel.menuBarShowsGPUTemp)
                Toggle("Battery Temperature", isOn: $viewModel.menuBarShowsBatteryTemp)
            }

            Divider()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
        }
    }

    /// Brings the main window forward, reopening it if it was closed (P1-9).
    private func openMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        // `windows.first` can be the menu bar extra's own window (a glass panel that can't
        // become key), so look for the titled main window.
        if let mainWindow = NSApplication.shared.windows.first(where: {
            $0.canBecomeMain && $0.styleMask.contains(.titled)
        }) {
            mainWindow.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: MainWindow.id)
        }
    }
}

extension ControlOwner {
    /// Who controls the fans, for the window header and the menu (CLAUDE.md invariant 5).
    var menuDescription: String {
        switch self {
        case .system: return L10n.text("Fans controlled by macOS")
        case .manual: return L10n.text("Fans under manual control")
        case .rules: return L10n.text("Fans controlled by rules")
        }
    }

    var symbolName: String {
        switch self {
        case .system: return "apple.logo"
        case .manual: return "hand.raised.fill"
        case .rules: return "slider.horizontal.3"
        }
    }
}
