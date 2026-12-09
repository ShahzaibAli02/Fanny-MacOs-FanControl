import SwiftUI
import Charts

/// Equatable so SwiftUI skips this view while only the live values change: the history only
/// changes every 30 s, but the view model publishes every second (P2-4). The rolling window
/// therefore advances with each new 30 s sample.
struct TempHistoryChartView: View, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.compactLayout == rhs.compactLayout
            && lhs.liveFanTargetPercent == rhs.liveFanTargetPercent
            && lhs.history.count == rhs.history.count
            && lhs.history.first?.id == rhs.history.first?.id
            && lhs.history.last?.id == rhs.history.last?.id
    }

    private let summaryLabelWidth: CGFloat = 48

    enum ChartSeries: Hashable {
        case sensor(TriggerRule.SensorType)
        case fanTarget
    }

    private enum TimeWindow: String, CaseIterable, Identifiable {
        case thirtyMinutes
        case oneHour
        case twoHours
        case twelveHours
        case twentyFourHours

        var id: String { rawValue }

        var interval: TimeInterval {
            switch self {
            case .thirtyMinutes: return 30 * 60
            case .oneHour: return 60 * 60
            case .twoHours: return 2 * 60 * 60
            case .twelveHours: return 12 * 60 * 60
            case .twentyFourHours: return 24 * 60 * 60
            }
        }

        var label: String {
            switch self {
            case .thirtyMinutes: return L10n.text("Last 30 min")
            case .oneHour: return L10n.text("Last hour")
            case .twoHours: return L10n.text("Last 2 hours")
            case .twelveHours: return L10n.text("Last 12 hours")
            case .twentyFourHours: return L10n.text("Last 24 hours")
            }
        }
    }

    let history: [TempRecord]
    let compactLayout: Bool
    /// The fan target now (rounded by the view model), so "Now" doesn't wait for the next 30 s
    /// history sample (UI-16).
    var liveFanTargetPercent: Double? = nil

    @State private var hoveredTime: Date? = nil
    @AppStorage("temperatureHistoryDisplayWindow") private var timeWindowRawValue = TimeWindow.twoHours.rawValue
    @AppStorage("showCPUHistory") private var showCPUHistory = true
    @AppStorage("showGPUHistory") private var showGPUHistory = true
    @AppStorage("showBatteryHistory") private var showBatteryHistory = true
    @AppStorage("showFanTargetHistory") private var showFanTargetHistory = true

    struct ChartPoint: Identifiable {
        let id: String
        let series: ChartSeries
        let time: Date
        let value: Double
        /// Lines are broken where samples are missing for longer than `maximumGap`
        /// (app closed, sleep), instead of drawing a straight line across the gap (UI-7).
        var segment = 0
    }

    private static let maximumGap: TimeInterval = 90

    private static func segmented(_ points: [ChartPoint]) -> [ChartPoint] {
        var segment = 0
        var previous: Date? = nil
        return points.map { point in
            if let previous, point.time.timeIntervalSince(previous) > maximumGap { segment += 1 }
            previous = point.time
            var copy = point
            copy.segment = segment
            return copy
        }
    }

    private var selectedTimeWindow: TimeWindow {
        TimeWindow(rawValue: timeWindowRawValue) ?? .twoHours
    }

    private var selectedSensors: [TriggerRule.SensorType] {
        var sensors: [TriggerRule.SensorType] = []
        if showCPUHistory { sensors.append(.cpu) }
        if showGPUHistory { sensors.append(.gpu) }
        if showBatteryHistory { sensors.append(.battery) }
        return sensors
    }

    // Built once: a DateFormatter is costly to create, and this is read on every redraw (P2-4).
    private static let timeOnlyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("HH:mm")
        return formatter
    }()
    private static let dateAndTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMM d HH:mm")
        return formatter
    }()

    private var timeFormatter: DateFormatter {
        selectedTimeWindow == .twentyFourHours ? Self.dateAndTimeFormatter : Self.timeOnlyFormatter
    }

    private func sensorName(_ sensor: TriggerRule.SensorType) -> String {
        switch sensor {
        case .cpu: return L10n.text("CPU")
        case .gpu: return L10n.text("GPU")
        case .battery: return L10n.text("Battery")
        }
    }

    private func sensorColor(_ sensor: TriggerRule.SensorType) -> Color {
        Theme.color(for: sensor)
    }

    private func sensorIcon(_ sensor: TriggerRule.SensorType) -> String {
        switch sensor {
        case .cpu: return "cpu"
        case .gpu: return "gauge.with.needle"
        case .battery: return "battery.100.bolt"
        }
    }

    private func seriesName(_ series: ChartSeries) -> String {
        switch series {
        case .sensor(let sensor): return sensorName(sensor)
        case .fanTarget: return L10n.text("Fan target")
        }
    }

    private func seriesColor(_ series: ChartSeries) -> Color {
        switch series {
        case .sensor(let sensor): return sensorColor(sensor)
        case .fanTarget: return Theme.fanColor
        }
    }

    private func value(for sensor: TriggerRule.SensorType, in record: TempRecord) -> Double? {
        switch sensor {
        case .cpu: return record.cpu
        case .gpu: return record.gpu
        case .battery: return record.battery
        }
    }

    private func points(
        for sensor: TriggerRule.SensorType,
        from windowStart: Date,
        through now: Date
    ) -> [ChartPoint] {
        history.compactMap { record in
            guard record.timestamp >= windowStart,
                  record.timestamp <= now,
                  let temperature = value(for: sensor, in: record) else {
                return nil
            }
            return ChartPoint(
                id: "\(record.id.uuidString)-\(sensor.rawValue)",
                series: .sensor(sensor),
                time: record.timestamp,
                value: temperature
            )
        }
    }

    private func fanTargetPoints(from windowStart: Date, through now: Date) -> [ChartPoint] {
        history.compactMap { record in
            guard record.timestamp >= windowStart,
                  record.timestamp <= now,
                  let targetPercent = record.fanTargetPercent,
                  (0.0...100.0).contains(targetPercent) else {
                return nil
            }
            return ChartPoint(
                id: "\(record.id.uuidString)-fan-target",
                series: .fanTarget,
                time: record.timestamp,
                value: targetPercent
            )
        }
    }

    private func points(
        for series: ChartSeries,
        from windowStart: Date,
        through now: Date
    ) -> [ChartPoint] {
        switch series {
        case .sensor(let sensor):
            return Self.segmented(points(for: sensor, from: windowStart, through: now))
        case .fanTarget:
            return Self.segmented(fanTargetPoints(from: windowStart, through: now))
        }
    }

    private var displayedSeries: [ChartSeries] {
        var series: [ChartSeries] = selectedSensors.map { ChartSeries.sensor($0) }
        if showFanTargetHistory { series.append(.fanTarget) }
        return series
    }

    private func pointsBySeries(
        _ series: [ChartSeries],
        from windowStart: Date,
        through now: Date
    ) -> [ChartSeries: [ChartPoint]] {
        var result: [ChartSeries: [ChartPoint]] = [:]
        for item in series {
            result[item] = points(for: item, from: windowStart, through: now)
        }
        return result
    }

    /// The point of each displayed series nearest the inspected instant, if any.
    private func hoverPoints(
        _ series: [ChartSeries],
        in pointsBySeries: [ChartSeries: [ChartPoint]]
    ) -> [ChartPoint] {
        guard let time = hoveredTime else { return [] }
        return series.compactMap { item -> ChartPoint? in
            pointsBySeries[item]?.min { first, second in
                abs(first.time.timeIntervalSince(time)) < abs(second.time.timeIntervalSince(time))
            }
        }
    }

    /// The latest point of each series, with the fan target replaced by its live value.
    private func livePoints(
        _ series: [ChartSeries],
        in pointsBySeries: [ChartSeries: [ChartPoint]],
        now: Date
    ) -> [ChartPoint] {
        series.compactMap { item -> ChartPoint? in
            if item == .fanTarget, let live = liveFanTargetPercent {
                return ChartPoint(id: "live-fan-target", series: .fanTarget, time: now, value: live)
            }
            return pointsBySeries[item]?.last
        }
    }

    /// What VoiceOver reads for the chart: each series' range in the window and its latest value.
    private func accessibilitySummary(
        _ series: [ChartSeries],
        in pointsBySeries: [ChartSeries: [ChartPoint]],
        latest: [ChartPoint]
    ) -> String {
        series.compactMap { item -> String? in
            guard let values = pointsBySeries[item]?.map(\.value),
                  let low = values.min(), let high = values.max(),
                  let now = latest.first(where: { $0.series == item })?.value else { return nil }
            return L10n.format(
                "%@: from %@ to %@, now %@",
                seriesName(item),
                formatted(low, series: item),
                formatted(high, series: item),
                formatted(now, series: item)
            )
        }
        .joined(separator: "; ")
    }

    private static func scaleMaximum(for points: [ChartPoint]) -> Double {
        let highest: Double = points.map(\.value).max() ?? 0
        return max(105.0, (highest / 5.0).rounded(.up) * 5.0)
    }

    var body: some View {
        // The graph is a rolling window ending at the present moment, rather
        // than a calendar-day view beginning at midnight.
        let now: Date = Date()
        let windowStart: Date = now.addingTimeInterval(-selectedTimeWindow.interval)
        let displayedSeries: [ChartSeries] = self.displayedSeries
        let pointsBySeries: [ChartSeries: [ChartPoint]] = self.pointsBySeries(
            displayedSeries, from: windowStart, through: now
        )
        let allPoints: [ChartPoint] = displayedSeries.flatMap { pointsBySeries[$0] ?? [] }
        let hoverPoints: [ChartPoint] = self.hoverPoints(displayedSeries, in: pointsBySeries)
        // This is the one values strip for the chart: live values normally,
        // or values at the inspected instant while the pointer is in the graph.
        let inspectionPoints: [ChartPoint] = hoverPoints.isEmpty
            ? livePoints(displayedSeries, in: pointsBySeries, now: now)
            : hoverPoints
        let chartScaleMaximum: Double = Self.scaleMaximum(for: allPoints)

        // The body is split into small helpers below: as one expression it was too large
        // for CI's compiler to type-check in reasonable time.
        VStack(alignment: .leading, spacing: 14) {
            header
            seriesToggleRow

            if selectedSensors.isEmpty && !showFanTargetHistory {
                emptyState(
                    icon: "chart.xyaxis.line",
                    message: "Select one or more series to display their history."
                )
            } else if allPoints.isEmpty {
                emptyState(
                    icon: "chart.xyaxis.line",
                    message: "No temperature data recorded in this time range yet."
                )
            } else {
                inspectionRow(inspectionPoints)
                rangeRow(pointsBySeries)

                Text("Shared scale: temperature in °C, and the fan target in % (limited to 100%).")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                historyChart(
                    pointsBySeries: pointsBySeries,
                    hoverPoints: hoverPoints,
                    allPoints: allPoints,
                    windowStart: windowStart,
                    now: now,
                    chartScaleMaximum: chartScaleMaximum
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Temperature history"))
                .accessibilityValue(Text(accessibilitySummary(
                    displayedSeries,
                    in: pointsBySeries,
                    latest: livePoints(displayedSeries, in: pointsBySeries, now: now)
                )))
            }
        }
        .onChange(of: displayedSeries) { _, _ in
            hoveredTime = nil
        }
        .onChange(of: timeWindowRawValue) { _, _ in
            hoveredTime = nil
        }
    }

    private var header: some View {
        HStack {
            HStack(spacing: 8) {
                Image(systemName: "chart.xyaxis.line")
                    .foregroundStyle(.secondary)
                Text("Temperature & fan target history")
                    .font(.headline)
            }

            Spacer()

            Picker("History duration", selection: $timeWindowRawValue) {
                ForEach(TimeWindow.allCases) { window in
                    Text(window.label).tag(window.rawValue)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: 112)
            .help(L10n.text("Choose the rolling time range shown in the graph"))
        }
    }

    private var seriesToggleRow: some View {
        HStack(spacing: 10) {
            Color.clear.frame(width: summaryLabelWidth, height: 1)
            sensorToggle(.cpu, isOn: $showCPUHistory)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            sensorToggle(.gpu, isOn: $showGPUHistory)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            sensorToggle(.battery, isOn: $showBatteryHistory)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            fanTargetToggle
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        // Match the inset of the value rows below so the columns line up.
        .padding(.horizontal, 8)
    }

    private func inspectionRow(_ inspectionPoints: [ChartPoint]) -> some View {
        let label: String = hoveredTime.map { timeFormatter.string(from: $0) } ?? L10n.text("Now")
        return HStack(spacing: 10) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: summaryLabelWidth, alignment: .leading)

            inspectionColumn(for: .sensor(.cpu), in: inspectionPoints)
            inspectionColumn(for: .sensor(.gpu), in: inspectionPoints)
            inspectionColumn(for: .sensor(.battery), in: inspectionPoints)
            inspectionColumn(for: .fanTarget, in: inspectionPoints)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.06))
        .cornerRadius(6)
    }

    private func rangeRow(_ pointsBySeries: [ChartSeries: [ChartPoint]]) -> some View {
        HStack(spacing: 10) {
            Text("Range")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: summaryLabelWidth, alignment: .leading)
            periodRangeColumn(for: .sensor(.cpu), points: pointsBySeries[.sensor(.cpu)])
            periodRangeColumn(for: .sensor(.gpu), points: pointsBySeries[.sensor(.gpu)])
            periodRangeColumn(for: .sensor(.battery), points: pointsBySeries[.sensor(.battery)])
            periodRangeColumn(for: .fanTarget, points: pointsBySeries[.fanTarget])
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.035))
        .cornerRadius(6)
    }

    private func historyChart(
        pointsBySeries: [ChartSeries: [ChartPoint]],
        hoverPoints: [ChartPoint],
        allPoints: [ChartPoint],
        windowStart: Date,
        now: Date,
        chartScaleMaximum: Double
    ) -> some View {
        Chart {
            sensorMarks(pointsBySeries)
            fanTargetMarks(pointsBySeries)
            hoverMarks(hoverPoints)
        }
        .chartXScale(domain: windowStart...now)
        .chartYScale(domain: 0.0...chartScaleMaximum)
        .chartXAxis { xAxisMarks }
        .chartYAxis { yAxisMarks }
        .chartOverlay { proxy in
            hoverOverlay(proxy: proxy, allPoints: allPoints)
        }
        .frame(height: compactLayout ? 160 : 240)
    }

    @ChartContentBuilder
    private func sensorMarks(_ pointsBySeries: [ChartSeries: [ChartPoint]]) -> some ChartContent {
        ForEach(selectedSensors, id: \.self) { sensor in
            ForEach(pointsBySeries[.sensor(sensor)] ?? []) { point in
                LineMark(
                    x: .value("Time", point.time),
                    y: .value("Temperature", point.value),
                    series: .value("Sensor", "\(sensor.rawValue)-\(point.segment)")
                )
                .foregroundStyle(sensorColor(sensor))
                .interpolationMethod(.monotone)
            }
        }
    }

    @ChartContentBuilder
    private func fanTargetMarks(_ pointsBySeries: [ChartSeries: [ChartPoint]]) -> some ChartContent {
        if showFanTargetHistory {
            ForEach(pointsBySeries[.fanTarget] ?? []) { point in
                LineMark(
                    x: .value("Time", point.time),
                    y: .value("Fan target", point.value),
                    series: .value("Series", "Fan target-\(point.segment)")
                )
                .foregroundStyle(Theme.fanColor)
                .lineStyle(StrokeStyle(lineWidth: 2.2))
                .interpolationMethod(.stepCenter)
            }
        }
    }

    @ChartContentBuilder
    private func hoverMarks(_ hoverPoints: [ChartPoint]) -> some ChartContent {
        if let hoveredTime {
            RuleMark(x: .value("Hover Time", hoveredTime))
                .foregroundStyle(Color.primary.opacity(0.25))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))

            ForEach(hoverPoints) { point in
                PointMark(
                    x: .value("Hover Time", point.time),
                    y: .value("Hover Value", point.value)
                )
                .foregroundStyle(seriesColor(point.series))
                .symbolSize(80)
            }
        }
    }

    /// The user's clock (12 or 24 h), with the weekday in the 24 h window (UI-6).
    private var axisDateFormat: Date.FormatStyle {
        selectedTimeWindow == .twentyFourHours
            ? .dateTime.weekday(.abbreviated).hour().minute()
            : .dateTime.hour().minute()
    }

    private var xAxisMarks: some AxisContent {
        AxisMarks(values: .automatic(desiredCount: 6)) { _ in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.8))
                .foregroundStyle(Color.primary.opacity(0.14))
            AxisTick(stroke: StrokeStyle(lineWidth: 0.8))
                .foregroundStyle(Color.primary.opacity(0.18))
            AxisValueLabel(format: axisDateFormat)
                .font(.caption2)
        }
    }

    private var yAxisMarks: some AxisContent {
        AxisMarks(values: .stride(by: 5)) { value in
            if let temperature = value.as(Double.self) {
                let roundedTemperature = Int(temperature.rounded())
                let isMajor = roundedTemperature.isMultiple(of: 10)
                AxisGridLine(stroke: StrokeStyle(lineWidth: isMajor ? 0.9 : 0.4))
                    .foregroundStyle(Color.primary.opacity(isMajor ? 0.18 : 0.08))
                if isMajor {
                    AxisTick(stroke: StrokeStyle(lineWidth: 0.9))
                        .foregroundStyle(Color.primary.opacity(0.22))
                    AxisValueLabel {
                        Text(temperature, format: .number.precision(.fractionLength(0)))
                            .font(.caption2)
                    }
                }
            }
        }
    }

    private func hoverOverlay(proxy: ChartProxy, allPoints: [ChartPoint]) -> some View {
        GeometryReader { _ in
            Rectangle()
                .fill(Color.clear)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            updateHoveredTime(at: value.location.x, using: proxy, from: allPoints)
                        }
                        .onEnded { _ in
                            hoveredTime = nil
                        }
                )
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        updateHoveredTime(at: location.x, using: proxy, from: allPoints)
                    case .ended:
                        hoveredTime = nil
                    }
                }
        }
    }

    private func sensorToggle(_ sensor: TriggerRule.SensorType, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Label(sensorName(sensor), systemImage: sensorIcon(sensor))
                .font(.callout)
                .foregroundStyle(sensorColor(sensor))
                .lineLimit(1)
        }
        .toggleStyle(CheckboxToggleStyle())
        .help(L10n.format("Show %@ temperature in the graph", sensorName(sensor)))
    }

    private var fanTargetToggle: some View {
        Toggle(isOn: $showFanTargetHistory) {
            Label("Fan target", systemImage: "fanblades")
                .font(.callout)
                .foregroundStyle(Theme.fanColor)
                .lineLimit(1)
        }
        .toggleStyle(CheckboxToggleStyle())
        .help(L10n.text("Show the highest requested fan speed as a percentage"))
    }

    private func emptyState(icon: String, message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.tertiary)
            Text(L10n.text(message))
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(height: compactLayout ? 56 : 72)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.05))
        .cornerRadius(8)
    }

    private func inspectionValue(_ point: ChartPoint) -> some View {
        HStack(spacing: 4) {
            Text(seriesName(point.series))
                .foregroundStyle(seriesColor(point.series))
            Text(verbatim: formatted(point.value, series: point.series))
                .fontWeight(.semibold)
                .monospacedDigit()
        }
        .font(.caption)
        .lineLimit(1)
    }

    private func inspectionColumn(for series: ChartSeries, in points: [ChartPoint]) -> some View {
        Group {
            if let point = points.first(where: { $0.series == series }) {
                inspectionValue(point)
            } else {
                Color.clear
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }

    private func periodRangeColumn(for series: ChartSeries, points: [ChartPoint]?) -> some View {
        Group {
            if let points, !points.isEmpty {
                periodRange(series: series, points: points)
            } else {
                Color.clear
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }

    private func periodRange(series: ChartSeries, points: [ChartPoint]) -> some View {
        let minimum = points.map(\.value).min() ?? 0
        let maximum = points.map(\.value).max() ?? 0
        return HStack(spacing: 4) {
            Text(seriesName(series))
                .foregroundStyle(seriesColor(series))
            Text(verbatim: "\(formatted(minimum, series: series))–\(formatted(maximum, series: series))")
                .fontWeight(.semibold)
                .monospacedDigit()
        }
        .font(.caption2)
        .lineLimit(1)
    }

    private func formatted(_ value: Double, series: ChartSeries) -> String {
        if series == .fanTarget {
            return (value / 100).formatted(.percent.precision(.fractionLength(1)))
        }
        return TemperatureText.celsiusString(value)
    }

    private func updateHoveredTime(
        at xPosition: CGFloat,
        using proxy: ChartProxy,
        from points: [ChartPoint]
    ) {
        guard let date: Date = proxy.value(atX: xPosition) else { return }
        hoveredTime = points.min {
            abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date))
        }?.time
    }
}
