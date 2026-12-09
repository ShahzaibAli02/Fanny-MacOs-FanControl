import SwiftUI

/// The Settings window (⌘,): app behaviour, the menu bar label, and the rules' response tuning.
struct SettingsView: View {
    @ObservedObject var viewModel: FanViewModel

    var body: some View {
        TabView {
            GeneralSettingsView(viewModel: viewModel)
                .tabItem { Label("General", systemImage: "gearshape") }
            FanResponseSettingsView(viewModel: viewModel)
                .tabItem { Label("Fan response", systemImage: "gauge.with.dots.needle.33percent") }
        }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct GeneralSettingsView: View {
    @ObservedObject var viewModel: FanViewModel

    var body: some View {
        Form {
            Section {
                Toggle(L10n.text("Start at login (background)"), isOn: Binding(
                    get: { viewModel.isAutoStart },
                    set: { viewModel.toggleAutoStart($0) }
                ))
                if let error = viewModel.autoStartError {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                Toggle(L10n.text("Run in accessory mode"), isOn: $viewModel.runInAccessoryMode)
            }

            Section("Show in Menu Bar") {
                Toggle("Fan Speed", isOn: $viewModel.menuBarShowsFanSpeed)
                Toggle("CPU Temperature", isOn: $viewModel.menuBarShowsCPUTemp)
                Toggle("GPU Temperature", isOn: $viewModel.menuBarShowsGPUTemp)
                Toggle("Battery Temperature", isOn: $viewModel.menuBarShowsBatteryTemp)
            }

            Section {
                LabeledContent("Version") {
                    Text(verbatim: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")
                        .monospacedDigit()
                }
            }
        }
        .formStyle(.grouped)
    }
}
