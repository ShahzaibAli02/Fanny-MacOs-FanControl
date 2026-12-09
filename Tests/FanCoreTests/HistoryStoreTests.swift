import XCTest
@testable import FanCore

final class HistoryStoreTests: XCTestCase {
    private var directory: URL!
    private var defaults: UserDefaults!
    private let suite = "FanCoreTests.HistoryStore"

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        defaults.removePersistentDomain(forName: suite)
    }

    private var store: HistoryStore {
        HistoryStore(fileURL: directory.appendingPathComponent("nested/history.json"))
    }

    private func record(_ seconds: Double, cpu: Double? = 50, fan: Double? = 30) -> TempRecord {
        TempRecord(timestamp: Date(timeIntervalSinceReferenceDate: seconds), cpu: cpu, gpu: nil, battery: nil,
                   fanTargetPercent: fan)
    }

    func testEmptyWhenNothingStored() {
        XCTAssertEqual(store.load(migratingFrom: defaults), [])
    }

    func testSaveThenLoadRoundTrips() {
        let records = [record(0), record(30)]
        let store = self.store
        store.save(records)
        store.flush()
        XCTAssertEqual(store.load(migratingFrom: defaults), records)
    }

    func testMigratesLegacyDefaultsOnceAndRemovesKey() throws {
        let records = [record(0), record(30)]
        defaults.set(try JSONEncoder().encode(records), forKey: HistoryStore.legacyDefaultsKey)
        XCTAssertEqual(store.load(migratingFrom: defaults), records)
        XCTAssertNil(defaults.data(forKey: HistoryStore.legacyDefaultsKey))
        // The file now holds the history.
        XCTAssertEqual(store.load(migratingFrom: defaults), records)
    }

    func testFileWinsOverLegacyDefaults() throws {
        let store = self.store
        store.save([record(60)])
        store.flush()
        defaults.set(try JSONEncoder().encode([record(0)]), forKey: HistoryStore.legacyDefaultsKey)
        XCTAssertEqual(store.load(migratingFrom: defaults).count, 1)
        XCTAssertEqual(store.load(migratingFrom: defaults)[0].timestamp, Date(timeIntervalSinceReferenceDate: 60))
    }

    func testUnreadableFileGivesEmptyHistory() throws {
        let url = store.fileURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: url)
        XCTAssertEqual(store.load(migratingFrom: defaults), [])
    }

    func testCleanedDropsOldRecordsAndInvalidValues() {
        let now = Date(timeIntervalSinceReferenceDate: 100_000)
        let records = [
            record(100_000 - 90_000),              // older than 24 h
            record(99_000, cpu: 50, fan: 140),     // fan target out of range
            record(99_500, cpu: 500, fan: 20),     // CPU out of bounds
        ]
        let cleaned = HistoryStore.cleaned(records, retention: 86_400, now: now)
        XCTAssertEqual(cleaned.count, 2)
        XCTAssertEqual(cleaned[0].cpu, 50)
        XCTAssertNil(cleaned[0].fanTargetPercent)
        XCTAssertNil(cleaned[1].cpu)
        XCTAssertEqual(cleaned[1].fanTargetPercent, 20)
    }
}
