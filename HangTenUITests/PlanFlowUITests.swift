import XCTest

final class WorkoutEndUITests: XCTestCase {
    private var initialSessionCount = 0
    private var activeHistoryTitle = "Max Hangs"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        XCUIApplication().terminate()
        XCUIDevice.shared.orientation = .portrait
    }

    func testImportedPitchSixWarmupShowsBothSidesAndContractionTypes() {
        let app = XCUIApplication()
        app.launchArguments = ["-workoutAudioCuesEnabled", "NO"]
        app.launchEnvironment = [
            "HANGTEN_REVIEW_BOARD_ID": "tension.honestone",
            "HANGTEN_REVIEW_FREE_WORKOUTS_USED": "0",
            "HANGTEN_REVIEW_PORTRAIT": "1",
            "HANGTEN_REVIEW_STEP": "1"
        ]
        app.terminate()
        app.open(URL(string: "hangten://plan/warmup.pitchsix.recruitment-prep/workout")!)
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 60))
        let primary = app.buttons["workout.primaryControl"]
        let resumePredicate = NSPredicate(format: "label == %@", "Resume")
        for _ in 0..<3 {
            if primary.label == "Resume" { break }
            XCTAssertEqual(primary.label, "Pause")
            primary.tap()
            let paused = XCTNSPredicateExpectation(predicate: resumePredicate, object: primary)
            if XCTWaiter().wait(for: [paused], timeout: 2) == .completed { break }
        }
        XCTAssertEqual(primary.label, "Resume")
        // Use the routine picker to inspect all four cues in the paused session.
        for (step, side, contraction) in [(1, "left", "OISO"), (5, "right", "OISO"), (33, "left", "YISO"), (37, "right", "YISO")] {
            let picker = app.buttons["workout.routinePicker"]
            if !picker.label.hasPrefix("Step \(step) of") {
                selectWorkoutStep(titled: "Step \(step), ", in: app)
            }
            let cue = app.descendants(matching: .any).matching(identifier: "workout.gripCue.\(side)").firstMatch
            XCTAssertTrue(cue.waitForExistence(timeout: 10))
            XCTAssertTrue(cue.label.localizedCaseInsensitiveContains("half crimp"), cue.label)
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", contraction)).firstMatch.exists)
            let countdown = app.staticTexts["workout.timer"].label
            // The deep link auto-starts; Pause may land after the first tick.
            XCTAssertNotNil(countdown.range(of: #"^00:0[1-5]$"#, options: .regularExpression), countdown)
            attachScreenshot(named: "PitchSix \(contraction) \(side) five-second pull")
            if step == 37 {
                XCUIDevice.shared.orientation = .landscapeLeft
                XCTAssertTrue(cue.waitForExistence(timeout: 10))
                attachScreenshot(named: "PitchSix right YISO landscape")
            }
        }
    }

    func testImportedEntralpiRampKeepsUnspecifiedGripAndMinuteRecovery() {
        // Start on the minute rest so the Pause tap isn't racing the 5-second hang auto-advance.
        let app = openWorkout(URL(string: "hangten://plan/warmup.entralpi.max-hang-ramp/workout")!,
            historyTitle: "Entralpi · Pre-max-hang ramp", reviewStep: 2, trainingDepth: 20)
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 15))
        selectWorkoutStep(titled: "Step 1, ", in: app)
        XCTAssertTrue(app.buttons["workout.routinePicker"].label.hasPrefix("Step 1 of"))
        let cues = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "workout.gripCue."))
        XCTAssertEqual(cues.count, 0, "An unspecified grip must not create a sourced grip illustration.")
        attachScreenshot(named: "Entralpi two-hand ramp hang")
        app.buttons["workout.skipStep"].tap()
        XCTAssertTrue(app.staticTexts["Rest"].waitForExistence(timeout: 10))
        if app.buttons["Pause"].exists { app.buttons["Pause"].tap() }
        XCTAssertTrue(app.staticTexts["On the edge and grip you will train, hang at about 70% of your maximum for 5–10 seconds."].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["workout.timer"].label, "01:00")
        attachScreenshot(named: "Entralpi sixty-second recovery")
    }

    func testActualRepsPrefillCanBeEditedAndPersistWithoutRecordingTheNextDefault() {
        let title = "Hooper's Beta · Introductory Home Hangboard"
        let app = openWorkout(URL(string: "hangten://plan/hoopers-beta.introductory-home-hangboard/workout")!,
            historyTitle: title, reviewStep: 2, chooseSubstitutes: true)
        let reps = app.textFields["workout.actualReps.pull-ups"]
        XCTAssertTrue(reps.waitForExistence(timeout: 10))
        XCTAssertEqual(reps.value as? String, "10")
        reps.tap()
        reps.doubleTap()
        reps.typeText("8")
        app.buttons["workout.dismissRepKeyboard"].tap()
        XCTAssertEqual(reps.value as? String, "8")
        attachScreenshot(named: "Actual pull-up reps edited below target")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(reps.waitForExistence(timeout: 5))
        XCTAssertEqual(reps.value as? String, "8")
        attachScreenshot(named: "Actual reps retained in landscape")
        XCUIDevice.shared.orientation = .portrait
        app.buttons["workout.skipStep"].tap()
        let next = app.textFields["workout.actualReps.push-ups"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertEqual(next.value as? String, "10")
        app.buttons["workout.end"].tap()
        let save = app.alerts.buttons["workout.end.save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        app.tabBars.buttons["History"].tap()
        let session = historySessions(in: app).firstMatch
        XCTAssertTrue(session.waitForExistence(timeout: 10))
        session.tap()
        let actual = app.staticTexts["summary.actualReps.pull-ups"]
        XCTAssertTrue(actual.waitForExistence(timeout: 5))
        XCTAssertTrue(actual.label.contains("8 reps"))
        XCTAssertTrue(actual.label.contains("target 10"))
        XCTAssertFalse(app.staticTexts["summary.actualReps.push-ups"].exists)
        attachScreenshot(named: "Actual reps persisted and unperformed default omitted")
    }

    func testCountedMinuteWorkBecomesRemainingTimeRestWithoutRestartingClock() {
        let app = openWorkout(URL(string: "hangten://plan/method.intermediate-hangboarding.emom/workout")!,
            historyTitle: "Method Climbing · Intermediate 10-minute EMOM", reviewStep: 3, chooseSubstitutes: true)
        let reps = app.textFields["workout.actualReps.pull-ups"]
        XCTAssertTrue(reps.waitForExistence(timeout: 10))
        XCTAssertEqual(reps.value as? String, "3")
        let before = app.staticTexts["workout.timer"].label
        app.buttons["workout.skipStep"].tap()
        XCTAssertTrue(app.staticTexts["Rest"].waitForExistence(timeout: 5))
        let after = app.staticTexts["workout.timer"].label
        XCTAssertLessThanOrEqual(after, before)
        XCTAssertNotEqual(after, "01:00")
        XCTAssertFalse(reps.exists)
        attachScreenshot(named: "Rep completion keeps the minute deadline and enters rest")
    }

    func testEndOffersSaveDiscardAndKeepTraining() {
        let app = openWorkout()
        app.buttons["workout.end"].tap()
        XCTAssertTrue(app.buttons["Save session"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Discard session"].exists)
        app.buttons["Keep training"].tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))
    }

    func testWorkoutKeepsTickingAfterHomeAndActivate() throws {
        let app = openWorkout(reviewStep: 2)
        let timer = app.staticTexts["workout.timer"]
        let restStarted = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", "03:", "02:"),
            object: timer
        )
        XCTAssertEqual(XCTWaiter.wait(for: [restStarted], timeout: 25), .completed)

        let before = try XCTUnwrap(timerSeconds(timer.label))
        let observedAt = ProcessInfo.processInfo.systemUptime
        func minimumAdvancement() -> Int {
            let elapsed = Int(ProcessInfo.processInfo.systemUptime - observedAt)
            return max(3, elapsed - 1)
        }

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCUIDevice.shared.press(.home)
        let backgrounded = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                let state = app.state
                if state == .runningBackground || state == .runningBackgroundSuspended {
                    return true
                }
                // XCTest can still report foreground after Home, so require a visible Home screen icon.
                guard state == .runningForeground else { return false }
                let icon = springboard.icons.firstMatch
                return icon.exists && icon.isHittable
            },
            object: app
        )
        XCTAssertEqual(XCTWaiter.wait(for: [backgrounded], timeout: 45), .completed)
        Thread.sleep(forTimeInterval: 4)
        guard [XCUIApplication.State.runningForeground, .runningBackground, .runningBackgroundSuspended].contains(app.state) else {
            XCTFail("Workout app must still be running before reactivation")
            return
        }
        app.activate()

        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 10))
        let timerAdvanced = XCTNSPredicateExpectation(
            predicate: NSPredicate { [self] element, _ in
                let minimumElapsed = minimumAdvancement()
                guard let timer = element as? XCUIElement,
                      let remaining = timerSeconds(timer.label) else { return false }
                return before - remaining >= minimumElapsed
            },
            object: timer
        )
        XCTAssertEqual(XCTWaiter.wait(for: [timerAdvanced], timeout: 10), .completed)

        let minimumElapsed = minimumAdvancement()
        let after = try XCTUnwrap(timerSeconds(timer.label))
        XCTAssertGreaterThanOrEqual(before - after, minimumElapsed)
    }

    private func timerSeconds(_ label: String) -> Int? {
        let parts = label.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return parts[0] * 60 + parts[1]
    }

    func testEndSavesAnEarlySessionToHistory() {
        let app = openWorkout()
        app.buttons["workout.end"].tap()
        XCTAssertTrue(app.buttons["Save session"].waitForExistence(timeout: 5))
        attachScreenshot(named: "End workout save or discard")
        app.alerts.buttons["Save session"].firstMatch.tap()
        XCTAssertTrue(app.buttons["workout.end"].waitForNonExistence(timeout: 15))
        app.tabBars.buttons["History"].tap()
        let sessions = historySessions(in: app)
        let session = sessions.firstMatch
        XCTAssertTrue(session.waitForExistence(timeout: 10))
        XCTAssertEqual(sessions.count, initialSessionCount + 1)
        session.tap()
        XCTAssertTrue(app.navigationBars["Session summary"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Max hang · set 1"].exists)
        XCTAssertFalse(app.staticTexts["Max hang · set 2"].exists)
        attachScreenshot(named: "Saved early workout first step only")
    }

    func testEndAfterReturningToFirstStepSavesOnlyPerformedSets() {
        let app = openWorkout()
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 5))

        selectWorkoutStep(titled: "Max hang · set 3", in: app)
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 5))
        app.buttons["Resume"].tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 0.25)
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 5))

        selectWorkoutStep(titled: "Max hang · set 1", in: app)
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["workout.timer"].label, "00:10")
        app.buttons["workout.end"].tap()
        let save = app.alerts.buttons["workout.end.save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertTrue(save.isEnabled, "Returning to the start must preserve previously performed work.")
        attachScreenshot(named: "End after returning to first step preserves save")
        save.tap()

        XCTAssertFalse(app.buttons["workout.end"].waitForExistence(timeout: 2))
        app.tabBars.buttons["History"].tap()
        let sessions = historySessions(in: app)
        XCTAssertTrue(sessions.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(sessions.count, initialSessionCount + 1)
        sessions.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Session summary"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Max hang · set 1"].exists)
        XCTAssertTrue(app.staticTexts["Max hang · set 3"].exists)
        XCTAssertFalse(app.staticTexts["Max hang · set 2"].exists)
        attachScreenshot(named: "Saved navigation workout contains only performed sets one and three")
    }

    func testSkippingUnperformedFinalSetOmitsUnvisitedSetsFromSummary() {
        let app = openWorkout()
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 5))

        selectWorkoutStep(titled: "Max hang · set 5", in: app)
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 5))
        attachScreenshot(named: "Unperformed final set selected while paused")
        app.buttons["workout.skipStep"].tap()

        XCTAssertTrue(app.navigationBars["Summary"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Max hang · set 1"].exists)
        for set in 2...5 {
            XCTAssertFalse(app.staticTexts["Max hang · set \(set)"].exists,
                           "Navigating past set \(set) must not count it as performed.")
        }
        attachScreenshot(named: "Skipping final set summary contains only performed first set")
    }

    func testEndSavesIndependentStopwatchWorkWhileRoutineRemainsPaused() {
        let app = openWorkout(URL(string: "hangten://plan/tension-long-hangs/workout")!,
                              historyTitle: "Tension Long Hangs")
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 5))
        selectWorkoutStep(titled: "Long hang 2 of 3", in: app)
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 5))
        let pausedTimer = app.staticTexts["workout.timer"].label
        XCTAssertEqual(pausedTimer, "Self-paced")

        // SwiftUI propagates the containing stopwatch identifier to its button.
        let stopwatch = app.buttons["workout.stopwatch"]
        XCTAssertTrue(stopwatch.waitForExistence(timeout: 5))
        XCTAssertEqual(stopwatch.label, "Start stopwatch")
        stopwatch.tap()
        let running = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "Stop stopwatch"), object: stopwatch
        )
        XCTAssertEqual(XCTWaiter.wait(for: [running], timeout: 5), .completed)
        Thread.sleep(forTimeInterval: 0.25)
        stopwatch.tap()
        let stopped = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "Resume stopwatch"), object: stopwatch
        )
        XCTAssertEqual(XCTWaiter.wait(for: [stopped], timeout: 5), .completed)
        XCTAssertTrue(app.buttons["Resume"].exists)
        XCTAssertEqual(app.staticTexts["workout.timer"].label, pausedTimer)
        attachScreenshot(named: "Second long hang stopwatch recorded while routine timer stays paused")

        app.buttons["workout.end"].tap()
        let save = app.alerts.buttons["workout.end.save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertFalse(app.buttons["workout.end"].waitForExistence(timeout: 2))
        app.tabBars.buttons["History"].tap()
        let sessions = historySessions(in: app)
        XCTAssertTrue(sessions.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(sessions.count, initialSessionCount + 1)
        sessions.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Session summary"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Long hang 1 of 3"].exists,
                       "Visiting an untimed hang without starting its stopwatch does not record work.")
        XCTAssertTrue(app.staticTexts["Long hang 2 of 3"].exists)
        XCTAssertFalse(app.staticTexts["Long hang 3 of 3"].exists)
        attachScreenshot(named: "Saved paused stopwatch workout contains only the measured second hang")
    }

    func testKeepTrainingPreservesAnAlreadyPausedSession() {
        let app = openWorkout()
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 5))
        app.buttons["workout.end"].tap()
        app.buttons["Keep training"].tap()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 5))
    }

    func testPausedWorkoutRecoveryKeepTrainingAndDiscard() {
        let app = openWorkout(resetRecovery: true)
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 5))
        app.terminate()

        app.launchEnvironment = ["HANGTEN_REVIEW_RECOVERY": "1", "HANGTEN_REVIEW_BOARD_ID": "tension.honestone", "HANGTEN_REVIEW_FREE_WORKOUTS_USED": "0"]
        app.launchArguments = ["-workoutAudioCuesEnabled", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 15))
        app.buttons["workout.end"].tap()
        XCTAssertTrue(app.buttons["Keep training"].waitForExistence(timeout: 5))
        app.buttons["Keep training"].tap()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 5))
        app.terminate()

        app.launchEnvironment = ["HANGTEN_REVIEW_RECOVERY": "1", "HANGTEN_REVIEW_BOARD_ID": "tension.honestone", "HANGTEN_REVIEW_FREE_WORKOUTS_USED": "0"]
        app.launch()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 15))
        app.buttons["workout.end"].tap()
        XCTAssertTrue(app.buttons["Discard session"].waitForExistence(timeout: 5))
        app.alerts.buttons["Discard session"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Resume"].waitForNonExistence(timeout: 10))
        app.terminate()
        app.launchEnvironment = ["HANGTEN_REVIEW_RECOVERY": "1", "HANGTEN_REVIEW_BOARD_ID": "tension.honestone", "HANGTEN_REVIEW_FREE_WORKOUTS_USED": "0"]
        app.launch()
        XCTAssertFalse(app.buttons["Resume"].waitForExistence(timeout: 5))
    }

    func testCancellingInitialCountdownDoesNotRestorePhantomWorkout() {
        let app = XCUIApplication()
        app.launchArguments = ["-workoutAudioCuesEnabled", "NO"]
        // Widens the initial countdown to 120s so the slow XCTest tap on Cancel countdown lands inside the window.
        app.launchEnvironment = [
            "HANGTEN_REVIEW_BOARD_ID": "tension.honestone",
            "HANGTEN_REVIEW_FREE_WORKOUTS_USED": "0",
            "HANGTEN_REVIEW_RESET_RECOVERY": "1",
            "HANGTEN_REVIEW_LONG_INITIAL_COUNTDOWN": "1",
        ]
        app.launch()
        app.open(URL(string: "hangten://plan/research.max-hangs/workout")!)
        let cancelCountdown = app.buttons["Cancel countdown"]
        XCTAssertTrue(cancelCountdown.waitForExistence(timeout: 10))
        cancelCountdown.tap()
        XCTAssertTrue(app.buttons["Start"].waitForExistence(timeout: 5))
        app.terminate()

        app.launchEnvironment = [
            "HANGTEN_REVIEW_RECOVERY": "1",
            "HANGTEN_REVIEW_BOARD_ID": "tension.honestone",
            "HANGTEN_REVIEW_FREE_WORKOUTS_USED": "0",
        ]
        app.launch()
        XCTAssertFalse(app.buttons["workout.end"].waitForExistence(timeout: 5), "Cancelling the initial countdown must not restore a workout.")
    }

    func testEndDiscardsWithoutAddingHistory() {
        let app = openWorkout()
        app.buttons["workout.end"].tap()
        XCTAssertTrue(app.buttons["Discard session"].waitForExistence(timeout: 5))
        app.alerts.buttons["Discard session"].firstMatch.tap()
        XCTAssertFalse(app.buttons["workout.end"].waitForExistence(timeout: 2))
        app.tabBars.buttons["History"].tap()
        XCTAssertTrue(app.navigationBars["History"].waitForExistence(timeout: 10))
        XCTAssertEqual(historySessions(in: app).count, initialSessionCount)
    }

    private func openWorkout(
        _ url: URL = URL(string: "hangten://plan/research.max-hangs/workout")!,
        historyTitle: String = "Max Hangs",
        reviewStep: Int? = nil,
        chooseSubstitutes: Bool = false,
        trainingDepth: Int? = nil,
        resetRecovery: Bool = false
    ) -> XCUIApplication {
        activeHistoryTitle = historyTitle
        let app = XCUIApplication()
        app.launchArguments = ["-workoutAudioCuesEnabled", "NO"]
        app.launchEnvironment = [
            "HANGTEN_REVIEW_BOARD_ID": "tension.honestone",
            "HANGTEN_REVIEW_FREE_WORKOUTS_USED": "0",
            "HANGTEN_REVIEW_PORTRAIT": "1"
        ]
        if resetRecovery { app.launchEnvironment["HANGTEN_REVIEW_RESET_RECOVERY"] = "1" }
        if let reviewStep { app.launchEnvironment["HANGTEN_REVIEW_STEP"] = String(reviewStep) }
        app.terminate()
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["History"].waitForExistence(timeout: 20))
        app.tabBars.buttons["History"].tap()
        XCTAssertTrue(app.navigationBars["History"].waitForExistence(timeout: 10))
        initialSessionCount = historySessions(in: app).count
        app.tabBars.buttons["Train"].tap()
        app.open(url)
        if let trainingDepth {
            let picker = app.buttons["plan.trainingEdge.edgePicker"]
            XCTAssertTrue(picker.waitForExistence(timeout: 20))
            picker.tap()
            let depthOption = app.buttons["\(trainingDepth) mm"]
            XCTAssertTrue(depthOption.waitForExistence(timeout: 5))
            depthOption.tap()
        }
        if chooseSubstitutes || trainingDepth != nil, app.buttons["plan.startRoutine"].waitForExistence(timeout: 10) {
            let count = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "plan.substitution.picker.")).count
            for index in 0..<count {
                let picker = app.buttons["plan.substitution.picker.\(index)"]
                for _ in 0..<12 where !picker.isHittable { scrollPlanUp(in: app) }
                picker.tap()
                let option = app.buttons["plan.substitution.option.\(index).0"]
                XCTAssertTrue(option.waitForExistence(timeout: 5))
                option.tap()
            }
            let start = app.buttons["plan.startRoutine"]
            for _ in 0..<12 where !start.isHittable { scrollPlanUp(in: app) }
            XCTAssertTrue(start.isEnabled)
            start.tap()
        }
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 60))
        return app
    }

    private func scrollPlanUp(in app: XCUIApplication) {
        let scrollView = app.scrollViews.firstMatch
        let start = scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.75))
        let end = scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.25))
        start.press(forDuration: 0.1, thenDragTo: end)
    }

    private func historySessions(in app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", activeHistoryTitle))
    }
}

