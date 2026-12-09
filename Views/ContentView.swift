import SwiftUI

// MARK: - Main window

/// Top to bottom (CLAUDE.md §6): who controls the fans and the state now, authorization if
/// needed, the fans, the history, the rules. App settings live in the Settings window.
struct ContentView: View {
    @ObservedObject var viewModel: FanViewModel

    var body: some View {
        GeometryReader { geometry in
            // Available window height, not the screen, decides the compact layout.
            let compact = geometry.size.height < 900
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? Theme.Spacing.m : Theme.Spacing.l) {
                    header
                    ControlBanners(viewModel: viewModel)

                    // Shown first so a first launch sees it without scrolling (UI-12).
                    if !viewModel.isAuthorized {
                        AuthorizationCard(viewModel: viewModel)
                    }

                    fansSection(compact: compact)

                    TempHistoryChartView(
                        history: viewModel.tempHistory,
                        compactLayout: compact,
                        liveFanTargetPercent: viewModel.liveFanTargetPercent
                    )
                        .equatable()
                        .card()

                    if viewModel.isAuthorized && !viewModel.fans.isEmpty {
                        RulesEngineView(viewModel: viewModel)

                        HStack {
                            Spacer()
                            Button {
                                viewModel.resetAll()
                            } label: {
                                Label("Reset All to Auto", systemImage: "arrow.counterclockwise")
                            }
                        }
                    }
                }
                .padding(compact ? Theme.Spacing.l : Theme.Spacing.xl)
                .frame(maxWidth: 1100)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(minWidth: 620, minHeight: 600)
        .background(WindowAccessor { window in
            window.delegate = MainWindowDelegate.shared
            window.minSize = NSSize(width: 620, height: 600)
        })
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                }
            }
        }
        .navigationTitle(Text("Fan Control"))
    }

    private var header: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.m) {
            ControlStatusPill(viewModel: viewModel)
            Spacer()
            TemperatureReadout(label: "CPU", value: viewModel.cpuTemp, sensor: .cpu)
            TemperatureReadout(label: "GPU", value: viewModel.gpuTemp, sensor: .gpu)
            TemperatureReadout(label: "Battery", value: viewModel.batteryTemp, sensor: .battery)
        }
    }

    @ViewBuilder
    private func fansSection(compact: Bool) -> some View {
        if viewModel.fans.isEmpty && viewModel.isPollingActive {
            NoFansView()
        } else if viewModel.fans.isEmpty {
            HStack(spacing: Theme.Spacing.m) {
                ProgressView().controlSize(.small)
                Text("Reading SMC registers...")
                    .foregroundStyle(.secondary)
            }
            .card()
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 380), spacing: Theme.Spacing.l)],
                      spacing: Theme.Spacing.l) {
                ForEach(viewModel.fans) { fan in
                    FanCard(fan: fan, viewModel: viewModel, compact: compact)
                }
            }
            // Linking belongs with the fan cards: it affects manual control only.
            if viewModel.isAuthorized && viewModel.fans.count > 1 {
                Toggle(isOn: $viewModel.linkedFans) {
                    Label("Sync All Fans Together", systemImage: "link")
                }
                .toggleStyle(.switch)
            }
        }
    }
}

/// A live temperature, colored on the thermal scale, in the user's unit.
struct TemperatureReadout: View {
    let label: LocalizedStringKey
    let value: Double?
    let sensor: TriggerRule.SensorType

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(verbatim: TemperatureText.string(value))
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.thermalColor(value))
                .contentTransition(.numericText(value: value ?? 0))
                .animation(.easeOut(duration: 0.3), value: value)
        }
        .frame(minWidth: 56, alignment: .trailing)
        .accessibilityElement(children: .combine)
    }
}

/// Explains why privileged access is needed and sets it up (daemon, or the legacy helper).
struct AuthorizationCard: View {
    @ObservedObject var viewModel: FanViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Label {
                Text("Helper Authentication Required")
                    .font(.headline)
            } icon: {
                Image(systemName: "lock.shield.fill")
                    .foregroundStyle(.orange)
            }
            Text("SMC (System Management Controller) fan modification requires root privileges. A local helper tool is bundled to perform these actions safely. Click below to authorize it (requires administrator password once).")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let error = viewModel.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            Button {
                viewModel.authorize()
            } label: {
                Label("Authorize & Enable Fan Adjustments", systemImage: "key.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .card()
    }
}

// MARK: - Window accessor and delegate for menu bar mode
struct WindowAccessor: NSViewRepresentable {
    var onWindowBind: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                onWindowBind(window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

class MainWindowDelegate: NSObject, NSWindowDelegate {
    static let shared = MainWindowDelegate()

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }
}
