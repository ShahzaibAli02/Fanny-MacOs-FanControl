import SwiftUI

// MARK: - Fan card

/// One fan: a gauge of its speed around the spinning fan, its RPM, the Auto/Manual switch and,
/// in Manual, the target slider and presets.
struct FanCard: View {
    let fan: FanJSON
    @ObservedObject var viewModel: FanViewModel
    var compact = false

    @State private var sliderValue: Double
    @State private var isEditingSlider = false

    init(fan: FanJSON, viewModel: FanViewModel, compact: Bool = false) {
        self.fan = fan
        self.viewModel = viewModel
        self.compact = compact
        _sliderValue = State(initialValue: Double(FanViewModel.manualStartSpeed(for: fan)))
    }

    /// Mode 3 (seen on Apple Silicon) is automatic too, so only a forced mode shows Manual (P1-10).
    private var isManual: Bool { !FanMath.isAutomaticMode(fan.mode) }

    /// A safe slider range even if the SMC reports an inverted one.
    private var sliderRange: ClosedRange<Double> {
        Double(fan.minSpeed)...Double(max(fan.maxSpeed, fan.minSpeed + 1))
    }

    private var speedFraction: Double {
        Double(fan.currentSpeed) / Double(max(fan.maxSpeed, 1))
    }

    private var sliderPercent: Double {
        FanMath.percent(forRPM: Int(sliderValue), minimum: fan.minSpeed, maximum: fan.maxSpeed) ?? 0
    }

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.l) {
            gauge
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                header
                if isManual {
                    manualControls
                        .transition(.opacity)
                } else {
                    Label("Mac system thermal controller is managing this fan.", systemImage: "apple.logo")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .card()
        .animation(.easeOut(duration: 0.2), value: isManual)
        .onChange(of: fan.targetSpeed) { _, _ in
            if !isEditingSlider && isManual {
                sliderValue = Double(FanViewModel.manualStartSpeed(for: fan))
            }
        }
        // Entering Manual starts from the fan's current speed, not 0 (UI-3).
        .onChange(of: isManual) { _, nowManual in
            if nowManual && !isEditingSlider {
                sliderValue = Double(FanViewModel.manualStartSpeed(for: fan))
            }
        }
    }

    private var gauge: some View {
        let size: CGFloat = compact ? 84 : 112
        return ZStack {
            Circle()
                .stroke(.quaternary, lineWidth: 6)
            Circle()
                .trim(from: 0, to: min(max(speedFraction, 0), 1))
                .stroke(Theme.fanColor, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.3), value: speedFraction)
            SpinningFanView(currentSpeed: Double(fan.currentSpeed), maxSpeed: Double(fan.maxSpeed))
                // An NSViewRepresentable must be sized explicitly.
                .frame(width: size - 22, height: size - 22)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(fan.name))
        .accessibilityValue(Text(L10n.format("%d RPM", fan.currentSpeed)))
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(fan.name)
                    .font(.headline)
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                    Text(fan.currentSpeed, format: .number)
                        .font(.system(compact ? .title2 : .title, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(fan.currentSpeed)))
                        .animation(.easeOut(duration: 0.3), value: fan.currentSpeed)
                    Text("RPM")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: Theme.Spacing.m)
            Picker("Mode", selection: Binding(
                get: { isManual ? 1 : 0 },
                set: { viewModel.changeFanMode(fanId: fan.id, mode: $0) }
            )) {
                Text("Auto").tag(0)
                Text("Manual").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            // Writes need authorization (UI-1).
            .disabled(!viewModel.isAuthorized)
        }
    }

    private var manualControls: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack {
                Text("Target Speed")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(verbatim: "\(L10n.format("%d RPM", Int(sliderValue))) · \((sliderPercent / 100).formatted(.percent.precision(.fractionLength(0))))")
                    .monospacedDigit()
            }
            .font(.callout)

            Slider(value: $sliderValue, in: sliderRange, step: 50) {
                Text("Target Speed")
            } onEditingChanged: { editing in
                isEditingSlider = editing
                if !editing {
                    viewModel.changeFanSpeed(fanId: fan.id, speed: Int(sliderValue))
                }
            }
            .labelsHidden()
            .accessibilityValue(Text(L10n.format("%d RPM", Int(sliderValue))))

            HStack(spacing: Theme.Spacing.xs) {
                preset("Min", rpm: fan.minSpeed)
                preset("20%", rpm: rpm(percent: 20))
                preset("50%", rpm: rpm(percent: 50))
                preset("80%", rpm: rpm(percent: 80))
                preset("Max", rpm: fan.maxSpeed)
            }
        }
        .disabled(!viewModel.isAuthorized)
    }

    private func rpm(percent: Double) -> Int {
        FanMath.rpm(forPercent: percent, minimum: fan.minSpeed, maximum: fan.maxSpeed)
    }

    private func preset(_ title: String, rpm: Int) -> some View {
        Button {
            sliderValue = Double(rpm)
            viewModel.changeFanSpeed(fanId: fan.id, speed: rpm)
        } label: {
            Text(L10n.text(title))
                .frame(maxWidth: .infinity)
        }
        .controlSize(.small)
    }
}
