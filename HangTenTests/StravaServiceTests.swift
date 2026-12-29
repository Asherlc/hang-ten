import XCTest
import Foundation
@testable import HangTen

@MainActor
final class StravaServiceTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suiteName = "StravaServiceTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() async throws {
        if let suiteName {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }
    }

    func testConfigurationRejectsMissingOrInvalidValues() {
        XCTAssertNil(StravaConfiguration(clientID: "", tokenHost: "example.com"))
        XCTAssertNil(StravaConfiguration(clientID: "abc", tokenHost: "example.com"))
        XCTAssertNil(StravaConfiguration(clientID: "123", tokenHost: "not-a-host"))
        XCTAssertNil(StravaConfiguration(clientID: "123", tokenHost: "$(STRAVA_TOKEN_HOST)"))
        XCTAssertNotNil(StravaConfiguration(clientID: "12345", tokenHost: "strava.example.com"))
    }

    func testOAuthCallbackRequiresStateScopeAndExactRedirect() throws {
        let host = "strava.example.com"
        let state = "state-123"
        let good = URL(string: "hangten://\(host)/strava/callback?code=abc&state=\(state)&scope=activity%3Awrite")!
        XCTAssertEqual(try StravaOAuthCallback.parse(good, expectedState: state, expectedHost: host), "abc")

        let commaScope = URL(string: "hangten://\(host)/strava/callback?code=abc&state=\(state)&scope=read,activity:write")!
        XCTAssertEqual(try StravaOAuthCallback.parse(commaScope, expectedState: state, expectedHost: host), "abc")

        let missingScope = URL(string: "hangten://\(host)/strava/callback?code=abc&state=\(state)")!
        XCTAssertThrowsError(try StravaOAuthCallback.parse(missingScope, expectedState: state, expectedHost: host)) { error in
            XCTAssertEqual(error as? StravaError, .invalidScope)
        }

        let badState = URL(string: "hangten://\(host)/strava/callback?code=abc&state=nope&scope=activity:write")!
        XCTAssertThrowsError(try StravaOAuthCallback.parse(badState, expectedState: state, expectedHost: host)) { error in
            XCTAssertEqual(error as? StravaError, .invalidState)
        }

        let denied = URL(string: "hangten://\(host)/strava/callback?error=access_denied&state=\(state)&scope=activity:write")!
        XCTAssertThrowsError(try StravaOAuthCallback.parse(denied, expectedState: state, expectedHost: host)) { error in
            XCTAssertEqual(error as? StravaError, .cancelled)
        }
    }

    func testWorkoutUploadBuildsLocalOffsetAndFormBody() throws {
        let tz = TimeZone(secondsFromGMT: -5 * 3600)!
        let start = Date(timeIntervalSince1970: 1_700_000_000) // 2023-11-14 22:13:20Z
        let end = start.addingTimeInterval(90)
        let session = WorkoutSessionRecord(
            id: UUID(),
            planID: "plan",
            planTitle: "Hangboard Session",
            recordedAt: start,
            startDate: start,
            endDate: end,
            motherboardIdentifier: nil,
            batteryValue: nil,
            steps: []
        )

        let upload = try XCTUnwrap(StravaWorkoutUpload.make(session: session, timeZone: tz))
        XCTAssertEqual(upload.elapsedTime, 90)
        XCTAssertEqual(upload.startDateLocal, "2023-11-14T17:13:20-05:00")
        XCTAssertTrue(upload.formBody.contains("name=Hangboard%20Session"))
        XCTAssertTrue(upload.formBody.contains("sport_type=Workout"))
        XCTAssertTrue(upload.formBody.contains("elapsed_time=90"))
        XCTAssertTrue(upload.formBody.contains("start_date_local=2023-11-14T17%3A13%3A20-05%3A00"))
    }

    func testMakeRejectsNonPositiveDuration() {
        let start = Date()
        let session = WorkoutSessionRecord(
            id: UUID(),
            planID: "plan",
            planTitle: "Hangboard Session",
            recordedAt: start,
            startDate: start,
            endDate: start,
            motherboardIdentifier: nil,
            batteryValue: nil,
            steps: []
        )
        XCTAssertNil(StravaWorkoutUpload.make(session: session))
    }

    func testKeychainSurvivingUninstallDoesNotOptInNewInstall() throws {
        let keychain = InMemoryKeychain()
        let creds = StravaCredentials(
            tokens: StravaTokenSet(accessToken: "a", refreshToken: "r", expiresAt: Date().timeIntervalSince1970 + 3600),
            accountID: UUID()
        )
        try keychain.save(creds)

        let config = try XCTUnwrap(StravaConfiguration(clientID: "12345", tokenHost: "strava.example.com"))
        let service = StravaService(configuration: config, transport: MockTransport(), keychain: keychain, defaults: defaults)

        XCTAssertFalse(service.isConnected)
        XCTAssertEqual(service.connectionState, .notConnected)
        XCTAssertNil(keychain.read())
    }

    func testConnectThenSavePostsOnceAndDisconnectClearsState() async throws {
        let config = try XCTUnwrap(StravaConfiguration(clientID: "12345", tokenHost: "strava.example.com"))
        let keychain = InMemoryKeychain()
        let transport = MockTransport()
        let service = StravaService(configuration: config, transport: transport, keychain: keychain, defaults: defaults)
        await service.connect()
        XCTAssertTrue(service.isConnected)

        let session = makeSession(id: UUID(), title: "Hangboard Session", seconds: 120)
        await service.handleSavedSession(session, for: try XCTUnwrap(service.connectionID))

        XCTAssertFalse(service.hasPendingUploads)
        let posts = transport.sentRequests.filter { $0.url?.absoluteString == "https://www.strava.com/api/v3/activities" }
        XCTAssertEqual(posts.count, 1)
        let body = try XCTUnwrap(String(data: try XCTUnwrap(posts.first?.httpBody), encoding: .utf8))
        XCTAssertTrue(body.contains("sport_type=Workout"))
        XCTAssertTrue(body.contains("name=Hangboard%20Session"))

        // Dedup: same saved session must not post again.
        await service.handleSavedSession(session, for: try XCTUnwrap(service.connectionID))
        let postsAfter = transport.sentRequests.filter { $0.url?.absoluteString == "https://www.strava.com/api/v3/activities" }
        XCTAssertEqual(postsAfter.count, 1)

        await service.disconnect()
        XCTAssertFalse(service.isConnected)
        XCTAssertNil(keychain.read())
        XCTAssertFalse(service.hasPendingUploads)
    }

    func testOfflineAndRateLimitRetryOnActivationButLostResponseNeedsConfirmation() async throws {
        let config = try XCTUnwrap(StravaConfiguration(clientID: "123", tokenHost: "strava.example.com"))
        let transport = MockTransport()
        let keychain = InMemoryKeychain()
        let service = StravaService(configuration: config, transport: transport, keychain: keychain, defaults: defaults)
        await service.connect()
        let connection = try XCTUnwrap(service.connectionID)
        let session = makeSession(id: UUID(), title: "Test", seconds: 90)
        transport.sendHandler = { _ in throw URLError(.notConnectedToInternet) }
        await service.handleSavedSession(session, for: connection)
        XCTAssertTrue(service.hasPendingUploads)
        XCTAssertFalse(service.hasUncertainUpload)

        let restored = StravaService(configuration: config, transport: transport, keychain: keychain, defaults: defaults)
        transport.sendHandler = { _ in StravaHTTPResult(status: 429, data: Data()) }
        await restored.retryOnActivation()
        XCTAssertTrue(restored.hasPendingUploads)
        XCTAssertFalse(restored.hasUncertainUpload)
        transport.sendHandler = { _ in throw URLError(.timedOut) }
        await restored.retryOnActivation()
        XCTAssertTrue(restored.hasUncertainUpload)
        let count = transport.sentRequests.count
        let relaunched = StravaService(configuration: config, transport: transport, keychain: keychain, defaults: defaults)
        transport.sendHandler = { _ in StravaHTTPResult(status: 201, data: Data()) }
        await relaunched.retryOnActivation()
        XCTAssertEqual(transport.sentRequests.count, count)
        await relaunched.retryPendingUploads()
        XCTAssertEqual(transport.sentRequests.count, count + 1)
        XCTAssertFalse(relaunched.hasPendingUploads)
    }

    func testRefreshRotatesCredentialsAndUsesLatestTokenForRevocation() async throws {
        let config = try XCTUnwrap(StravaConfiguration(clientID: "123", tokenHost: "strava.example.com"))
        let transport = MockTransport()
        let keychain = InMemoryKeychain()
        let service = StravaService(configuration: config, transport: transport, keychain: keychain, defaults: defaults)
        transport.sendHandler = { _ in
            StravaHTTPResult(status: 200, data: Data(#"{"access_token":"old","refresh_token":"r1","expires_at":1}"#.utf8))
        }
        await service.connect()
        transport.sendHandler = { request in
            if request.url == config.tokenBrokerURL {
                XCTAssertEqual(try JSONDecoder().decode([String:String].self, from: XCTUnwrap(request.httpBody)), ["refresh_token":"r1"])
                return StravaHTTPResult(status: 200, data: Data(#"{"access_token":"new","refresh_token":"r2","expires_at":4102444800}"#.utf8))
            }
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer new")
            return StravaHTTPResult(status: 201, data: Data())
        }
        let session = makeSession(id: UUID(), title: "Test", seconds: 60)
        await service.handleSavedSession(session, for: try XCTUnwrap(service.connectionID))
        XCTAssertEqual(keychain.read()?.tokens.refreshToken, "r2")
        XCTAssertFalse(service.hasPendingUploads)
        transport.sendHandler = { request in
            XCTAssertEqual(request.url, config.tokenRevokeURL)
            XCTAssertEqual(try JSONDecoder().decode([String:String].self, from: XCTUnwrap(request.httpBody)), ["refresh_token":"r2"])
            return StravaHTTPResult(status: 200, data: Data())
        }
        await service.disconnect()
        XCTAssertEqual(transport.sentRequests.last?.url, config.tokenRevokeURL)
    }

    func testAppendMustSucceedUnderSameConnectionForBothSavePaths() async throws {
        let transport = MockTransport()
        let config = try XCTUnwrap(StravaConfiguration(clientID: "123", tokenHost: "strava.example.com"))
        let service = StravaService(configuration: config, transport: transport, keychain: InMemoryKeychain(), defaults: defaults)
        let storage = ControllableAppendWorkoutSessionStore()
        let store = AppStore(workoutSessionStore: storage, stravaService: service, defaults: defaults)
        let session = makeSession(id: UUID(), title: "Session", seconds: 120)
        func posts() -> Int { transport.sentRequests.filter { $0.url?.path == "/api/v3/activities" }.count }
        func complete(_ result: Result<Void, Error>) async {
            storage.completeAppend(result)
            // The store publishes the append result asynchronously on the main queue.
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { DispatchQueue.main.async { continuation.resume() } }
            }
        }
        store.saveFreeformSession(session)
        await service.connect()
        await complete(.success(()))
        XCTAssertEqual(posts(), 0)
        store.saveFreeformSession(session)
        await complete(.failure(CocoaError(.fileWriteUnknown)))
        XCTAssertEqual(posts(), 0)
        store.saveFreeformSession(session)
        await service.disconnect()
        await service.connect()
        await complete(.success(()))
        XCTAssertEqual(posts(), 0)
        store.saveFreeformSession(session)
        await complete(.success(()))
        XCTAssertEqual(posts(), 1)
        let guided = makeSession(id: UUID(), title: "Guided", seconds: 60)
        store.markSessionComplete(PlanCatalog.metoliusTenMinute, startDate: guided.startDate, endDate: guided.endDate, session: guided)
        await complete(.success(()))
        XCTAssertEqual(posts(), 2)
    }

    private func makeSession(id: UUID, title: String, seconds: TimeInterval) -> WorkoutSessionRecord {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        return WorkoutSessionRecord(
            id: id,
            planID: "plan",
            planTitle: title,
            recordedAt: start,
            startDate: start,
            endDate: start.addingTimeInterval(seconds),
            motherboardIdentifier: nil,
            batteryValue: nil,
            steps: []
        )
    }
}

@MainActor
private final class MockTransport: StravaTransporting {
    var sendHandler: ((URLRequest) throws -> StravaHTTPResult)?
    private(set) var sentRequests: [URLRequest] = []

    func authorize(configuration: StravaConfiguration, state: String) async throws -> URL {
        URL(string: "\(configuration.callbackURL)?code=auth-code&state=\(state)&scope=activity:write")!
    }

    func send(_ request: URLRequest) async throws -> StravaHTTPResult {
        sentRequests.append(request)
        if let sendHandler { return try sendHandler(request) }
        switch request.url?.path {
        case "/token":
            return StravaHTTPResult(status: 200, data: Data(#"{"access_token":"a1","refresh_token":"r1","expires_at":4102444800}"#.utf8))
        case "/revoke": return StravaHTTPResult(status: 200, data: Data())
        case "/api/v3/activities": return StravaHTTPResult(status: 201, data: Data())
        default: throw URLError(.badURL)
        }
    }
}

private final class InMemoryKeychain: StravaKeychainStoring {
    private var value: StravaCredentials?
    func read() -> StravaCredentials? { value }
    func save(_ credentials: StravaCredentials) throws { value = credentials }
    func delete() { value = nil }
}