extension XCTestCase {
    func selectWorkoutStep(titled title: String, in app: XCUIApplication) {
        app.buttons["workout.routinePicker"].tap()
        let navigationBar = app.navigationBars["Routine"]
        XCTAssertTrue(navigationBar.waitForExistence(timeout: 5))
        let scrollView = app.scrollViews["workout.stepList"]
        XCTAssertTrue(scrollView.waitForExistence(timeout: 5))
        let row = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
            "workout.step.", title
        )).firstMatch
        for _ in 0..<10 {
            let viewport = scrollView.frame.intersection(app.frame)
            let top = max(viewport.minY, navigationBar.frame.maxY) + 8
            let bottom = min(viewport.maxY, app.frame.maxY - 34) - 8
            let frame = row.exists ? row.frame : .null
            let visible = frame.intersection(CGRect(
                x: viewport.minX, y: top, width: viewport.width, height: max(0, bottom - top)
            ))
            if row.exists, row.isHittable, visible.width > 40, visible.height >= 80 {
                row.coordinate(withNormalizedOffset: CGVector(
                    dx: (visible.midX - frame.minX) / frame.width,
                    dy: (visible.midY - frame.minY) / frame.height
                )).tap()
                XCTAssertTrue(navigationBar.waitForNonExistence(timeout: 5))
                return
            }
            if frame.height > 0, frame.height.isFinite, frame.minY < top {
                // Dragging in the margin avoids activating a row and crossing the target in landscape.
                let start = scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.25))
                let end = scrollView.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.75))
                start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
            } else {
                scrollView.swipeUp()
            }
        }
        attachScreenshot(named: "Workout step unavailable: \(title)")
        XCTFail("Workout step must be selectable: \(title)")
    }

    fileprivate func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

