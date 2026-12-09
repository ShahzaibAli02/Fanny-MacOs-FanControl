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
        // build.sh makes AppIcon.icns (used by Finder and the Dock automatically); an older
        // bundle may carry only the PNG.
        if Bundle.main.url(forResource: "AppIcon", withExtension: "icns") == nil,
           let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "png"),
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
                .onAppear {
                    viewModel.setAppActive(scenePhase == .active)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    viewModel.setAppActive(newPhase == .active)
                }
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 960, height: 900)

        Settings {
            SettingsView(viewModel: viewModel)
        }

        MenuBarExtra {
            MenuBarPanel(viewModel: viewModel)
        } label: {
            MenuBarLabel(viewModel: viewModel)
        }
        .menuBarExtraStyle(.window)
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

/// The menu bar popover: who controls the fans, a mini gauge per fan, temperatures, presets.
private struct MenuBarPanel: View {
    @ObservedObject var viewModel: FanViewModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            ControlStatusPill(viewModel: viewModel)

            if viewModel.fans.isEmpty {
                Text(viewModel.isPollingActive ? LocalizedStringKey("This Mac has no fans") : LocalizedStringKey("Reading SMC registers..."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(viewModel.fans) { fan in
                MiniFanGauge(fan: fan)
            }

            HStack {
                TemperatureReadout(label: "CPU", value: viewModel.cpuTemp, sensor: .cpu)
                Spacer()
                TemperatureReadout(label: "GPU", value: viewModel.gpuTemp, sensor: .gpu)
                Spacer()
                TemperatureReadout(label: "Battery", value: viewModel.batteryTemp, sensor: .battery)
            }

            Divider()

            // Writes need authorization (UI-1); a fanless Mac has nothing to set.
            HStack(spacing: Theme.Spacing.xs) {
                preset("20%", 0.20)
                preset("50%", 0.50)
                preset("80%", 0.80)
                preset("Max", 1.00)
            }
            .disabled(!viewModel.isAuthorized || viewModel.fans.isEmpty)

            Button {
                viewModel.resetAll()
            } label: {
                Label("Reset All to Auto", systemImage: "arrow.counterclockwise")
                    .frame(maxWidth: .infinity)
            }
            .disabled(!viewModel.isAuthorized)

            Divider()

            HStack {
                Button("Open Fan Control Center...") {
                    openMainWindow()
                }
                Spacer()
                SettingsLink {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel(Text("Settings"))
                Button {
                    NSApplication.shared.terminate(nil)
                } label: {
                    Image(systemName: "power")
                }
                .accessibilityLabel(Text("Quit"))
            }
            .buttonStyle(.borderless)
        }
        .padding(Theme.Spacing.l)
        .frame(width: 300)
    }

    private func preset(_ title: String, _ fraction: Double) -> some View {
        Button {
            viewModel.setAllToPercentage(fraction)
        } label: {
            Text(L10n.text(title))
                .frame(maxWidth: .infinity)
        }
        .controlSize(.small)
    }

    /// Brings the main window forward, reopening it if it was closed (P1-9).
    private func openMainWindow() {
        dismiss()
        NSApp.activate(ignoringOtherApps: true)
        // The menu bar extra's own panel can't become main, so look for the titled window.
        if let mainWindow = NSApplication.shared.windows.first(where: {
            $0.canBecomeMain && $0.styleMask.contains(.titled)
        }) {
            mainWindow.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: MainWindow.id)
        }
    }
}

/// A fan's speed as a small bar, for the menu bar popover.
private struct MiniFanGauge: View {
    let fan: FanJSON

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack {
                Text(fan.name)
                    .font(.callout.weight(.medium))
                Text(L10n.text(FanMath.isAutomaticMode(fan.mode) ? "Auto" : "Manual"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(L10n.format("%d RPM", fan.currentSpeed))
                    .font(.callout)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(fan.currentSpeed)))
            }
            ProgressView(value: min(max(Double(fan.currentSpeed) / Double(max(fan.maxSpeed, 1)), 0), 1))
                .tint(Theme.fanColor)
        }
        .accessibilityElement(children: .combine)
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
