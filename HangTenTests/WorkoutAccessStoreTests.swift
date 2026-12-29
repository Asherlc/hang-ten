import XCTest
@testable import HangTen

final class WorkoutAccessStoreTests: XCTestCase {
    func testFirstAndSecondSavedWorkoutsRemainAvailableButThirdRequiresPurchase() {
        let defaults = UserDefaults(suiteName: "WorkoutAccessStoreTests.boundary")!
        defaults.removePersistentDomain(forName: "WorkoutAccessStoreTests.boundary")
        let store = WorkoutAccessStore(defaults: defaults)

        XCTAssertEqual(store.launchDecision(hasLifetimeEntitlement: false), .allowed)
        store.recordSavedFreeWorkout(hasLifetimeEntitlement: false)
        XCTAssertEqual(store.launchDecision(hasLifetimeEntitlement: false), .allowed)
        store.recordSavedFreeWorkout(hasLifetimeEntitlement: false)
        XCTAssertEqual(store.launchDecision(hasLifetimeEntitlement: false), .requiresPurchase)
    }

    func testLifetimeEntitlementAllowsWorkoutWithoutConsumingFreeCredit() {
        let defaults = UserDefaults(suiteName: "WorkoutAccessStoreTests.entitled")!
        defaults.removePersistentDomain(forName: "WorkoutAccessStoreTests.entitled")
        let store = WorkoutAccessStore(defaults: defaults)

        store.recordSavedFreeWorkout(hasLifetimeEntitlement: true)

        XCTAssertEqual(store.freeWorkoutsUsed, 0)
        XCTAssertEqual(store.launchDecision(hasLifetimeEntitlement: true), .allowed)
    }

    func testSavedFreeWorkoutCountPersistsAcrossStoreInstances() {
        let suiteName = "WorkoutAccessStoreTests.persistence"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let firstStore = WorkoutAccessStore(defaults: defaults)

        firstStore.recordSavedFreeWorkout(hasLifetimeEntitlement: false)

        let reloadedStore = WorkoutAccessStore(
            defaults: UserDefaults(suiteName: suiteName)!
        )
        XCTAssertEqual(reloadedStore.freeWorkoutsUsed, 1)
        XCTAssertEqual(
            reloadedStore.launchDecision(hasLifetimeEntitlement: false),
            .allowed
        )
    }

    func testSameSessionIDDoesNotConsumeCreditTwiceAcrossReloads() {
        let suiteName = "WorkoutAccessStoreTests.dedup"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let id = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        let store = WorkoutAccessStore(defaults: defaults)

        store.recordSavedFreeWorkout(id: id, hasLifetimeEntitlement: false)
        store.recordSavedFreeWorkout(id: id, hasLifetimeEntitlement: false)

        let reloaded = WorkoutAccessStore(defaults: UserDefaults(suiteName: suiteName)!)
        reloaded.recordSavedFreeWorkout(id: id, hasLifetimeEntitlement: false)

        XCTAssertEqual(reloaded.freeWorkoutsUsed, 1)
    }

    func testLegacyCountFallbackIsPreservedAndBounded() {
        let suiteName = "WorkoutAccessStoreTests.legacy"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(99, forKey: "HangTen.freeWorkoutsUsed.v1")

        let store = WorkoutAccessStore(defaults: defaults)

        XCTAssertEqual(store.freeWorkoutsUsed, 2)
        XCTAssertEqual(store.launchDecision(hasLifetimeEntitlement: false), .requiresPurchase)

        store.recordSavedFreeWorkout(
            id: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!,
            hasLifetimeEntitlement: false
        )
        XCTAssertEqual(store.freeWorkoutsUsed, 2)
        XCTAssertEqual(defaults.integer(forKey: "HangTen.freeWorkoutsUsed.v1"), 99)
    }

    func testLegacyCountOneMigratesThenNewIDConsumesSecondCredit() {
        let suiteName = "WorkoutAccessStoreTests.legacy-migration"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(1, forKey: "HangTen.freeWorkoutsUsed.v1")
        let existing = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001")!
        let fresh = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000002")!

        let store = WorkoutAccessStore(defaults: defaults)
        // Simulate a session that was saved under legacy counting; its ID is recorded now.
        store.recordSavedFreeWorkout(id: existing, hasLifetimeEntitlement: false)
        XCTAssertEqual(store.freeWorkoutsUsed, 2)
        XCTAssertEqual(defaults.integer(forKey: "HangTen.freeWorkoutsUsed.v1"), 2)

        // Relaunch: duplicate of the known ID must not change count.
        let reloaded = WorkoutAccessStore(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertEqual(reloaded.freeWorkoutsUsed, 2)
        reloaded.recordSavedFreeWorkout(id: existing, hasLifetimeEntitlement: false)
        XCTAssertEqual(reloaded.freeWorkoutsUsed, 2)

        // A genuinely new session would be blocked at the limit.
        reloaded.recordSavedFreeWorkout(id: fresh, hasLifetimeEntitlement: false)
        XCTAssertEqual(reloaded.freeWorkoutsUsed, 2)
    }

    func testInterruptedPartialReceiptRetryCountsOnlyRecordedIDs() {
        let suiteName = "WorkoutAccessStoreTests.interrupted"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let first = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001")!
        let second = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000002")!

        // Persist a real receipt via the API, then force legacy mirror stale to simulate
        // interruption before mirror/reload coordination.
        let seeded = WorkoutAccessStore(defaults: defaults)
        seeded.recordSavedFreeWorkout(id: first, hasLifetimeEntitlement: false)
        defaults.set(0, forKey: "HangTen.freeWorkoutsUsed.v1")

        let store = WorkoutAccessStore(defaults: defaults)
        XCTAssertEqual(store.freeWorkoutsUsed, 1)
        XCTAssertTrue(store.hasRecordedSavedFreeWorkout(id: first))
        XCTAssertFalse(store.hasRecordedSavedFreeWorkout(id: second))

        // Retry after reload must record the second session once.
        let reloaded = WorkoutAccessStore(defaults: UserDefaults(suiteName: suiteName)!)
        reloaded.recordSavedFreeWorkout(id: second, hasLifetimeEntitlement: false)
        reloaded.recordSavedFreeWorkout(id: second, hasLifetimeEntitlement: false)

        XCTAssertEqual(reloaded.freeWorkoutsUsed, 2)
        XCTAssertEqual(reloaded.launchDecision(hasLifetimeEntitlement: false), .requiresPurchase)
        XCTAssertEqual(defaults.integer(forKey: "HangTen.freeWorkoutsUsed.v1"), 2)
    }
}
