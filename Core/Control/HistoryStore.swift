import Foundation

/// Temperature history on disk: `~/Library/Application Support/<bundle id>/history.json`,
/// written atomically on a background queue (KNOWN_ISSUES P2-3). It replaces the
/// `tempHistory` UserDefaults key, which is migrated once and then removed.
///
/// Foundation-only so it can be unit-tested (see `Package.swift`).
final class HistoryStore {
    /// The UserDefaults key the history used to live under.
    static let legacyDefaultsKey = "tempHistory"

    let fileURL: URL
    private let queue = DispatchQueue(label: "com.pair.FanControl.history", qos: .utility)

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// `~/Library/Application Support/<bundleIdentifier>/history.json`.
    static func defaultFileURL(bundleIdentifier: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent(bundleIdentifier, isDirectory: true)
            .appendingPathComponent("history.json")
    }

    /// Reads the history file. When there is none yet, imports the legacy UserDefaults value,
    /// writes it to the file and removes the key. Unreadable data gives an empty history.
    func load(migratingFrom defaults: UserDefaults) -> [TempRecord] {
        if let data = try? Data(contentsOf: fileURL) {
            return (try? JSONDecoder().decode([TempRecord].self, from: data)) ?? []
        }
        guard let legacy = defaults.data(forKey: Self.legacyDefaultsKey) else { return [] }
        let records = (try? JSONDecoder().decode([TempRecord].self, from: legacy)) ?? []
        // Remove the key only once the file is written, so a failed write loses nothing.
        if write(records) {
            defaults.removeObject(forKey: Self.legacyDefaultsKey)
        }
        return records
    }

    /// Writes in the background. Later saves land after earlier ones (serial queue).
    func save(_ records: [TempRecord]) {
        queue.async { [self] in
            _ = write(records)
        }
    }

    /// Waits for pending background saves (used at quit and in tests).
    func flush() {
        queue.sync {}
    }

    @discardableResult
    private func write(_ records: [TempRecord]) -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(records).write(to: fileURL, options: .atomic)
            return true
        } catch {
            FileHandle.standardError.write(Data("Fan Control: couldn't save history: \(error)\n".utf8))
            return false
        }
    }

    /// Drops records older than `retention` and samples that fail validation: each sensor is
    /// replayed through a fresh `TemperatureFilter`, and a fan target outside 0…100 is removed.
    static func cleaned(_ records: [TempRecord], retention: TimeInterval, now: Date) -> [TempRecord] {
        var cpuFilter = TemperatureFilter.dieTemperature()
        var gpuFilter = TemperatureFilter.dieTemperature()
        var batteryFilter = TemperatureFilter.batteryTemperature()

        func clean(_ candidate: Double?, _ filter: inout TemperatureFilter) -> Double? {
            guard let candidate else { return nil }
            return filter.accept(candidate) == candidate ? candidate : nil
        }

        let cutoff = now.addingTimeInterval(-retention)
        return records.map { record in
            TempRecord(
                id: record.id,
                timestamp: record.timestamp,
                cpu: clean(record.cpu, &cpuFilter),
                gpu: clean(record.gpu, &gpuFilter),
                battery: clean(record.battery, &batteryFilter),
                fanTargetPercent: record.fanTargetPercent.flatMap {
                    $0.isFinite && (0.0...100.0).contains($0) ? $0 : nil
                }
            )
        }
        .filter { $0.timestamp >= cutoff }
    }
}
