import SwiftUI

/// Design tokens (CLAUDE.md §6): spacing, radii, colors with one meaning each, and the
/// card surface. Views use these instead of raw numbers and hues.
enum Theme {
    enum Spacing {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
    }

    enum Radius {
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let large: CGFloat = 16
    }

    /// One color per sensor, shared by the chart, its legend, the gauges and the menu.
    static func color(for sensor: TriggerRule.SensorType) -> Color {
        switch sensor {
        case .cpu: return .orange
        case .gpu: return .pink
        case .battery: return .green
        }
    }

    /// The fan-target series and fan gauges.
    static let fanColor = Color.cyan

    /// Who controls the fans. The accent stays reserved for interactive controls.
    static func color(for owner: ControlOwner) -> Color {
        switch owner {
        case .system: return .secondary
        case .manual: return .orange
        case .rules: return .indigo
        }
    }

    /// The thermal scale, cool → hot, used wherever a temperature is shown.
    static func thermalColor(_ celsius: Double?) -> Color {
        guard let celsius else { return .secondary }
        switch celsius {
        case ..<50: return .teal
        case ..<70: return .green
        case ..<85: return .orange
        default: return .red
        }
    }
}

extension View {
    /// The standard card: system material, rounded, with a hairline border. Liquid Glass on
    /// macOS 26 and later.
    @ViewBuilder
    func card(padding: CGFloat = Theme.Spacing.l) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
        let content = self.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
        #if compiler(>=6.2)
        // Liquid Glass needs the macOS 26 SDK (Swift 6.2); older toolchains (CI) get the material.
        if #available(macOS 26, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(.separator, lineWidth: 0.5))
        }
        #else
        content
            .background(.regularMaterial, in: shape)
            .overlay(shape.strokeBorder(.separator, lineWidth: 0.5))
        #endif
    }
}

/// A temperature in the user's preferred unit (°C or °F from the locale), formatted for
/// their locale (UI-5). Values are always stored in °C.
enum TemperatureText {
    private static let formatter: MeasurementFormatter = {
        let formatter = MeasurementFormatter()
        formatter.numberFormatter.maximumFractionDigits = 0
        return formatter
    }()

    private static let preciseFormatter: MeasurementFormatter = {
        let formatter = MeasurementFormatter()
        formatter.numberFormatter.minimumFractionDigits = 1
        formatter.numberFormatter.maximumFractionDigits = 1
        return formatter
    }()

    /// Always °C, for places whose scale is in °C (the history chart's shared axis).
    private static let preciseCelsiusFormatter: MeasurementFormatter = {
        let formatter = MeasurementFormatter()
        formatter.unitOptions = .providedUnit
        formatter.numberFormatter.minimumFractionDigits = 1
        formatter.numberFormatter.maximumFractionDigits = 1
        return formatter
    }()

    static func celsiusString(_ celsius: Double) -> String {
        preciseCelsiusFormatter.string(from: Measurement(value: celsius, unit: UnitTemperature.celsius))
    }

    static func string(_ celsius: Double?, precise: Bool = false) -> String {
        guard let celsius else { return "—" }
        let measurement = Measurement(value: celsius, unit: UnitTemperature.celsius)
        return (precise ? preciseFormatter : formatter).string(from: measurement)
    }
}
