import SwiftUI

// MARK: - Auto-Trigger Rules Engine Views
struct RulesEngineView: View {
    @ObservedObject var viewModel: FanViewModel
    /// Matches the main window's side padding: 16 pt in the compact layout, 24 otherwise (P1-15).
    var horizontalPadding: CGFloat = 24
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Image(systemName: "slider.horizontal.3")
                            .foregroundColor(.purple)
                        Text("Auto-Trigger Rules Engine")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                    }
                    Text("Automatically override fan speeds when sensors cross temperature thresholds.")
                        .font(.system(size: 11))
                        .foregroundColor(.gray)
                }
                
                Spacer()
                
                Toggle("", isOn: $viewModel.isRulesEngineEnabled)
                    .toggleStyle(SwitchToggleStyle(tint: .purple))
            }
            
            if viewModel.isRulesEngineEnabled {
                VStack(spacing: 12) {
                    FanResponseSettingsView(viewModel: viewModel)

                    ForEach($viewModel.rules) { $rule in
                        RuleRowView(rule: $rule, onDelete: {
                            if let idx = viewModel.rules.firstIndex(where: { $0.id == rule.id }) {
                                viewModel.rules.remove(at: idx)
                            }
                        })
                    }
                    
                    Button(action: {
                        withAnimation {
                            viewModel.rules.append(TriggerRule(isEnabled: true, sensor: .cpu, thresholdTemp: 60.0, targetSpeedPercent: 50.0))
                        }
                    }) {
                        HStack {
                            Image(systemName: "plus.circle.fill")
                            Text("Add Custom Trigger Rule")
                        }
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.purple)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(Color.purple.opacity(0.1))
                        .cornerRadius(8)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(20)
        .background(Color.white.opacity(0.02))
        .cornerRadius(16)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(viewModel.isRulesEngineEnabled ? Color.purple.opacity(0.2) : Color.white.opacity(0.04), lineWidth: 1)
        )
        .padding(.horizontal, horizontalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct FanResponseSettingsView: View {
    @ObservedObject var viewModel: FanViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "gauge.with.dots.needle.33percent")
                    .foregroundColor(.purple)
                Text("Fan response")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
            }

            HStack(spacing: 16) {
                responseControl(
                    title: "Rise command rate",
                    value: $viewModel.maximumCommandRiseRatePercentPerSecond,
                    range: 0.5...10.0,
                    step: 0.5,
                    tint: .teal,
                    unit: "%/s"
                )

                responseControl(
                    title: "Fall command rate",
                    value: $viewModel.maximumCommandFallRatePercentPerSecond,
                    range: 0.5...10.0,
                    step: 0.5,
                    tint: .purple,
                    unit: "%/s"
                )
            }

            HStack(spacing: 16) {
                responseControl(
                    title: "Cooling hysteresis",
                    value: $viewModel.coolingTemperatureHysteresis,
                    range: 0.0...5.0,
                    step: 0.5,
                    tint: .orange,
                    unit: "°C"
                )

                responseControl(
                    title: "Min. target change",
                    value: $viewModel.minimumCommandChangePercent,
                    range: 1.0...5.0,
                    step: 1.0,
                    tint: .purple,
                    unit: "%"
                )
            }

            HStack {
                responseControl(
                    title: "Cooling confirmation",
                    value: $viewModel.coolingConfirmationSeconds,
                    range: 0.0...15.0,
                    step: 1.0,
                    tint: .blue,
                    unit: "s"
                )
                Spacer()
            }

            Text("Temperature rises use the faster rise rate. A lower target must persist for the selected cooling confirmation time before the gentler fall rate begins; 0 s disables this hold. Requests of 90% or more are applied immediately.")
                .font(.system(size: 10))
                .foregroundColor(.gray)
        }
        .padding(12)
        .background(Color.purple.opacity(0.06))
        .cornerRadius(12)
    }

    private func responseControl(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        tint: Color,
        unit: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.text(title))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.gray)
                Spacer()
                Text("\(value.wrappedValue, specifier: "%.1f") \(unit)")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(tint)
            }
            Slider(value: value, in: range, step: step)
                .accentColor(tint)
        }
        .frame(maxWidth: .infinity)
    }
}

