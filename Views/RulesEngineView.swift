import SwiftUI

// MARK: - Rules

/// The rules engine switch and the rule cards. The response tuning lives in Settings.
struct RulesEngineView: View {
    @ObservedObject var viewModel: FanViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Label("Auto-Trigger Rules Engine", systemImage: "slider.horizontal.3")
                        .font(.headline)
                    Text("Automatically override fan speeds when sensors cross temperature thresholds.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Auto-Trigger Rules Engine", isOn: $viewModel.isRulesEngineEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }

            if viewModel.isRulesEngineEnabled {
                ForEach($viewModel.rules) { $rule in
                    RuleCard(rule: $rule) {
                        viewModel.rules.removeAll { $0.id == rule.id }
                    }
                }

                Button {
                    withAnimation(.easeOut(duration: 0.2)) {
                        viewModel.rules.append(TriggerRule(isEnabled: true, sensor: .cpu, thresholdTemp: 60, targetSpeedPercent: 50))
                    }
                } label: {
                    Label("Add Custom Trigger Rule", systemImage: "plus.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .transition(.opacity)
            }
        }
        .card()
    }
}

/// One rule: sensor, type, its sliders, and a small preview of its response.
struct RuleCard: View {
    @Binding var rule: TriggerRule
    var onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack(spacing: Theme.Spacing.s) {
                Toggle("Enabled", isOn: $rule.isEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                Text("If")
                    .foregroundStyle(.secondary)
                Picker("Sensor", selection: $rule.sensor) {
                    ForEach(TriggerRule.SensorType.allCases, id: \.self) { type in
                        Text(L10n.text(type.rawValue)).tag(type)
                    }
                }
                .labelsHidden()
                .fixedSize()
                Picker("Rule type", selection: $rule.ruleType) {
                    Text("Threshold").tag(TriggerRule.RuleType.threshold)
                    Text("Curve (Min/Max)").tag(TriggerRule.RuleType.curve)
                }
                .labelsHidden()
                .fixedSize()
                Spacer()
                RulePreview(rule: rule)
                    .frame(width: 72, height: 28)
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Delete"))
            }

            Group {
                if rule.ruleType == .threshold {
                    sliderRow("If temp ≥", value: $rule.thresholdTemp, range: 30...95, step: 1,
                              text: TemperatureText.string(rule.thresholdTemp))
                    sliderRow("Set speed to", value: $rule.targetSpeedPercent, range: 0...100, step: 5,
                              text: percent(rule.targetSpeedPercent))
                } else {
                    sliderRow("Temp range:", value: $rule.minTemp, range: 30...max(31, rule.maxTemp - 5), step: 1,
                              text: TemperatureText.string(rule.minTemp))
                    sliderRow("to", value: $rule.maxTemp, range: min(94, rule.minTemp + 5)...95, step: 1,
                              text: TemperatureText.string(rule.maxTemp))
                    sliderRow("Speed range:", value: $rule.minSpeedPercent, range: 0...max(1, rule.maxSpeedPercent - 5), step: 5,
                              text: percent(rule.minSpeedPercent))
                    sliderRow("to", value: $rule.maxSpeedPercent, range: min(99, rule.minSpeedPercent + 5)...100, step: 5,
                              text: percent(rule.maxSpeedPercent))
                }
            }
            .disabled(!rule.isEnabled)
        }
        .padding(Theme.Spacing.m)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .opacity(rule.isEnabled ? 1 : 0.6)
    }

    private func percent(_ value: Double) -> String {
        (value / 100).formatted(.percent.precision(.fractionLength(0)))
    }

    private func sliderRow(
        _ title: LocalizedStringKey,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        text: String
    ) -> some View {
        HStack(spacing: Theme.Spacing.m) {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .leading)
            Slider(value: value, in: range, step: step) { Text(title) }
                .labelsHidden()
                .accessibilityValue(Text(verbatim: text))
            Text(verbatim: text)
                .monospacedDigit()
                .frame(width: 56, alignment: .trailing)
        }
        .font(.callout)
    }
}

/// The rule's fan demand across 30–95 °C: a step for a threshold, a ramp for a curve.
struct RulePreview: View {
    let rule: TriggerRule

    var body: some View {
        Canvas { context, size in
            let lowTemp = 30.0, highTemp = 95.0
            func x(_ temp: Double) -> CGFloat { CGFloat((temp - lowTemp) / (highTemp - lowTemp)) * size.width }
            func y(_ percent: Double) -> CGFloat { size.height * (1 - CGFloat(min(max(percent, 0), 100) / 100)) }

            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height))
            if rule.ruleType == .threshold {
                path.addLine(to: CGPoint(x: x(rule.thresholdTemp), y: size.height))
                path.addLine(to: CGPoint(x: x(rule.thresholdTemp), y: y(rule.targetSpeedPercent)))
                path.addLine(to: CGPoint(x: size.width, y: y(rule.targetSpeedPercent)))
            } else {
                path.addLine(to: CGPoint(x: x(rule.minTemp), y: size.height))
                path.addLine(to: CGPoint(x: x(rule.minTemp), y: y(rule.minSpeedPercent)))
                path.addLine(to: CGPoint(x: x(rule.maxTemp), y: y(rule.maxSpeedPercent)))
                path.addLine(to: CGPoint(x: size.width, y: y(rule.maxSpeedPercent)))
            }
            context.stroke(path, with: .color(Theme.color(for: rule.sensor)), lineWidth: 1.5)
        }
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 4))
        .accessibilityHidden(true)
    }
}

// MARK: - Fan response (Settings)

/// The rules engine's response tuning, shown in the Settings window.
struct FanResponseSettingsView: View {
    @ObservedObject var viewModel: FanViewModel

    var body: some View {
        Form {
            Section {
                row("Rise command rate", $viewModel.maximumCommandRiseRatePercentPerSecond, 0.5...10, 0.5, "%/s")
                row("Fall command rate", $viewModel.maximumCommandFallRatePercentPerSecond, 0.5...10, 0.5, "%/s")
                row("Cooling hysteresis", $viewModel.coolingTemperatureHysteresis, 0...5, 0.5, "°C")
                row("Min. target change", $viewModel.minimumCommandChangePercent, 1...5, 1, "%")
                row("Cooling confirmation", $viewModel.coolingConfirmationSeconds, 0...15, 1, "s")
            } footer: {
                Text("Temperature rises use the faster rise rate. A lower target must persist for the selected cooling confirmation time before the gentler fall rate begins; 0 s disables this hold. Requests of 90% or more are applied immediately.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func row(
        _ title: String,
        _ value: Binding<Double>,
        _ range: ClosedRange<Double>,
        _ step: Double,
        _ unit: String
    ) -> some View {
        LabeledContent {
            HStack {
                Slider(value: value, in: range, step: step)
                    .labelsHidden()
                Text(verbatim: "\(value.wrappedValue.formatted(.number.precision(.fractionLength(1)))) \(unit)")
                    .monospacedDigit()
                    .frame(width: 64, alignment: .trailing)
            }
        } label: {
            Text(L10n.text(title))
        }
    }
}
