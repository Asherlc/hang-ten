import XCTest
@testable import HangTen

final class LocalWorkoutHistoryStoreTests: XCTestCase {
    private var suiteNames: [String] = []

    deinit {}

    override func tearDown() {
        for suiteName in suiteNames {
            UserDefaults().removePersistentDomain(forName: suiteName)
        }
        suiteNames.removeAll()
        super.tearDown()
    }

    func testRecordsRoundTripThroughUserDefaults() {
        let defaults = makeDefaults()
        let record = PendingWorkoutRecord(
            id: UUID(),
            planTitle: "Metolius Sequence",
            startDate: startDate,
            endDate: endDate,
            healthUploadAttempted: false,
            healthWorkoutUUID: nil
        )

        let firstStore = LocalWorkoutHistoryStore(defaults: defaults)
        firstStore.replace([record])

        XCTAssertEqual(LocalWorkoutHistoryStore(defaults: defaults).load(), [record])
    }

    func testReplacingWithEmptyArrayClearsPersistedRecords() {
        let defaults = makeDefaults()
        let record = PendingWorkoutRecord(
            id: UUID(),
            planTitle: "Metolius Sequence",
            startDate: startDate,
            endDate: endDate,
            healthUploadAttempted: false,
            healthWorkoutUUID: nil
        )
        let store = LocalWorkoutHistoryStore(defaults: defaults)

        store.replace([record])
        store.replace([])

        XCTAssertEqual(store.load(), [])
    }

    func testMalformedPayloadLoadsAsEmptyRecords() {
        let defaults = makeDefaults()
        defaults.set(Data("not-json".utf8), forKey: LocalWorkoutHistoryStore.defaultKey)

        XCTAssertEqual(LocalWorkoutHistoryStore(defaults: defaults).load(), [])
    }

    func testMixedArraySalvagesValidRecordsAndPreservesOriginalPayloadOnReplace() throws {
        let defaults = makeDefaults()
        let valid = PendingWorkoutRecord(
            id: UUID(), planTitle: "Keep me", startDate: startDate, endDate: endDate,
            healthUploadAttempted: false, healthWorkoutUUID: nil
        )
        let validData = try JSONEncoder().encode(valid)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: validData) as? [String: Any])
        let payload = try JSONSerialization.data(withJSONObject: [object, ["id": "broken"]])
        defaults.set(payload, forKey: LocalWorkoutHistoryStore.defaultKey)

        let store = LocalWorkoutHistoryStore(defaults: defaults)
        XCTAssertEqual(store.load(), [valid])
        XCTAssertNotNil(store.loadIssue)
        let new = PendingWorkoutRecord(
            id: UUID(), planTitle: "New completion", startDate: startDate, endDate: endDate,
            healthUploadAttempted: false, healthWorkoutUUID: nil
        )
        store.replace([valid, new])

        XCTAssertTrue((defaults.array(forKey: "\(LocalWorkoutHistoryStore.defaultKey).unread") as? [Data])?.contains(payload) == true)
        XCTAssertEqual(LocalWorkoutHistoryStore(defaults: defaults).load(), [valid, new])
        XCTAssertNotNil(LocalWorkoutHistoryStore(defaults: defaults).loadIssue)
    }

    func testRecoveredQueueCanBeUpdatedAndRemovedAcrossReloads() throws {
        let defaults = makeDefaults()
        let record = PendingWorkoutRecord(
            id: UUID(), planTitle: "Queued", startDate: startDate, endDate: endDate,
            healthUploadAttempted: false, healthWorkoutUUID: nil
        )
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
        defaults.set(try JSONSerialization.data(withJSONObject: [object, "bad"]), forKey: LocalWorkoutHistoryStore.defaultKey)
        let store = LocalWorkoutHistoryStore(defaults: defaults)
        var loaded = store.load()
        XCTAssertEqual(store.load(), loaded)
        loaded[0].healthWorkoutUUID = UUID()
        store.replace(loaded)

        let reloaded = LocalWorkoutHistoryStore(defaults: defaults)
        XCTAssertEqual(reloaded.load(), loaded)
        reloaded.replace([])
        XCTAssertEqual(LocalWorkoutHistoryStore(defaults: defaults).load(), [])
        XCTAssertNotNil(reloaded.loadIssue)
    }

    func testReplaceBeforeLoadQuarantinesCorruptionAndLaterCorruptionGetsAnotherCopy() {
        let defaults = makeDefaults()
        let key = LocalWorkoutHistoryStore.defaultKey
        let first = Data("first corrupt bytes".utf8)
        defaults.set(first, forKey: key)
        let store = LocalWorkoutHistoryStore(defaults: defaults)
        store.replace([])
        XCTAssertEqual(defaults.array(forKey: "\(key).unread") as? [Data], [first])

        let second = Data("second corrupt bytes".utf8)
        defaults.set(second, forKey: key)
        XCTAssertEqual(store.load(), [])
        XCTAssertEqual(defaults.array(forKey: "\(key).unread") as? [Data], [first, second])
    }

    private func makeDefaults() -> UserDefaults {
        let suiteName = "HangTenTests.LocalHistory.\(UUID().uuidString)"
        suiteNames.append(suiteName)
        return UserDefaults(suiteName: suiteName)!
    }

    private var startDate: Date {
        Date(timeIntervalSince1970: 1_700_000_000)
    }

    private var endDate: Date {
        Date(timeIntervalSince1970: 1_700_003_600)
    }
}
