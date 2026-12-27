import HealthKit
import XCTest
@testable import HangTen

final class HealthKitServiceTests: XCTestCase {
    private let workoutID = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!
    private let startDate = Date(timeIntervalSinceReferenceDate: 1_000)
    private let endDate = Date(timeIntervalSinceReferenceDate: 1_600)

    deinit {}

    func testMapperPreservesHangTenMetadataAndSessionID() {
        let sessionID = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
        let record = record(
            metadata: [
                HKMetadataKeyWorkoutBrandName: HangTenHealthMetadata.brandName,
                HangTenHealthMetadata.planNameKey: "Metolius Sequence",
                HangTenHealthMetadata.sessionIDKey: sessionID.uuidString
            ]
        )

        XCTAssertEqual(record.id, workoutID)
        XCTAssertEqual(record.startDate, startDate)
        XCTAssertEqual(record.endDate, endDate)
        XCTAssertEqual(record.brandName, HangTenHealthMetadata.brandName)
        XCTAssertEqual(record.planTitle, "Metolius Sequence")
        XCTAssertEqual(record.sessionID, sessionID)
        XCTAssertTrue(record.isHangTen)
    }

    func testMapperKeepsLegacyHangTenRecordWithoutSessionID() {
        let record = record(
            metadata: [
                HKMetadataKeyWorkoutBrandName: HangTenHealthMetadata.brandName,
                HangTenHealthMetadata.planNameKey: "Legacy Sequence"
            ]
        )

        XCTAssertNil(record.sessionID)
        XCTAssertTrue(record.isHangTen)
    }

    func testMapperRejectsWorkoutFromAnotherBrand() {
        let record = record(
            metadata: [
                HKMetadataKeyWorkoutBrandName: "Other App",
                HangTenHealthMetadata.planNameKey: "Metolius Sequence"
            ]
        )

        XCTAssertFalse(record.isHangTen)
    }

    func testWorkoutMetadataUsesStableNamespacedSyncIdentifierAndVersion() throws {
        let sessionID = UUID()
        let basicMetadata = HealthKitService.basicWorkoutMetadata(title: "Plan", sessionID: sessionID)
        let metadata = try HealthKitService.workoutMetadata(
            title: "Plan", sessionID: sessionID, boardID: "board", boardName: "Board",
            activitySegments: []
        )

        for candidate in [basicMetadata, metadata] {
            XCTAssertEqual(candidate[HKMetadataKeySyncIdentifier] as? String,
                           "com.hangten.workout.session.\(sessionID.uuidString)")
            XCTAssertEqual(candidate[HKMetadataKeySyncVersion] as? Int, 1)
            XCTAssertEqual(candidate[HangTenHealthMetadata.sessionIDKey] as? String, sessionID.uuidString)
        }
    }

    func testMapperRejectsNonFunctionalStrengthWorkout() {
        let record = record(
            activityType: .running,
            metadata: [
                HKMetadataKeyWorkoutBrandName: HangTenHealthMetadata.brandName,
                HangTenHealthMetadata.planNameKey: "Metolius Sequence"
            ]
        )

        XCTAssertFalse(record.isHangTen)
    }

    func testHangTenWorkoutPredicateTargetsFunctionalStrengthTraining() {
        let predicate = HealthKitService.hangTenWorkoutPredicate()

        XCTAssertEqual(
            predicate.predicateFormat,
            "\(HKPredicateKeyPathWorkoutType) == \(HKWorkoutActivityType.functionalStrengthTraining.rawValue)"
        )
    }

    func testReadErrorMapsHealthDataUnavailableToReadNotSupported() {
        let error = NSError(
            domain: HKErrorDomain,
            code: HKError.errorHealthDataUnavailable.rawValue
        )

        let mappedError = HealthKitService.readError(from: error)

        XCTAssertEqual(mappedError as? HealthWorkoutReadError, .readNotSupported)
    }

    func testReadErrorPreservesOtherHealthKitErrors() {
        let error = NSError(
            domain: HKErrorDomain,
            code: HKError.errorAuthorizationDenied.rawValue
        )

        let mappedError = HealthKitService.readError(from: error) as NSError

        XCTAssertEqual(mappedError.domain, error.domain)
        XCTAssertEqual(mappedError.code, error.code)
    }

    private func record(
        activityType: HKWorkoutActivityType = .functionalStrengthTraining,
        metadata: [String: Any]
    ) -> HealthWorkoutRecord {
        HealthKitService.record(
            id: workoutID,
            activityTypeRawValue: activityType.rawValue,
            metadata: metadata,
            startDate: startDate,
            endDate: endDate
        )
    }
}
