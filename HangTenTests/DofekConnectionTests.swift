import CryptoKit
import Foundation
import XCTest

@testable import HangTen

@MainActor
final class DofekConnectionTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!
    private var credentials: FakeDofekCredentials!
    private var transport: FakeDofekTransport!

    override func setUp() {
        super.setUp()
        suite = "DofekConnectionTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        credentials = FakeDofekCredentials()
        transport = FakeDofekTransport()
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testActivityUsesDofekFieldNamesAndRoundTrips() throws {
        let activity = DofekActivity(
            id: UUID(uuidString: "8BFFB48A-110F-4A1E-8CC5-E201F1ABACDC")!,
            name: "Repeaters",
            startedAt: "2026-12-29T09:15:00-08:00",
            durationSeconds: 720
        )
        let data = try JSONEncoder().encode(activity)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(UUID(uuidString: try XCTUnwrap(object["external_id"] as? String)), activity.id)
        XCTAssertEqual(object["sport"] as? String, "hangboard")
        XCTAssertEqual(object["started_at"] as? String, activity.startedAt)
        XCTAssertEqual(object["duration_seconds"] as? Int, activity.durationSeconds)
        XCTAssertEqual(try JSONDecoder().decode(DofekActivity.self, from: data), activity)
    }

    func testWorkoutStartOffsetIsCapturedAndPreservedByFinishedFreeWorkout() throws {
        let startedAt = Date(timeIntervalSince1970: 1_798_566_900)
        var guided = WorkoutSessionState()
        guided.toggleRunning(uptime: 500, now: startedAt)
        let routineStartedAt = try XCTUnwrap(guided.routineStartedAt)
        XCTAssertEqual(
            guided.startUTCOffsetSeconds,
            TimeZone.current.secondsFromGMT(for: routineStartedAt)
        )

        let transitionNow = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-08T09:59:59Z"))
        let losAngeles = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        var crossingDST = WorkoutSessionState()
        crossingDST.toggleRunning(uptime: 500, now: transitionNow, timeZone: losAngeles)
        let actualRoutineStart = try XCTUnwrap(crossingDST.routineStartedAt)
        XCTAssertEqual(losAngeles.secondsFromGMT(for: transitionNow), -8 * 60 * 60)
        XCTAssertEqual(losAngeles.secondsFromGMT(for: actualRoutineStart), -7 * 60 * 60)
        XCTAssertEqual(crossingDST.startUTCOffsetSeconds, -7 * 60 * 60)

        let freeLog = FreeWorkoutLog(startedAt: startedAt, startUTCOffsetSeconds: -28_800)
        XCTAssertEqual(freeLog.finishedLog().startUTCOffsetSeconds, -28_800)
    }

    func testPKCEAndSingleUseCallbackValidation() throws {
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let expected = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        XCTAssertEqual(DofekConnection.challenge(verifier), expected)

        let callback = URL(string: "https://connect.example/oauth/dofek")!
        let valid = URL(
            string: "https://connect.example/oauth/dofek?code=one&state=state&iss=https%3A%2F%2Fdofek.fit%2F")!
        var attempt = DofekAuthorizationAttempt(state: "state", verifier: verifier)
        XCTAssertEqual(attempt.consume(callbackURL: valid, callback: callback), "one")
        XCTAssertNil(attempt.consume(callbackURL: valid, callback: callback))
        let duplicate = URL(
            string:
                "https://connect.example/oauth/dofek?code=one&code=two&state=state&iss=https%3A%2F%2Fdofek.fit%2F"
        )!
        let wrongIssuer = URL(
            string:
                "https://connect.example/oauth/dofek?code=one&state=state&iss=https%3A%2F%2Fevil.example%2F")!
        XCTAssertNil(DofekConnection.authorizationCode(from: duplicate, callback: callback, state: "state"))
        XCTAssertNil(DofekConnection.authorizationCode(from: wrongIssuer, callback: callback, state: "state"))
        let denialWithCode = URL(
            string:
                "https://connect.example/oauth/dofek?error=access_denied&code=one&state=state&iss=https%3A%2F%2Fdofek.fit%2F"
        )!
        let emptyCode = URL(
            string: "https://connect.example/oauth/dofek?code=&state=state&iss=https%3A%2F%2Fdofek.fit%2F"
        )!
        let explicitPort = URL(
            string:
                "https://connect.example:443/oauth/dofek?code=one&state=state&iss=https%3A%2F%2Fdofek.fit%2F"
        )!
        let fragment = URL(
            string:
                "https://connect.example/oauth/dofek?code=one&state=state&iss=https%3A%2F%2Fdofek.fit%2F#extra"
        )!
        XCTAssertNil(
            DofekConnection.authorizationCode(from: denialWithCode, callback: callback, state: "state"))
        XCTAssertNil(DofekConnection.authorizationCode(from: emptyCode, callback: callback, state: "state"))
        XCTAssertNil(
            DofekConnection.authorizationCode(from: explicitPort, callback: callback, state: "state"))
        XCTAssertNil(DofekConnection.authorizationCode(from: fragment, callback: callback, state: "state"))
        var mismatchedAttempt = DofekAuthorizationAttempt(state: "other-state", verifier: verifier)
        XCTAssertNil(mismatchedAttempt.consume(callbackURL: valid, callback: callback))
        let connection = makeConnection()
        let authorizationURL = try XCTUnwrap(
            connection.authorizationURL(callback: callback, state: "state", verifier: verifier)
        )
        let items = try XCTUnwrap(
            URLComponents(url: authorizationURL, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(Set(items.map(\.name)).count, items.count)
        XCTAssertEqual(items.first(where: { $0.name == "state" })?.value, "state")
        XCTAssertEqual(items.first(where: { $0.name == "code_challenge" })?.value, expected)
        XCTAssertEqual(items.first(where: { $0.name == "scope" })?.value, "activity:write offline_access")
        XCTAssertEqual(items.first(where: { $0.name == "prompt" })?.value, "consent")
        XCTAssertEqual(items.first(where: { $0.name == "resource" })?.value, "https://dofek.fit/api/v1")
    }

    func testAuthorizationAttemptExchangesOnlyMatchingCallbackAndRequiresNewConsentForOldWorkout()
        async throws
    {
        transport.responses = [
            .http(200, [:], tokenJSON(access: "authorized-access", refresh: "authorized-refresh"))
        ]
        let connection = makeConnection()
        let startedBeforeConsent = Date().addingTimeInterval(-60)
        XCTAssertNil(
            connection.captureForSave(
                id: UUID(), title: "Before consent", startDate: startedBeforeConsent,
                endDate: Date(), startUTCOffsetSeconds: 0
            )
        )

        let (attempt, authorizationURL) = try XCTUnwrap(connection.startAuthorization())
        let authorizationItems = try XCTUnwrap(
            URLComponents(url: authorizationURL, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(Set(authorizationItems.map(\.name)).count, authorizationItems.count)
        XCTAssertEqual(
            authorizationItems.first(where: { $0.name == "scope" })?.value, "activity:write offline_access")
        XCTAssertEqual(
            authorizationItems.first(where: { $0.name == "resource" })?.value, "https://dofek.fit/api/v1")
        XCTAssertEqual(authorizationItems.first(where: { $0.name == "prompt" })?.value, "consent")
        let challenge = try XCTUnwrap(authorizationItems.first(where: { $0.name == "code_challenge" })?.value)
        XCTAssertEqual(challenge, DofekConnection.challenge(attempt.verifier))
        let state = attempt.state
        let callback = URL(
            string:
                "https://connect.example/oauth/dofek?code=auth-code&state=\(state)&iss=https%3A%2F%2Fdofek.fit%2F"
        )!
        connection.completeAuthorization(callback, error: nil, attempt: attempt)
        try await waitUntil { connection.connected }
        XCTAssertNil(
            connection.captureForSave(
                id: UUID(), title: "Pending before consent", startDate: startedBeforeConsent,
                endDate: Date(), startUTCOffsetSeconds: 0
            )
        )

        let tokenRequest = try XCTUnwrap(transport.requests.first(where: { $0.url?.path == "/token" }))
        let tokenBody = try XCTUnwrap(String(data: try XCTUnwrap(tokenRequest.httpBody), encoding: .utf8))
        let tokenItems = try XCTUnwrap(
            URLComponents(string: "https://form.invalid/?\(tokenBody)")?.queryItems)
        XCTAssertEqual(tokenItems.first(where: { $0.name == "grant_type" })?.value, "authorization_code")
        XCTAssertEqual(tokenItems.first(where: { $0.name == "code" })?.value, "auth-code")
        XCTAssertEqual(tokenItems.first(where: { $0.name == "code_verifier" })?.value, attempt.verifier)
        XCTAssertEqual(tokenItems.first(where: { $0.name == "resource" })?.value, "https://dofek.fit/api/v1")
        XCTAssertEqual(
            tokenItems.first(where: { $0.name == "redirect_uri" })?.value,
            "https://connect.example/oauth/dofek")
        let oldGrantSnapshot = connection.captureForSave(
            id: UUID(), title: "Consented", startDate: Date(), endDate: Date().addingTimeInterval(10),
            startUTCOffsetSeconds: 0
        )
        let snapshot = try XCTUnwrap(oldGrantSnapshot)
        connection.disconnect()
        seedConnected(expiring: false)
        let replacement = makeConnection()
        replacement.recordSaved(snapshot)
        XCTAssertEqual(replacement.pendingCount, 0)
        XCTAssertEqual(transport.requests.filter { $0.url?.path == "/api/v1/activities" }.count, 0)
        replacement.disconnect()
    }

    func testCancelledAndStaleAuthorizationAttemptsDoNotExchange() throws {
        let connection = makeConnection()
        let (cancelledAttempt, _) = try XCTUnwrap(connection.startAuthorization())
        connection.completeAuthorization(nil, error: URLError(.cancelled), attempt: cancelledAttempt)
        XCTAssertEqual(connection.status, "Dofek sign-in was canceled or could not be completed")

        let (staleAttempt, _) = try XCTUnwrap(connection.startAuthorization())
        connection.disconnect()
        let callback = URL(
            string:
                "https://connect.example/oauth/dofek?code=stale&state=\(staleAttempt.state)&iss=https%3A%2F%2Fdofek.fit%2F"
        )!
        connection.completeAuthorization(callback, error: nil, attempt: staleAttempt)

        XCTAssertEqual(connection.status, "Not connected")
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testDisabledConfigurationNeverReadsCredentialsOrUploads() {
        XCTAssertNil(
            DofekConfiguration(clientID: "client", callbackHost: "https://connect.example").callbackURL)
        XCTAssertNil(DofekConfiguration(clientID: "client", callbackHost: "connect.example:443").callbackURL)
        credentials.readCount = 0
        let connection = DofekConnection(
            configuration: DofekConfiguration(clientID: "", callbackHost: ""),
            defaults: defaults,
            transport: transport,
            credentials: credentials
        )
        connection.recordSaved(activity())
        XCTAssertFalse(connection.connected)
        XCTAssertEqual(connection.pendingCount, 0)
        XCTAssertEqual(credentials.readCount, 0)
        XCTAssertEqual(transport.requests.count, 0)
    }

    func test401RefreshesOnceAndRetriesIdenticalFrozenJSON() async throws {
        seedConnected(expiring: false)
        transport.responses = [
            .http(401, [:], Data()),
            .http(200, [:], tokenJSON(access: "new-access", refresh: "new-refresh")),
            .http(201, [:], Data()),
            .http(201, [:], Data()),
        ]
        let connection = makeConnection()
        connection.recordSaved(activity())
        let secondActivity = activity(name: "Second")
        connection.recordSaved(secondActivity)
        try await waitUntil { connection.pendingCount == 0 }

        XCTAssertEqual(transport.requests.count, 4)
        XCTAssertEqual(transport.requests[0].httpBody, transport.requests[2].httpBody)
        XCTAssertEqual(transport.requests[1].url?.path, "/token")
        XCTAssertEqual(transport.requests.filter { $0.url?.path == "/token" }.count, 1)
        XCTAssertEqual(
            try JSONDecoder().decode(DofekActivity.self, from: XCTUnwrap(transport.requests[3].httpBody)),
            secondActivity
        )
        XCTAssertEqual(connection.status, "Connected · 0 pending")
        connection.disconnect()
    }

    func test429PersistsRetryDateAndManualRetryCannotBypassIt() async throws {
        seedConnected(expiring: false)
        transport.responses = [
            .http(429, ["Retry-After": "120"], Data()),
            .http(201, [:], Data()),
        ]
        let connection = makeConnection()
        connection.recordSaved(activity())
        try await waitUntil { connection.status == "Upload paused · retry scheduled" }
        let saved = try XCTUnwrap(defaults.data(forKey: "HangTen.dofek.pending.v1.grant"))
        let item = try XCTUnwrap(JSONDecoder().decode([DofekStoredActivity].self, from: saved).first)
        XCTAssertGreaterThan(try XCTUnwrap(item.retryDate).timeIntervalSinceNow, 100)
        XCTAssertTrue(item.retryIsRateLimited == true)
        XCTAssertTrue(connection.retryBlockedByRateLimit)
        connection.retry()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(connection.pendingCount, 1)
        connection.disconnect()
    }

    func test503UploadPersistsRetryAfterAndManualRetryCannotBypassIt() async throws {
        seedConnected(expiring: false)
        transport.responses = [.http(503, ["Retry-After": "120"], Data())]
        let connection = makeConnection()
        connection.recordSaved(activity())
        try await waitUntil { connection.status == "Upload paused · retry scheduled" }

        let data = try XCTUnwrap(defaults.data(forKey: "HangTen.dofek.pending.v1.grant"))
        let item = try XCTUnwrap(JSONDecoder().decode([DofekStoredActivity].self, from: data).first)
        XCTAssertTrue(item.retryIsRateLimited == true)
        XCTAssertGreaterThan(try XCTUnwrap(item.retryDate).timeIntervalSinceNow, 100)
        connection.retry()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(transport.requests.count, 1)
        connection.disconnect()
    }

    func test503RefreshPersistsRetryAfterAndManualRetryCannotBypassIt() async throws {
        seedConnected(expiring: true)
        transport.responses = [.http(503, ["Retry-After": "120"], Data())]
        let connection = makeConnection()
        connection.recordSaved(activity())
        try await waitUntil { connection.status == "Upload paused · retry scheduled" }

        let data = try XCTUnwrap(defaults.data(forKey: "HangTen.dofek.pending.v1.grant"))
        let item = try XCTUnwrap(JSONDecoder().decode([DofekStoredActivity].self, from: data).first)
        XCTAssertTrue(item.retryIsRateLimited == true)
        XCTAssertGreaterThan(try XCTUnwrap(item.retryDate).timeIntervalSinceNow, 100)
        XCTAssertEqual(transport.requests.map { $0.url?.path }, ["/token"])
        connection.retry()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(transport.requests.count, 1)
        connection.disconnect()
    }

    func testManualRetryCanRetryExpiredTransientBackoff() async throws {
        seedConnected(expiring: false)
        transport.responses = [.http(503, [:], Data()), .http(201, [:], Data())]
        let connection = makeConnection()
        connection.recordSaved(activity())
        try await waitUntil { connection.pendingRetryDate != nil }
        let data = try XCTUnwrap(defaults.data(forKey: "HangTen.dofek.pending.v1.grant"))
        let item = try XCTUnwrap(JSONDecoder().decode([DofekStoredActivity].self, from: data).first)
        defaults.set(
            try JSONEncoder().encode([
                DofekStoredActivity(
                    id: item.id, payload: item.payload, attempts: item.attempts,
                    retryDate: Date().addingTimeInterval(-1), retryIsRateLimited: false
                )
            ]),
            forKey: "HangTen.dofek.pending.v1.grant"
        )
        connection.retry()
        try await waitUntil { connection.pendingCount == 0 }
        XCTAssertEqual(transport.requests.filter { $0.url?.path == "/api/v1/activities" }.count, 2)
        connection.disconnect()
    }

    func testServerFailurePersistsExponentialBackoff() async throws {
        seedConnected(expiring: false)
        transport.responses = [.http(503, [:], Data())]
        let connection = makeConnection()
        connection.recordSaved(activity())
        try await waitUntil { connection.status == "Upload paused · retry scheduled" }

        let data = try XCTUnwrap(defaults.data(forKey: "HangTen.dofek.pending.v1.grant"))
        let item = try XCTUnwrap(JSONDecoder().decode([DofekStoredActivity].self, from: data).first)
        XCTAssertEqual(item.attempts, 1)
        XCTAssertGreaterThan(try XCTUnwrap(item.retryDate).timeIntervalSinceNow, 4)
        XCTAssertFalse(item.retryIsRateLimited == true)
        XCTAssertEqual(connection.pendingCount, 1)
        connection.disconnect()
    }

    func testInvalidRetryAfterOn503FallsBackToExponentialBackoff() async throws {
        seedConnected(expiring: false)
        transport.responses = [.http(503, ["Retry-After": "not-a-date"], Data())]
        let connection = makeConnection()
        connection.recordSaved(activity())
        try await waitUntil { connection.status == "Upload paused · retry scheduled" }

        let data = try XCTUnwrap(defaults.data(forKey: "HangTen.dofek.pending.v1.grant"))
        let item = try XCTUnwrap(JSONDecoder().decode([DofekStoredActivity].self, from: data).first)
        XCTAssertFalse(item.retryIsRateLimited == true)
        XCTAssertGreaterThan(try XCTUnwrap(item.retryDate).timeIntervalSinceNow, 4)
        connection.disconnect()
    }

    func testRefresh503MissingOrInvalidRetryAfterFallsBackToExponentialBackoff() async throws {
        for headers: [String: String] in [[:], ["Retry-After": "not-a-date"]] {
            defaults.removePersistentDomain(forName: suite)
            credentials = FakeDofekCredentials()
            transport = FakeDofekTransport()
            seedConnected(expiring: true)
            transport.responses = [.http(503, headers, Data())]
            let connection = makeConnection()
            connection.recordSaved(activity())
            try await waitUntil { connection.status == "Upload paused · retry scheduled" }

            let data = try XCTUnwrap(defaults.data(forKey: "HangTen.dofek.pending.v1.grant"))
            let item = try XCTUnwrap(JSONDecoder().decode([DofekStoredActivity].self, from: data).first)
            XCTAssertFalse(item.retryIsRateLimited == true)
            XCTAssertGreaterThan(try XCTUnwrap(item.retryDate).timeIntervalSinceNow, 4)
            connection.disconnect()
        }
    }

    func testInvalidGrantClearsCredentialsAndRequestsReconnect() async throws {
        seedConnected(expiring: true)
        transport.responses = [.http(400, [:], Data("{\"error\":\"invalid_grant\"}".utf8))]
        let connection = makeConnection()
        connection.recordSaved(activity())
        try await waitUntil { !connection.connected }
        XCTAssertTrue(connection.requiresReconnect)
        XCTAssertEqual(
            connection.status,
            "Dofek authorization expired. Pending uploads were cleared. Your workouts are still saved in Hang Ten. Reconnect to send new workouts."
        )
        XCTAssertNil(credentials.values["grant"])
        XCTAssertEqual(connection.pendingCount, 0)
    }

    func testInvalidClientReportsRegistrationSetupError() async throws {
        seedConnected(expiring: true)
        transport.responses = [.http(401, [:], Data("{\"error\":\"invalid_client\"}".utf8))]
        let connection = makeConnection()
        connection.recordSaved(activity())
        try await waitUntil { connection.status.contains("setup error") }
        XCTAssertTrue(connection.connected)
        XCTAssertEqual(connection.pendingCount, 1)
        connection.disconnect()
    }

    func testSecond401DisconnectsAndRequestsReconnect() async throws {
        seedConnected(expiring: false)
        transport.responses = [
            .http(401, [:], Data()),
            .http(200, [:], tokenJSON(access: "new-access", refresh: "new-refresh")),
            .http(401, [:], Data()),
        ]
        let connection = makeConnection()
        connection.recordSaved(activity())
        try await waitUntil { connection.requiresReconnect }
        XCTAssertFalse(connection.connected)
        XCTAssertEqual(connection.pendingCount, 0)
        XCTAssertTrue(connection.status.contains("Reconnect"))
        XCTAssertTrue(connection.requiresReconnect)
        XCTAssertEqual(transport.requests.filter { $0.url?.path == "/token" }.count, 1)
    }

    func testFailedKeychainRotationStopsBeforeUsingNewToken() async throws {
        seedConnected(expiring: true)
        transport.responses = [.http(200, [:], tokenJSON(access: "new-access", refresh: "new-refresh"))]
        credentials.failWrites = true
        let connection = makeConnection()
        connection.recordSaved(activity())
        try await waitUntil { connection.requiresReconnect }
        XCTAssertFalse(connection.connected)
        XCTAssertEqual(transport.requests.filter { $0.url?.path == "/api/v1/activities" }.count, 0)
    }

    func testRelaunchAndActiveResumeRespectPersistedRetryDeadline() async throws {
        seedConnected(expiring: false)
        let activity = activity()
        let payload = try JSONEncoder().encode(activity)
        defaults.set(
            try JSONEncoder().encode([
                DofekStoredActivity(
                    id: activity.id,
                    payload: payload,
                    attempts: 1,
                    retryDate: Date().addingTimeInterval(120),
                    retryIsRateLimited: true
                )
            ]),
            forKey: "HangTen.dofek.pending.v1.grant"
        )
        let connection = makeConnection()
        connection.resumeUploads()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(transport.requests.count, 0)
        XCTAssertEqual(connection.pendingCount, 1)
        connection.disconnect()
    }

    func testPermanentUploadFailureRemovesQueueHead() async throws {
        seedConnected(expiring: false)
        transport.responses = [.http(422, [:], Data())]
        let connection = makeConnection()
        connection.recordSaved(activity())
        try await waitUntil { connection.pendingCount == 0 }
        XCTAssertEqual(
            connection.status, "A workout could not be uploaded (HTTP 422); removed from retry queue.")
    }

    func testLaterSuccessfulBatchClearsEarlierPermanentFailureFeedback() async throws {
        seedConnected(expiring: false)
        transport.responses = [.http(422, [:], Data()), .http(201, [:], Data())]
        let connection = makeConnection()
        connection.recordSaved(activity())
        try await waitUntil { connection.pendingCount == 0 }
        XCTAssertNotNil(connection.lastSkippedUploadError)

        transport.delayNanoseconds = 100_000_000
        connection.recordSaved(activity(name: "Later workout"))
        try await waitUntil { transport.requests.filter { $0.url?.path == "/api/v1/activities" }.count == 2 }
        XCTAssertNotNil(connection.lastSkippedUploadError)
        try await waitUntil { connection.pendingCount == 0 && connection.lastSkippedUploadError == nil }
        XCTAssertEqual(connection.status, "Connected · 0 pending")
        connection.disconnect()
    }

    func testDisconnectDuringUploadIgnoresStaleCompletion() async throws {
        seedConnected(expiring: false)
        transport.delayNanoseconds = 100_000_000
        transport.responses = [.http(201, [:], Data())]
        let connection = makeConnection()
        connection.recordSaved(activity())
        try await waitUntil { !transport.requests.isEmpty }
        connection.disconnect()
        try await Task.sleep(for: .milliseconds(150))

        XCTAssertFalse(connection.connected)
        XCTAssertEqual(connection.pendingCount, 0)
        XCTAssertEqual(connection.status, "Not connected")
        XCTAssertEqual(transport.requests.filter { $0.url?.path == "/api/v1/activities" }.count, 1)
    }

    func testAppStoreQueuesCapturedStartOffsetOnlyAfterLocalSaveSuccess() async throws {
        let start = Date().addingTimeInterval(-20)
        let (store, connection, defaults) = makeAppStoreSession(start: start, appendFails: false)
        let saved = expectation(description: "local save succeeds")
        store.saveFreeformSession(session(start: start, offset: -28_800)) { didSave in
            XCTAssertTrue(didSave)
            saved.fulfill()
        }
        await fulfillment(of: [saved], timeout: 2)
        try await waitUntil { !transport.requests.isEmpty }
        let body = try XCTUnwrap(transport.requests.first?.httpBody)
        let activity = try JSONDecoder().decode(DofekActivity.self, from: body)
        XCTAssertEqual(activity.startedAt, ISO8601DateFormatter.withOffset(-28_800).string(from: start))
        XCTAssertEqual(activity.durationSeconds, 20)
        XCTAssertEqual(defaults.string(forKey: "HangTen.dofek.grant.v1"), "grant")
        connection.disconnect()
        withExtendedLifetime(connection) {}
    }

    func testAppStoreDoesNotQueueWhenLocalSessionSaveFails() async {
        let start = Date().addingTimeInterval(-20)
        let (store, _, _) = makeAppStoreSession(start: start, appendFails: true)
        let saved = expectation(description: "local save fails")
        store.saveFreeformSession(session(start: start, offset: -28_800)) { didSave in
            XCTAssertFalse(didSave)
            saved.fulfill()
        }
        await fulfillment(of: [saved], timeout: 2)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    private func makeConnection() -> DofekConnection {
        DofekConnection(
            configuration: DofekConfiguration(clientID: "client", callbackHost: "connect.example"),
            defaults: defaults,
            transport: transport,
            credentials: credentials
        )
    }

    private func seedConnected(expiring: Bool) {
        defaults.set("grant", forKey: "HangTen.dofek.grant.v1")
        let tokens = DofekTokens(
            access: "old-access",
            refresh: "old-refresh",
            expires: expiring ? Date().addingTimeInterval(-1) : Date().addingTimeInterval(3600)
        )
        credentials.values["grant"] = try! JSONEncoder().encode(tokens)
    }

    private func activity(name: String = "Repeaters") -> DofekActivity {
        DofekActivity(id: UUID(), name: name, startedAt: "2026-12-29T09:15:00-08:00", durationSeconds: 720)
    }

    private func session(start: Date, offset: Int) -> WorkoutSessionRecord {
        WorkoutSessionRecord(
            id: UUID(),
            planID: "freeform",
            planTitle: "Freeform test",
            recordedAt: start.addingTimeInterval(20),
            startDate: start,
            endDate: start.addingTimeInterval(20),
            motherboardIdentifier: nil,
            batteryValue: nil,
            steps: [],
            startUTCOffsetSeconds: offset
        )
    }

    private func makeAppStoreSession(
        start: Date,
        appendFails: Bool
    ) -> (AppStore, DofekConnection, UserDefaults) {
        defaults.set("grant", forKey: "HangTen.dofek.grant.v1")
        defaults.set(start.addingTimeInterval(-1), forKey: "HangTen.dofek.consent-date.v1")
        let tokens = DofekTokens(
            access: "old-access", refresh: "old-refresh", expires: Date().addingTimeInterval(3600))
        credentials.values["grant"] = try! JSONEncoder().encode(tokens)
        let connection = makeConnection()
        let store = AppStore(
            workoutSessionStore: ImmediateDofekSessionStore(appendFails: appendFails),
            defaults: defaults,
            dofekConnection: connection
        )
        return (store, connection, defaults)
    }

    private func tokenJSON(access: String, refresh: String) -> Data {
        Data("{\"access_token\":\"\(access)\",\"refresh_token\":\"\(refresh)\",\"expires_in\":3600}".utf8)
    }

    private struct Timeout: Error {}

    private func waitUntil(
        timeout: TimeInterval = 2,
        condition: @MainActor () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline {
                throw Timeout()
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

private final class ImmediateDofekSessionStore: WorkoutSessionStoring {
    private(set) var sessions: [WorkoutSessionRecord] = []
    var persistenceError: String? { appendFails ? "save failed" : nil }
    private let appendFails: Bool

    init(appendFails: Bool) { self.appendFails = appendFails }

    func append(_ session: WorkoutSessionRecord, completion: @escaping (Result<Void, Error>) -> Void) {
        if appendFails {
            completion(.failure(URLError(.cannotWriteToFile)))
        } else {
            sessions.append(session)
            completion(.success(()))
        }
    }
    func remove(_ session: WorkoutSessionRecord, completion: @escaping (Result<Void, Error>) -> Void) {
        sessions.removeAll { $0.id == session.id }
        completion(.success(()))
    }
    func flush() {}
    func flush(completion: @escaping (Result<Void, Error>) -> Void) { completion(.success(())) }
}

extension ISO8601DateFormatter {
    fileprivate static func withOffset(_ seconds: Int) -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: seconds)
        return formatter
    }
}

private final class FakeDofekCredentials: DofekCredentialStore {
    var values: [String: Data] = [:]
    var readCount = 0
    var failWrites = false
    func read(_ id: String) -> Data? {
        readCount += 1
        return values[id]
    }
    func write(_ data: Data, id: String) throws {
        if failWrites { throw URLError(.cannotWriteToFile) }
        values[id] = data
    }
    func delete(_ id: String) { values[id] = nil }
}

private final class FakeDofekTransport: DofekTransport {
    enum Response {
        case http(Int, [String: String], Data)
    }
    private let lock = NSLock()
    private var sent: [URLRequest] = []
    private var scripted: [Response] = []
    var delayNanoseconds: UInt64 = 0
    var requests: [URLRequest] {
        lock.withLock { sent }
    }
    var responses: [Response] {
        get { lock.withLock { scripted } }
        set { lock.withLock { scripted = newValue } }
    }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (response, delay) = takeResponse(for: request)
        if delay > 0 {
            try await Task.sleep(nanoseconds: delay)
        }
        guard case .http(let status, let headers, let data) = response,
            let url = request.url,
            let http = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)
        else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }

    private func takeResponse(for request: URLRequest) -> (Response, UInt64) {
        lock.withLock {
            sent.append(request)
            return (scripted.isEmpty ? .http(500, [:], Data()) : scripted.removeFirst(), delayNanoseconds)
        }
    }
}
