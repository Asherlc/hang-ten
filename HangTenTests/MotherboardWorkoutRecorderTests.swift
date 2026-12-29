import XCTest
@testable import HangTen

final class MotherboardWorkoutRecorderTests: XCTestCase {
    func testSelfPacedForceUsesObservedSampleTimeWhileNavigationClockWaits() {
        var recorder = MotherboardWorkoutRecorder(configuration: .init(thresholdKGF: 2.5, releaseRatio: 0.8, debounceDuration: 0, mergeGapDuration: 0))
        recorder.consume(measurement(load: 3, at: 0), stepID: "manual", plannedActiveDuration: 0,
            workoutElapsed: 0, stepStartElapsed: 0, isActive: true)
        recorder.consume(measurement(load: 3, at: 30), stepID: "manual", plannedActiveDuration: 0,
            workoutElapsed: 0, stepStartElapsed: 0, isActive: true)
        XCTAssertEqual(recorder.recordedWorkStepIDs, ["manual"])
        recorder.pause(at: 0)
        XCTAssertEqual(recorder.recordedWorkStepIDs, ["manual"])
        recorder.consume(measurement(load: 3, at: 100), stepID: "manual", plannedActiveDuration: 0,
            workoutElapsed: 0, stepStartElapsed: 0, isActive: true)
        recorder.consume(measurement(load: 3, at: 105), stepID: "manual", plannedActiveDuration: 0,
            workoutElapsed: 0, stepStartElapsed: 0, isActive: true)
        recorder.consume(measurement(load: 0, at: 106), stepID: "manual", plannedActiveDuration: 0,
            workoutElapsed: 0, stepStartElapsed: 0, isActive: true)
        let result = recorder.finish(at: 0)
        XCTAssertEqual(result[0].plannedActiveDuration, 0)
        XCTAssertEqual(result[0].intervals.map(\.duration), [30, 6])
        XCTAssertEqual(result[0].actualLoadedDuration, 36)
    }
    private func measurement(load: Double, at time: TimeInterval) -> MotherboardMeasurement {
        MotherboardMeasurement(
            timestamp: Date(timeIntervalSince1970: time),
            sampleNumber: UInt16(time),
            batteryValue: 90,
            sensorLoadsKGF: [load, 0, 0, 0],
            aggregateLoadKGF: load
        )
    }

    private func gapTimeoutRecorder(
        configuration: MotherboardDetectionConfiguration
    ) -> MotherboardWorkoutRecorder {
        MotherboardWorkoutRecorder(
            configuration: configuration,
            streamGapTimeout: FreeformWorkout.recordingGapTimeout(for: .motherboard)
        )
    }

    func testLoadedIntervalsUseMeasurementTimesWithoutChangingScheduledDuration() {
        var recorder = MotherboardWorkoutRecorder(configuration: .init(thresholdKGF: 2.5, releaseRatio: 0.8, debounceDuration: 0, mergeGapDuration: 0))
        recorder.consume(measurement(load: 3, at: 1), stepID: "step", plannedActiveDuration: 7, workoutElapsed: 1, isActive: true)
        recorder.consume(measurement(load: 3, at: 6), stepID: "step", plannedActiveDuration: 7, workoutElapsed: 6, isActive: true)
        recorder.consume(measurement(load: 0, at: 7), stepID: "step", plannedActiveDuration: 7, workoutElapsed: 7, isActive: true)

        let result = recorder.finish(at: 7)
        XCTAssertEqual(result[0].plannedActiveDuration, 7)
        XCTAssertEqual(result[0].intervals, [LoadInterval(start: 1, end: 7)])
        XCTAssertEqual(result[0].intervals[0].duration, 6, accuracy: 0.0001)
        XCTAssertEqual(result[0].peakLoadKGF ?? -1, 3, accuracy: 0.0001)
    }