struct RuleRowView: View {
    @Binding var rule: TriggerRule
    var onDelete: () -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header Row: Toggle, Sensor, Rule Type, Trash
            HStack(spacing: 12) {
                Toggle("", isOn: $rule.isEnabled)
                    .toggleStyle(SwitchToggleStyle(tint: .green))
                    .labelsHidden()
                
                Text("If")
                    .font(.system(size: 13))
                    .foregroundColor(.gray)
                
                Picker("", selection: $rule.sensor) {
                    ForEach(TriggerRule.SensorType.allCases, id: \.self) { type in
                        Text(L10n.text(type.rawValue)).tag(type)
                    }
                }
                .pickerStyle(MenuPickerStyle())
                .frame(width: 85)
                .background(Color.white.opacity(0.05))
                .cornerRadius(6)
                
                Picker("", selection: $rule.ruleType) {
                    Text("Threshold").tag(TriggerRule.RuleType.threshold)
                    Text("Curve (Min/Max)").tag(TriggerRule.RuleType.curve)
                }
                .pickerStyle(MenuPickerStyle())
                .frame(width: 140)
                .background(Color.white.opacity(0.05))
                .cornerRadius(6)
                
                Spacer()
                
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .foregroundColor(.red.opacity(0.7))
                        .padding(6)
                        .background(Color.red.opacity(0.1))
                        .cornerRadius(6)
                }
                .buttonStyle(PlainButtonStyle())
            }
            
            // Details Row
            if rule.ruleType == .threshold {
                VStack(spacing: 8) {
                    HStack(spacing: 12) {
                        Spacer().frame(width: 48)
                        Text("If temp ≥")
                            .font(.system(size: 13))
                            .foregroundColor(.gray)
                        
                        Text("\(Int(rule.thresholdTemp))°C")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 36)
                        
                        Slider(value: $rule.thresholdTemp, in: 30...95, step: 1)
                            .accentColor(.purple)
                    }
                    
                    HStack(spacing: 12) {
                        Spacer().frame(width: 48)
                        Text("Set speed to")
                            .font(.system(size: 13))
                            .foregroundColor(.gray)
                        
                        Text("\(Int(rule.targetSpeedPercent))%")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 36)
                        
                        Slider(value: $rule.targetSpeedPercent, in: 0...100, step: 5)
                            .accentColor(.purple)
                    }
                }
            } else {
                VStack(spacing: 8) {
                    HStack(spacing: 12) {
                        Spacer().frame(width: 48)
                        Text("Temp range:")
                            .font(.system(size: 13))
                            .foregroundColor(.gray)
                            .frame(width: 80, alignment: .leading)
                        
                        Text("\(Int(rule.minTemp))°C")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.teal)
                            .frame(width: 36)
                        
                        Slider(value: $rule.minTemp, in: 30...Double(max(30, Int(rule.maxTemp) - 5)), step: 1)
                            .accentColor(.teal)
                        
                        Text("to")
                            .font(.system(size: 12))
                            .foregroundColor(.gray)
                        
                        Text("\(Int(rule.maxTemp))°C")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.red)
                            .frame(width: 36)
                        
                        Slider(value: $rule.maxTemp, in: Double(min(95, Int(rule.minTemp) + 5))...95, step: 1)
                            .accentColor(.red)
                    }
                    
                    HStack(spacing: 12) {
                        Spacer().frame(width: 48)
                        Text("Speed range:")
                            .font(.system(size: 13))
                            .foregroundColor(.gray)
                            .frame(width: 80, alignment: .leading)
                        
                        Text("\(Int(rule.minSpeedPercent))%")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.teal)
                            .frame(width: 36)
                        
                        Slider(value: $rule.minSpeedPercent, in: 0...Double(max(0, Int(rule.maxSpeedPercent) - 5)), step: 5)
                            .accentColor(.teal)
                        
                        Text("to")
                            .font(.system(size: 12))
                            .foregroundColor(.gray)
                        
                        Text("\(Int(rule.maxSpeedPercent))%")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.red)
                            .frame(width: 36)
                        
                        Slider(value: $rule.maxSpeedPercent, in: Double(min(100, Int(rule.minSpeedPercent) + 5))...100, step: 5)
                            .accentColor(.red)
                    }
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.02))
        .cornerRadius(12)
    }
}