final class PlanFlowUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        XCUIApplication().terminate()
        XCUIDevice.shared.orientation = .portrait
    }

    func testHoopersSubstitutionsShareOneSmallEdgeChoiceAndLaunchWorkout() {
        let app = launchPlan("hoopers-beta.introductory-home-hangboard", boardID: "tension.grindstone", reviewStep: 10)
        XCTAssertEqual(app.staticTexts.matching(identifier: "Replacement for small edge").count, 1)
        attachScreenshot(named: "Hooper substitutions share one small edge choice", app: app,
                         centering: "Replacement for small edge")
        let pickers = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "plan.substitution.picker."))
        let count = pickers.count
        XCTAssertGreaterThan(count, 0)
        for index in 0..<count {
            let picker = app.buttons["plan.substitution.picker.\(index)"]
            for _ in 0..<12 {
                if picker.isHittable { break }
                scrollUp(in: app)
            }
            XCTAssertTrue(picker.isHittable)
            picker.tap()
            let option = app.buttons["plan.substitution.option.\(index).0"]
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            option.tap()
        }
        XCTAssertTrue(app.staticTexts["Your adapted session"].exists)
        let start = app.buttons["plan.startRoutine"]
        for _ in 0..<8 {
            if start.isHittable { break }
            scrollUp(in: app)
        }
        XCTAssertTrue(start.isEnabled)
        attachScreenshot(named: "Hooper shared substitutions selected", app: app)
        start.tap()
        XCTAssertTrue(app.buttons["workout.end"].waitForExistence(timeout: 15))
        let renderedBoard = app.descendants(matching: .any).matching(identifier: "boardModel.3d").firstMatch
        XCTAssertTrue(renderedBoard.waitForExistence(timeout: 60))
        let highlights = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Left 25 mm edge, Right 25 mm edge"),
            object: renderedBoard)
        XCTAssertEqual(XCTWaiter.wait(for: [highlights], timeout: 15), .completed)
        let pause = app.buttons["Pause"]
        XCTAssertTrue(pause.waitForExistence(timeout: 15))
        pause.tap()
        attachScreenshot(named: "Hooper matching depth workout", app: app)
    }

    func testMissingHoldsRequireExplicitSubstitutionsBeforeStarting() {
        let app = launchPlan("research.max-hangs", boardID: "owl-climb.poker")
        let picker = app.buttons["plan.substitution.picker.0"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Choose substitutes"].exists)
        XCTAssertFalse(app.buttons["plan.startRoutine"].isEnabled)
        attachScreenshot(named: "Missing hold substitution choices", app: app)

        picker.tap()
        let option = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "plan.substitution.option.0.")).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        option.tap()
        XCTAssertTrue(app.staticTexts["Your adapted session"].exists)
        XCTAssertTrue(app.buttons["plan.startRoutine"].isEnabled)
        attachScreenshot(named: "Explicitly selected substitute", app: app)

        picker.tap()
        app.buttons["Clear substitution"].tap()
        XCTAssertFalse(app.buttons["plan.startRoutine"].isEnabled)
    }

    func testAdjustableBoardSubstitutesShowTheirEffectiveDepths() {
        let app = launchPlan("metolius.generic-ten-minute.entry", boardID: "plateau.lifting-edge")
        let picker = app.buttons["plan.substitution.picker.0"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        picker.tap()
        for depth in ["10 mm", "15 mm", "18 mm"] {
            let option = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", depth)).firstMatch
            XCTAssertTrue(option.exists)
            XCTAssertTrue(option.label.contains("two boards"))
        }
        attachScreenshot(named: "Adjustable board substitution depths", app: app)
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "10 mm")).firstMatch.tap()
        XCTAssertTrue(picker.label.contains("10 mm"))
        XCTAssertFalse(app.buttons["plan.startRoutine"].isEnabled,
                       "Choosing one hold must not skip the remaining missing requirements.")
    }

    func testHoldSelectionIsRestoredAfterRelaunchAndRemainsEditable() {
        var app = launchPlan("metolius.generic-ten-minute.entry", boardID: "plateau.lifting-edge")
        var picker = app.buttons["plan.substitution.picker.0"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        picker.tap()
        let options = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "plan.substitution.option.0."))
        XCTAssertGreaterThan(options.count, 1)
        let firstLabel = options.element(boundBy: 0).label
        options.element(boundBy: 0).tap()
        XCTAssertFalse(app.buttons["plan.startRoutine"].isEnabled,
                       "Restoring one selection must still require the remaining missing holds.")
        app.terminate()

        app = launchPlan("metolius.generic-ten-minute.entry", boardID: "plateau.lifting-edge", resetHoldSelections: false)
        picker = app.buttons["plan.substitution.picker.0"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        XCTAssertTrue(picker.label.contains(firstLabel))
        XCTAssertFalse(app.buttons["plan.startRoutine"].isEnabled,
                       "Restoring one selection must still require the remaining missing holds.")
        attachScreenshot(named: "Remembered editable hold selection", app: app)
        picker.tap()
        let otherOption = app.buttons.matching(identifier: "plan.substitution.option.0.1").firstMatch
        XCTAssertTrue(otherOption.waitForExistence(timeout: 5))
        let secondLabel = otherOption.label
        otherOption.tap()
        app.terminate()

        app = launchPlan("metolius.generic-ten-minute.entry", boardID: "plateau.lifting-edge", resetHoldSelections: false)
        picker = app.buttons["plan.substitution.picker.0"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        XCTAssertTrue(picker.label.contains(secondLabel))
        picker.tap()
        app.buttons["Clear substitution"].tap()
        XCTAssertFalse(app.buttons["plan.startRoutine"].isEnabled)
        app.terminate()

        app = launchPlan("metolius.generic-ten-minute.entry", boardID: "plateau.lifting-edge", resetHoldSelections: false)
        XCTAssertTrue(app.buttons["plan.substitution.picker.0"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Choose substitutes"].exists)
        XCTAssertFalse(app.buttons["plan.startRoutine"].isEnabled)
    }

    func testDeepLinkedPlanWithMissingHoldsOffersSubstitutesBeforeStarting() {
        let app = XCUIApplication()
        app.launchArguments = ["-workoutAudioCuesEnabled", "NO", "-HangTen.planHoldSelections.v1", ""]
        app.launchEnvironment = [
            "HANGTEN_REVIEW_BOARD_ID": "owl-climb.poker",
            "HANGTEN_REVIEW_PORTRAIT": "1",
            "HANGTEN_REVIEW_FREE_WORKOUTS_USED": "0"
        ]
        app.terminate()
        app.open(URL(string: "hangten://plan/research.max-hangs/workout")!)

        XCTAssertTrue(app.buttons["plan.substitution.picker.0"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["plan.startRoutine"].isEnabled)
        XCTAssertFalse(app.buttons["Pause"].exists)
        attachScreenshot(named: "Deep-linked plan requires substitutions", app: app)
    }

    func testCompleteRememberedSelectionPrepopulatesAnEnabledStart() {
        var app = launchPlan("research.max-hangs", boardID: "owl-climb.poker")
        let picker = app.buttons["plan.substitution.picker.0"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        picker.tap()
        let option = app.buttons["plan.substitution.option.0.0"]
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        let selectedLabel = option.label
        option.tap()
        XCTAssertTrue(app.buttons["plan.startRoutine"].isEnabled)
        app.terminate()

        app = launchPlan("research.max-hangs", boardID: "owl-climb.poker", resetHoldSelections: false)
        XCTAssertTrue(app.buttons["plan.substitution.picker.0"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["plan.substitution.picker.0"].label.contains(selectedLabel))
        XCTAssertTrue(app.buttons["plan.startRoutine"].isEnabled)
        attachScreenshot(named: "Remembered complete hold selection", app: app)
    }

    func testEntralpiDeepLinkRequiresTrainingDepthBeforeWorkout() {
        let app = XCUIApplication()
        app.launchArguments = ["-workoutAudioCuesEnabled", "NO", "-HangTen.maxHangsDepths.v1", ""]
        app.launchEnvironment = [
            "HANGTEN_REVIEW_BOARD_ID": "metolius.wood-grips-compact-ii",
            "HANGTEN_REVIEW_FREE_WORKOUTS_USED": "0",
            "HANGTEN_REVIEW_PORTRAIT": "1",
            "HANGTEN_REVIEW_STEP": "2"
        ]
        app.terminate()
        app.open(URL(string: "hangten://plan/warmup.entralpi.max-hang-ramp/workout")!)
        let picker = app.buttons["plan.trainingEdge.edgePicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 20))
        XCTAssertTrue(picker.label.contains("Choose depth"))
        XCTAssertFalse(app.buttons["plan.startRoutine"].isEnabled)
        XCTAssertFalse(app.buttons["Pause"].exists)
        attachScreenshot(named: "Entralpi requires training edge depth", app: app)
        picker.tap()
        XCTAssertTrue(app.buttons["29 mm"].waitForExistence(timeout: 5))
        app.buttons["29 mm"].tap()
        XCTAssertTrue(picker.label.contains("29 mm"))
        let start = app.buttons["plan.startRoutine"]
        XCTAssertTrue(start.isEnabled)
        attachScreenshot(named: "Entralpi selected training edge", app: app)
        start.tap()
        let pause = app.buttons["Pause"]
        XCTAssertTrue(pause.waitForExistence(timeout: 60))
        pause.tap()
        let board = app.descendants(matching: .any).matching(identifier: "boardModel.3d").firstMatch
        XCTAssertTrue(board.waitForExistence(timeout: 10))
        XCTAssertEqual(board.value as? String, "Left 29 mm edge, Right 29 mm edge")
        XCTAssertTrue(app.staticTexts["Rest"].exists)
        attachScreenshot(named: "Entralpi rest previews athlete-selected 29 mm edges", app: app)
    }

    func testEntralpiTrainingEdgeIsRestoredAndEditableInLandscape() {
        var app = launchPlan("warmup.entralpi.max-hang-ramp", landscape: true,
                             boardID: "metolius.wood-grips-compact-ii")
        let picker = app.buttons["plan.trainingEdge.edgePicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["plan.startRoutine"].isEnabled)
        // Move the picker clear of the floating tab bar before tapping.
        scrollUp(in: app, distance: 0.25)
        picker.tap()
        let initialDepth = app.buttons["29 mm"]
        XCTAssertTrue(initialDepth.waitForExistence(timeout: 5))
        initialDepth.tap()
        XCTAssertTrue(app.buttons["plan.startRoutine"].isEnabled)
        app.terminate()

        app = launchPlan("warmup.entralpi.max-hang-ramp", landscape: true,
                         boardID: "metolius.wood-grips-compact-ii", resetHoldSelections: false)
        let restored = app.buttons["plan.trainingEdge.edgePicker"]
        XCTAssertTrue(restored.waitForExistence(timeout: 10))
        XCTAssertTrue(restored.label.contains("29 mm"))
        scrollUp(in: app, distance: 0.25)
        restored.tap()
        let editedDepth = app.buttons["19 mm"]
        XCTAssertTrue(editedDepth.waitForExistence(timeout: 5))
        editedDepth.tap()
        XCTAssertTrue(restored.label.contains("19 mm"))
        XCTAssertTrue(app.buttons["plan.startRoutine"].isEnabled)
        attachScreenshot(named: "Entralpi remembered depth remains editable in landscape", app: app)
    }

    func testMaxHangsTrainingEdgeIsRestoredAfterRelaunch() {
        var app = launchPlan("research.max-hangs", boardID: "beastmaker-1000")
        let picker = app.buttons["plan.maxHangs.edgePicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        picker.tap()
        let smallerEdge = app.buttons["15 mm"]
        XCTAssertTrue(smallerEdge.waitForExistence(timeout: 5))
        smallerEdge.tap()
        XCTAssertTrue(picker.label.contains("15 mm"))
        app.terminate()

        app = launchPlan("research.max-hangs", boardID: "beastmaker-1000", resetHoldSelections: false)
        let restoredPicker = app.buttons["plan.maxHangs.edgePicker"]
        XCTAssertTrue(restoredPicker.waitForExistence(timeout: 10))
        XCTAssertTrue(restoredPicker.label.contains("15 mm"))
        XCTAssertTrue(app.buttons["plan.startRoutine"].isEnabled)
        attachScreenshot(named: "Remembered training edge", app: app)
        restoredPicker.tap()
        XCTAssertTrue(app.buttons["20 mm"].waitForExistence(timeout: 5))
        app.buttons["20 mm"].tap()
        XCTAssertTrue(restoredPicker.label.contains("20 mm"))
    }

    func testRepeaterPreviewGroupsCyclesAndRetainsExceptionalRecovery() {
        let app = launchPlan("rptc.seven-three-repeaters")
        reveal("Repeat 6 times", in: app)
        XCTAssertTrue(app.staticTexts["15 cues"].exists)
        XCTAssertTrue(app.staticTexts["RPTC repeater set"].exists)
        XCTAssertFalse(app.staticTexts["RPTC repeater set · rep 2 of 7"].exists)
        attachScreenshot(named: "Repeater grouped cycles", app: app, centering: "Repeat 6 times")

        reveal("RPTC repeater set · rep 7 of 7", in: app)
        XCTAssertTrue(app.staticTexts["173s rest"].exists)
        reveal("RPTC repeater set · between-set rest", in: app)
        attachScreenshot(named: "Repeater final recovery", app: app)
    }

    func testRepeatedRoundsUseTheirDeclaredHangRestCycles() {
        let app = launchPlan("method.intermediate-hangboarding.repeaters")
        reveal("Repeat 4 times", in: app)
        XCTAssertGreaterThanOrEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", "Repeat 4 times")).count, 2)
        XCTAssertEqual(app.otherElements.matching(identifier: "plan.sessionFlow").count, 1)
        let repeatCards = app.otherElements.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "plan.flow.repeat.")
        ).allElementsBoundByIndex
        let identifiers = repeatCards.map(\.identifier)
        XCTAssertGreaterThanOrEqual(identifiers.count, 2)
        XCTAssertEqual(Set(identifiers).count, identifiers.count, "Declared repeat cards must have distinct identifiers")
        XCTAssertTrue(app.staticTexts["Repeaters"].exists)
        XCTAssertTrue(app.staticTexts["105s recovery"].exists)
        attachScreenshot(named: "Declared repeated rounds", app: app)
    }

    func testFirstHoldPreviewShowsItsInstructionsBeforeStarting() {
        let app = launchPlan("metolius.generic-ten-minute.entry")
        reveal("FIRST HOLD CUE", in: app)

        let preview = app.otherElements["plan.firstHoldCue"]
        XCTAssertTrue(preview.exists)
        let instruction = "Hang from the jugs for 15 seconds. Use the remaining time to rest until the next minute."
        XCTAssertTrue(preview.staticTexts[instruction].exists)
        XCTAssertTrue(preview.staticTexts["60-second source cycle · remaining time rest"].exists)
        reveal(instruction, in: app)
        attachScreenshot(named: "First hold instructions before starting", app: app,
                         centering: instruction)
    }

    func testRestPreviewShowsNextHoldInstructionsAndKeepsRecoveryTiming() {
        assertRestPreview(landscape: false)
    }

    func testLandscapeRestPreviewShowsNextHoldInstructionsAndKeepsRecoveryTiming() {
        assertRestPreview(landscape: true)
    }

    private func assertRestPreview(landscape: Bool) {
        let app = launchPlan("beastmaker-max-hangs", landscape: landscape)
        defer { app.terminate() }
        let recovery = "Rest at least 3 minutes. Pause longer until you feel fully recovered."
        let upcoming = "Use a hold and grip you want to improve; hang for 10 seconds."
        reveal(recovery, in: app)

        let rest = app.otherElements["plan.flow.step.beastmaker-max-hangs.rest-1"]
        XCTAssertTrue(rest.exists)
        XCTAssertTrue(rest.staticTexts["3m"].exists)
        XCTAssertTrue(rest.staticTexts["180-second rest"].exists)
        XCTAssertTrue(rest.staticTexts[recovery].exists)
        XCTAssertTrue(rest.staticTexts[upcoming].exists)
        // The first hang uses the same instruction; scroll the recovery row
        // itself into view so the screenshot shows its upcoming-work cue.
        if rest.frame.maxY > app.windows.firstMatch.frame.height * 0.85 {
            scrollUp(in: app, distance: 0.25)
        }
        attachScreenshot(named: "Rest preview with next hold instructions \(landscape ? "landscape" : "portrait")",
                         app: app)
    }

    private func launchPlan(_ id: String, landscape: Bool = false, boardID: String? = nil,
                            resetHoldSelections: Bool = true, reviewStep: Int? = nil) -> XCUIApplication {
        XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
        let app = XCUIApplication()
        if resetHoldSelections {
            app.launchArguments = ["-HangTen.planHoldSelections.v1", "", "-HangTen.maxHangsDepths.v1", ""]
        }
        app.launchEnvironment["HANGTEN_REVIEW_PLAN"] = "1"
        app.launchEnvironment["HANGTEN_REVIEW_PLAN_ID"] = id
        if let boardID { app.launchEnvironment["HANGTEN_REVIEW_BOARD_ID"] = boardID }
        if let reviewStep {
            app.launchEnvironment["HANGTEN_REVIEW_STEP"] = String(reviewStep)
            // This route reviews hold selection, independently of simulator audio services.
            app.launchArguments += ["-workoutAudioCuesEnabled", "NO"]
        }
        app.launchEnvironment[landscape ? "HANGTEN_REVIEW_LANDSCAPE" : "HANGTEN_REVIEW_PORTRAIT"] = "1"
        app.launch()
        XCTAssertTrue(app.navigationBars["Plan"].waitForExistence(timeout: 20))
        let orientation = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                let frame = app.windows.firstMatch.frame
                return landscape ? frame.width > frame.height : frame.height > frame.width
            },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [orientation], timeout: 10), .completed)
        return app
    }

    private func reveal(_ text: String, in app: XCUIApplication) {
        let element = app.staticTexts[text].firstMatch
        for _ in 0..<8 {
            if element.exists, element.isHittable { return }
            scrollUp(in: app)
        }
        XCTAssertTrue(element.isHittable, "Plan flow content must be visible: \(text)")
    }

    private func scrollUp(in app: XCUIApplication, distance: CGFloat = 0.45) {
        // The page margin avoids board orbit gestures and the floating tab bar.
        let scrollView = app.scrollViews.firstMatch
        let flow = app.otherElements["plan.sessionFlow"]
        let marginX = (flow.frame.minX - scrollView.frame.minX - 8) / scrollView.frame.width
        let start = scrollView.coordinate(withNormalizedOffset: CGVector(dx: marginX, dy: 0.7))
        let end = scrollView.coordinate(withNormalizedOffset: CGVector(dx: marginX, dy: 0.7 - distance))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    private func attachScreenshot(named name: String, app: XCUIApplication, centering text: String? = nil) {
        if let text, app.staticTexts[text].firstMatch.frame.minY > app.windows.firstMatch.frame.height * 0.55 {
            scrollUp(in: app, distance: 0.25)
        }
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