    func testRestSamplesDoNotCreateIntervalsAndDisconnectMarksLaterStepInterrupted() {
        var recorder = MotherboardWorkoutRecorder(configuration: .init(thresholdKGF: 2.5, releaseRatio: 0.8, debounceDuration: 0, mergeGapDuration: 0))
        recorder.consume(measurement(load: 10, at: 1), stepID: "hang", plannedActiveDuration: 5, workoutElapsed: 1, isActive: true)
        recorder.endStep(stepID: "hang", at: 2)
        recorder.consume(measurement(load: 10, at: 3), stepID: "rest", plannedActiveDuration: 5, workoutElapsed: 3, isActive: false)
        recorder.interrupt(at: 4)

        let result = recorder.finish(at: 4)
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result[0].status, .measured)
        XCTAssertEqual(result[1].status, .interrupted)
        XCTAssertTrue(result[1].intervals.isEmpty)
    }

    func testFinishKeepsRestOnlyStepUnmeasured() {
        var recorder = MotherboardWorkoutRecorder()
        recorder.consume(measurement(load: 10, at: 3), stepID: "rest", plannedActiveDuration: 5, workoutElapsed: 3, isActive: false)

        let result = recorder.finish(at: 5)
        XCTAssertEqual(result[0].status, .unmeasured)
        XCTAssertTrue(result[0].intervals.isEmpty)
        XCTAssertEqual(result[0].sampleCount, 0)
    }

    func testDebounceUsesReleaseHysteresisAndTracksActiveSamples() {
        var recorder = MotherboardWorkoutRecorder(configuration: .init(thresholdKGF: 5, releaseRatio: 0.8, debounceDuration: 1, mergeGapDuration: 0))
        recorder.consume(measurement(load: 5, at: 1), stepID: "step", plannedActiveDuration: 10, workoutElapsed: 1, isActive: true)
        recorder.consume(measurement(load: 6, at: 2), stepID: "step", plannedActiveDuration: 10, workoutElapsed: 2, isActive: true)
        recorder.consume(measurement(load: 4.5, at: 3), stepID: "step", plannedActiveDuration: 10, workoutElapsed: 3, isActive: true)
        recorder.consume(measurement(load: 3, at: 4), stepID: "step", plannedActiveDuration: 10, workoutElapsed: 4, isActive: true)
        recorder.consume(measurement(load: 3, at: 5), stepID: "step", plannedActiveDuration: 10, workoutElapsed: 5, isActive: true)

        let result = recorder.finish(at: 5)[0]
        XCTAssertEqual(result.intervals, [LoadInterval(start: 1, end: 4)])
        XCTAssertEqual(result.peakLoadKGF ?? -1, 6, accuracy: 0.0001)
        XCTAssertEqual(result.sampleCount, 5)
    }

    func testShortGapsMergeAndEndStepClipsToPlannedTimerBoundary() {
        var recorder = MotherboardWorkoutRecorder(configuration: .init(thresholdKGF: 2.5, releaseRatio: 0.8, debounceDuration: 0, mergeGapDuration: 2))
        recorder.consume(measurement(load: 3, at: 10), stepID: "step", plannedActiveDuration: 5, workoutElapsed: 10, isActive: true)
        recorder.consume(measurement(load: 0, at: 11), stepID: "step", plannedActiveDuration: 5, workoutElapsed: 11, isActive: true)
        recorder.consume(measurement(load: 3, at: 12), stepID: "step", plannedActiveDuration: 5, workoutElapsed: 12, isActive: true)
        recorder.endStep(stepID: "step", at: 20)

        let result = recorder.finish(at: 20)[0]
        XCTAssertEqual(result.intervals, [LoadInterval(start: 10, end: 15)])
        XCTAssertEqual(result.status, .measured)
    }

    func testLateFirstSampleClipsToExplicitScheduledActiveBoundary() {
        var recorder = MotherboardWorkoutRecorder(configuration: .init(thresholdKGF: 2.5, releaseRatio: 0.8, debounceDuration: 0, mergeGapDuration: 0))
        recorder.consume(measurement(load: 3, at: 10), stepID: "step", plannedActiveDuration: 5, workoutElapsed: 4, stepStartElapsed: 0, isActive: true)
        recorder.consume(measurement(load: 3, at: 12), stepID: "step", plannedActiveDuration: 5, workoutElapsed: 6, stepStartElapsed: 0, isActive: true)
        recorder.pause(at: 6)

        let result = recorder.finish(at: 6)[0]
        XCTAssertEqual(result.intervals, [LoadInterval(start: 4, end: 5)])
    }

    func testPauseFlushesAndPreventsMergeAcrossResume() {
        var recorder = MotherboardWorkoutRecorder(configuration: .init(thresholdKGF: 2.5, releaseRatio: 0.8, debounceDuration: 0, mergeGapDuration: 2))
        recorder.consume(measurement(load: 3, at: 1), stepID: "step", plannedActiveDuration: 10, workoutElapsed: 1, stepStartElapsed: 0, isActive: true)
        recorder.pause(at: 2)
        recorder.consume(measurement(load: 3, at: 10), stepID: "step", plannedActiveDuration: 10, workoutElapsed: 2, stepStartElapsed: 0, isActive: true)
        recorder.consume(measurement(load: 0, at: 11), stepID: "step", plannedActiveDuration: 10, workoutElapsed: 3, stepStartElapsed: 0, isActive: true)

        let result = recorder.finish(at: 3)[0]
        XCTAssertEqual(result.intervals, [
            LoadInterval(start: 1, end: 2),
            LoadInterval(start: 2, end: 3)
        ])
    }

    func testLivePeakResetsWhenActiveStepChanges() {
        var recorder = MotherboardWorkoutRecorder(configuration: .init(thresholdKGF: 2.5, releaseRatio: 0.8, debounceDuration: 0, mergeGapDuration: 0))
        recorder.consume(measurement(load: 10, at: 1), stepID: "first", plannedActiveDuration: 5, workoutElapsed: 1, stepStartElapsed: 0, isActive: true)
        recorder.pause(at: 5)
        recorder.consume(measurement(load: 3, at: 6), stepID: "second", plannedActiveDuration: 5, workoutElapsed: 6, stepStartElapsed: 5, isActive: true)

        XCTAssertEqual(recorder.currentPeakLoadKGF, 3)
        let results = recorder.finish(at: 6)
        XCTAssertEqual(results[0].peakLoadKGF, 10)
        XCTAssertEqual(results[1].peakLoadKGF, 3)
    }

    func testReconnectDoesNotPreventLaterStepFromBeingInterrupted() {
        var recorder = MotherboardWorkoutRecorder(configuration: .init(thresholdKGF: 2.5, releaseRatio: 0.8, debounceDuration: 0, mergeGapDuration: 0))
        recorder.consume(measurement(load: 4, at: 1), stepID: "first", plannedActiveDuration: 5, workoutElapsed: 1, stepStartElapsed: 0, isActive: true)
        recorder.interrupt(at: 2)

        recorder.consume(measurement(load: 4, at: 6), stepID: "second", plannedActiveDuration: 5, workoutElapsed: 6, stepStartElapsed: 5, isActive: true)
        recorder.interrupt(at: 7)

        let results = recorder.finish(at: 7)
        XCTAssertEqual(results.map(\.status), [.interrupted, .interrupted])
    }

    func testInterruptionCanPersistCurrentStepBeforeItsFirstSample() {
        var recorder = MotherboardWorkoutRecorder()

        recorder.interrupt(
            stepID: "step",
            plannedActiveDuration: 5,
            stepStartElapsed: 0,
            at: 2
        )

        let result = recorder.finish(at: 2)

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].status, .interrupted)
        XCTAssertEqual(result[0].sampleCount, 0)
    }

    func testTimedStepLateReleaseAfterStreamGapClosesAtLastAcceptedElapsed() {
        var recorder = gapTimeoutRecorder(
            configuration: .init(thresholdKGF: 2.5, releaseRatio: 0.8, debounceDuration: 0, mergeGapDuration: 0)
        )
        recorder.consume(measurement(load: 3, at: 1), stepID: "step", plannedActiveDuration: 5, workoutElapsed: 1, stepStartElapsed: 0, isActive: true)
        recorder.consume(measurement(load: 3, at: 1.5), stepID: "step", plannedActiveDuration: 5, workoutElapsed: 1.5, stepStartElapsed: 0, isActive: true)
        recorder.consume(measurement(load: 0, at: 10), stepID: "step", plannedActiveDuration: 5, workoutElapsed: 10, stepStartElapsed: 0, isActive: true)

        let result = recorder.finish(at: 10)
        XCTAssertEqual(result[0].intervals, [LoadInterval(start: 1, end: 1.5)])
    }

    func testTimedStepLateFinishClosesAtLastAcceptedElapsed() {
        var recorder = gapTimeoutRecorder(
            configuration: .init(thresholdKGF: 2.5, releaseRatio: 0.8, debounceDuration: 0, mergeGapDuration: 0)
        )
        recorder.consume(measurement(load: 3, at: 1), stepID: "step", plannedActiveDuration: 5, workoutElapsed: 1, stepStartElapsed: 0, isActive: true)
        recorder.consume(measurement(load: 3, at: 1.5), stepID: "step", plannedActiveDuration: 5, workoutElapsed: 1.5, stepStartElapsed: 0, isActive: true)

        let result = recorder.finish(at: 10)
        XCTAssertEqual(result[0].intervals, [LoadInterval(start: 1, end: 1.5)])
    }

    func testEndStepAfterTimedStreamGapClosesAtLastAcceptedElapsed() {
        var recorder = gapTimeoutRecorder(
            configuration: .init(thresholdKGF: 2.5, releaseRatio: 0.8, debounceDuration: 0, mergeGapDuration: 0)
        )
        recorder.consume(measurement(load: 3, at: 1), stepID: "step", plannedActiveDuration: 5, workoutElapsed: 1, stepStartElapsed: 0, isActive: true)
        recorder.consume(measurement(load: 3, at: 1.5), stepID: "step", plannedActiveDuration: 5, workoutElapsed: 1.5, stepStartElapsed: 0, isActive: true)
        recorder.endStep(stepID: "step", at: 10)

        let result = recorder.finish(at: 10)
        XCTAssertEqual(result[0].intervals, [LoadInterval(start: 1, end: 1.5)])
    }

    func testPauseAfterTimedStreamGapClosesAtLastAcceptedElapsed() {
        var recorder = gapTimeoutRecorder(
            configuration: .init(thresholdKGF: 2.5, releaseRatio: 0.8, debounceDuration: 0, mergeGapDuration: 0)
        )
        recorder.consume(measurement(load: 3, at: 1), stepID: "step", plannedActiveDuration: 5, workoutElapsed: 1, stepStartElapsed: 0, isActive: true)
        recorder.consume(measurement(load: 3, at: 1.5), stepID: "step", plannedActiveDuration: 5, workoutElapsed: 1.5, stepStartElapsed: 0, isActive: true)
        recorder.pause(at: 10)

        let result = recorder.finish(at: 10)
        XCTAssertEqual(result[0].intervals, [LoadInterval(start: 1, end: 1.5)])
    }

    func testInterruptAfterTimedStreamGapClosesAtLastAcceptedElapsed() {
        var recorder = gapTimeoutRecorder(
            configuration: .init(thresholdKGF: 2.5, releaseRatio: 0.8, debounceDuration: 0, mergeGapDuration: 0)
        )
        recorder.consume(measurement(load: 3, at: 1), stepID: "step", plannedActiveDuration: 5, workoutElapsed: 1, stepStartElapsed: 0, isActive: true)
        recorder.consume(measurement(load: 3, at: 1.5), stepID: "step", plannedActiveDuration: 5, workoutElapsed: 1.5, stepStartElapsed: 0, isActive: true)
        recorder.interrupt(at: 10)

        let result = recorder.finish(at: 10)
        XCTAssertEqual(result[0].intervals, [LoadInterval(start: 1, end: 1.5)])
        XCTAssertEqual(result[0].status, .interrupted)
    }

    func testPendingStartIsResetOnTimedStreamGap() {
        var recorder = gapTimeoutRecorder(
            configuration: .init(thresholdKGF: 2.5, releaseRatio: 0.8, debounceDuration: 0.1, mergeGapDuration: 0)
        )
        recorder.consume(measurement(load: 3, at: 1), stepID: "step", plannedActiveDuration: 10, workoutElapsed: 1, stepStartElapsed: 0, isActive: true)
        recorder.consume(measurement(load: 3, at: 5), stepID: "step", plannedActiveDuration: 10, workoutElapsed: 5, stepStartElapsed: 0, isActive: true)
        recorder.consume(measurement(load: 3, at: 5.2), stepID: "step", plannedActiveDuration: 10, workoutElapsed: 5.2, stepStartElapsed: 0, isActive: true)
        recorder.consume(measurement(load: 0, at: 5.4), stepID: "step", plannedActiveDuration: 10, workoutElapsed: 5.4, stepStartElapsed: 0, isActive: true)
        recorder.consume(measurement(load: 0, at: 5.6), stepID: "step", plannedActiveDuration: 10, workoutElapsed: 5.6, stepStartElapsed: 0, isActive: true)

        let result = recorder.finish(at: 5.6)
        XCTAssertEqual(result[0].intervals, [LoadInterval(start: 5, end: 5.4)])
    }

    func testManualStepStreamGapIsIgnoredInObservedElapsed() {
        var recorder = gapTimeoutRecorder(
            configuration: .init(thresholdKGF: 2.5, releaseRatio: 0.8, debounceDuration: 0, mergeGapDuration: 0)
        )
        recorder.consume(measurement(load: 3, at: 0), stepID: "manual", plannedActiveDuration: 0, workoutElapsed: 0, stepStartElapsed: 0, isActive: true)
        recorder.consume(measurement(load: 3, at: 0.4), stepID: "manual", plannedActiveDuration: 0, workoutElapsed: 0, stepStartElapsed: 0, isActive: true)
        recorder.consume(measurement(load: 0, at: 100), stepID: "manual", plannedActiveDuration: 0, workoutElapsed: 0, stepStartElapsed: 0, isActive: true)
        recorder.consume(measurement(load: 3, at: 100.2), stepID: "manual", plannedActiveDuration: 0, workoutElapsed: 0, stepStartElapsed: 0, isActive: true)
        recorder.consume(measurement(load: 0, at: 100.6), stepID: "manual", plannedActiveDuration: 0, workoutElapsed: 0, stepStartElapsed: 0, isActive: true)

        let result = recorder.finish(at: 0)
        let intervals = result[0].intervals
        XCTAssertEqual(intervals.count, 2)
        guard intervals.count == 2, let first = intervals.first, let second = intervals.last else {
            return XCTFail()
        }
        XCTAssertEqual(first.start, 0, accuracy: 0.000001)
        XCTAssertEqual(first.end, 0.4, accuracy: 0.000001)
        XCTAssertEqual(second.start, 0.6, accuracy: 0.000001)
        XCTAssertEqual(second.end, 1.0, accuracy: 0.000001)
    }

    func testHealthyTimedStreamWithGapTimeoutKeepsShortGapBehavior() {
        var recorder = gapTimeoutRecorder(
            configuration: .init(thresholdKGF: 2.5, releaseRatio: 0.8, debounceDuration: 0, mergeGapDuration: 0)
        )
        recorder.consume(measurement(load: 3, at: 1), stepID: "step", plannedActiveDuration: 5, workoutElapsed: 1, stepStartElapsed: 0, isActive: true)
        recorder.consume(measurement(load: 0, at: 1.4), stepID: "step", plannedActiveDuration: 5, workoutElapsed: 1.4, stepStartElapsed: 0, isActive: true)

        let result = recorder.finish(at: 1.4)
        XCTAssertEqual(result[0].intervals, [LoadInterval(start: 1, end: 1.4)])
    }
}
