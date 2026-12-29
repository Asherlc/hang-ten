import XCTest
@testable import HangTen

@MainActor
final class StravaPostingServiceTests: XCTestCase {
    private var suiteName = ""
    private var defaults = UserDefaults.standard
    private var tokenStore = MockStravaTokenStore()
    private var network = MockStravaTransport()
    private var authorizer = MockStravaAuthorizer()
    private var service: StravaPostingService!

    override func setUp() {
        super.setUp()
        suiteName = "StravaPostingServiceTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)
        tokenStore = MockStravaTokenStore()
        network = MockStravaTransport()
        authorizer = MockStravaAuthorizer()
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    // MARK: - Save gating

    func testEnqueueIsNoopWhenUnconfigured() {
        service = makeService(configuration: nil)
        service.enqueue(sessionID: UUID(), name: "Workout", startDate: Date(), endDate: Date().addingTimeInterval(60))
        XCTAssertEqual(service.pendingCount, 0)
        XCTAssertTrue(network.requests.isEmpty)
    }

    func testEnqueueIsNoopWhenDisconnected() throws {
        service = makeService(configuration: try makeConfiguration())
        XCTAssertFalse(service.isConnected)
        service.enqueue(sessionID: UUID(), name: "Workout", startDate: Date(), endDate: Date().addingTimeInterval(60))
        XCTAssertEqual(service.pendingCount, 0)
        XCTAssertTrue(network.requests.isEmpty)
    }

    func testEnqueueIsNoopWhenAutoPostDisabled() throws {
        tokenStore.session = makeStoredSession()
        service = makeService(configuration: try makeConfiguration(), autoPostEnabled: false)
        XCTAssertTrue(service.isConnected)
        XCTAssertFalse(service.isAutoPostEnabled)
        service.enqueue(sessionID: UUID(), name: "Workout", startDate: Date(), endDate: Date().addingTimeInterval(60))
        XCTAssertEqual(service.pendingCount, 0)
        XCTAssertTrue(network.requests.isEmpty)
    }

    func testConnectedSessionDefaultsToPausedWithoutSavedPreference() throws {
        tokenStore.session = makeStoredSession()
        // No auto-post key in defaults.
        defaults.removeObject(forKey: "HangTen.strava.autoPostEnabled.v1")
        service = StravaPostingService(
            configuration: try makeConfiguration(),
            tokenStore: tokenStore,
            transport: network,
            authenticator: authorizer,
            defaults: defaults
        )
        XCTAssertTrue(service.isConnected)
        XCTAssertFalse(service.isAutoPostEnabled)
    }

    func testEnqueueRejectsNonpositiveDuration() throws {
        tokenStore.session = makeStoredSession()
        service = makeService(configuration: try makeConfiguration())
        let now = Date()
        service.enqueue(sessionID: UUID(), name: "Workout", startDate: now, endDate: now)
        XCTAssertEqual(service.pendingCount, 0)
    }

    // MARK: - Deduplication

    func testEnqueueDeduplicatesBySessionID() throws {
        tokenStore.session = makeStoredSession()
        service = makeService(configuration: try makeConfiguration())
        let id = UUID()
        service.enqueue(sessionID: id, name: "Workout", startDate: Date(), endDate: Date().addingTimeInterval(60))
        service.enqueue(sessionID: id, name: "Workout", startDate: Date(), endDate: Date().addingTimeInterval(60))
        XCTAssertEqual(service.pendingCount, 1)
    }

    func testEnqueuePersistsQueueAcrossServiceInstances() throws {
        tokenStore.session = makeStoredSession()
        service = makeService(configuration: try makeConfiguration())
        let id = UUID()
        service.enqueue(sessionID: id, name: "Workout", startDate: Date(), endDate: Date().addingTimeInterval(60))
        let reloaded = makeService(configuration: try makeConfiguration())
        XCTAssertEqual(reloaded.pendingCount, 1)
    }

    func testRepeatedEnqueueAfterSuccessDoesNotPostAgain() async throws {
        tokenStore.session = makeStoredSession()
        network.setResult(data: Data(), response: try httpResponse(statusCode: 201))
        service = makeService(configuration: try makeConfiguration())
        let id = UUID()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let end = start.addingTimeInterval(60)
        service.enqueue(sessionID: id, name: "Workout", startDate: start, endDate: end)
        await waitUntil { [self] in self.service.pendingCount == 0 && self.network.requests.count == 1 }

        service.enqueue(sessionID: id, name: "Workout", startDate: start, endDate: end)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(network.requests.count, 1, "A completed post must not be sent again")
        XCTAssertEqual(service.pendingCount, 0)
    }

    // MARK: - Callback validation

    func testCallbackValidationExtractsCodeForExactCallbackWithScopeAndState() throws {
        let state = StravaOAuth.makeState()
        let callback = try makeCallbackURL(state: state, code: "auth-code-123")
        let expected = try XCTUnwrap(try makeConfiguration().callbackURL)
        XCTAssertEqual(StravaOAuth.validate(callback: callback, expected: expected, state: state), "auth-code-123")
    }

    func testCallbackValidationRejectsMismatchedState() throws {
        let state = StravaOAuth.makeState()
        let callback = try makeCallbackURL(state: "different-state", code: "auth-code")
        let expected = try XCTUnwrap(try makeConfiguration().callbackURL)
        XCTAssertNil(StravaOAuth.validate(callback: callback, expected: expected, state: state))
    }

    func testCallbackValidationRejectsMissingWriteScope() throws {
        let state = StravaOAuth.makeState()
        let callback = try makeCallbackURL(state: state, code: "auth-code", scope: "read")
        let expected = try XCTUnwrap(try makeConfiguration().callbackURL)
        XCTAssertNil(StravaOAuth.validate(callback: callback, expected: expected, state: state))
    }

    func testCallbackValidationRejectsForeignHost() throws {
        let state = StravaOAuth.makeState()
        var components = URLComponents()
        components.scheme = "hangten"
        components.host = "other.invalid"
        components.path = "/callback"
        components.queryItems = [
            .init(name: "state", value: state),
            .init(name: "code", value: "auth-code"),
            .init(name: "scope", value: StravaOAuth.requiredScope)
        ]
        let expected = try XCTUnwrap(try makeConfiguration().callbackURL)
        let callback = try XCTUnwrap(components.url)
        XCTAssertNil(StravaOAuth.validate(callback: callback, expected: expected, state: state))
    }

    func testCallbackValidationRejectsErrorCode() throws {
        let state = StravaOAuth.makeState()
        var components = URLComponents()
        components.scheme = "hangten"
        components.host = "tokens.example.invalid"
        components.path = "/callback"
        components.queryItems = [
            .init(name: "state", value: state),
            .init(name: "error", value: "access_denied"),
            .init(name: "scope", value: StravaOAuth.requiredScope)
        ]
        let expected = try XCTUnwrap(try makeConfiguration().callbackURL)
        let callback = try XCTUnwrap(components.url)
        XCTAssertNil(StravaOAuth.validate(callback: callback, expected: expected, state: state))
    }

    // MARK: - Token decoding

    func testTokensDecodeEpochSecondExpiry() throws {
        let json = """
        {"access_token":"access","refresh_token":"refresh","expires_at":1700000000}
        """.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let tokens = try decoder.decode(StravaTokens.self, from: json)
        XCTAssertEqual(tokens.accessToken, "access")
        XCTAssertEqual(tokens.refreshToken, "refresh")
        XCTAssertEqual(tokens.expiresAt.timeIntervalSince1970, 1_700_000_000, accuracy: 0.001)
    }

    func testTokensRoundTripThroughCoding() throws {
        let tokens = StravaTokens(accessToken: "a", refreshToken: "r", expiresAt: Date(timeIntervalSince1970: 1_700_000_000))
        let data = try JSONEncoder().encode(tokens)
        let decoded = try JSONDecoder().decode(StravaTokens.self, from: data)
        XCTAssertEqual(decoded, tokens)
    }


    // MARK: - Connect flow

    func testAuthorizeURLContainsClientIDRedirectStateAndWriteScope() throws {
        let redirect = try XCTUnwrap(makeConfiguration().callbackURL)
        let url = try XCTUnwrap(StravaOAuth.authorizeURL(clientID: "123456", redirectURI: redirect, state: "st-ate"))
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in
            item.value.map { (item.name, $0) }
        })
        XCTAssertEqual(components.host, "www.strava.com")
        XCTAssertEqual(query["client_id"], "123456")
        XCTAssertEqual(query["redirect_uri"], "hangten://tokens.example.invalid/callback")
        XCTAssertEqual(query["response_type"], "code")
        XCTAssertEqual(query["scope"], "activity:write")
        XCTAssertEqual(query["state"], "st-ate")
    }

    func testConnectExchangesCodeForTokensAndClearsStaleQueue() async throws {
        // A stale queued post from a previous account must never be sent with the new tokens.
        let accountID = UUID()
        defaults.set(
            try JSONEncoder().encode([
                XCTUnwrap(StravaPendingPost(sessionID: UUID(), name: "Stale", startDate: Date(), endDate: Date().addingTimeInterval(60), accountID: accountID))
            ]),
            forKey: "HangTen.strava.pendingPosts.v1"
        )
        authorizer.callbackCode = "new-code"
        network.setResult(data: tokenJSON(access: "new-access", refresh: "new-refresh"), response: try httpResponse(statusCode: 200))

        service = makeService(configuration: try makeConfiguration())
        await service.connect()
        await waitUntil { [self] in self.service.isConnected }

        XCTAssertTrue(service.isConnected)
        XCTAssertTrue(service.isAutoPostEnabled)
        XCTAssertEqual(service.pendingCount, 0)
        XCTAssertEqual(network.requests.count, 1)
        XCTAssertEqual(tokenStore.session?.tokens.accessToken, "new-access")

        let body = try XCTUnwrap(network.requests.first?.httpBody)
        let text = try XCTUnwrap(String(data: body, encoding: .utf8))
        XCTAssertTrue(text.contains("\"grant_type\":\"authorization_code\""))
        XCTAssertTrue(text.contains("\"code\":\"new-code\""))
    }

    func testConnectReportsInvalidGrantWithoutConnecting() async throws {
        authorizer.callbackCode = "bad-code"
        network.setResult(data: Data(), response: try httpResponse(statusCode: 400))

        service = makeService(configuration: try makeConfiguration())
        await service.connect()
        await waitUntil { [self] in self.service.errorMessage != nil }

        XCTAssertFalse(service.isConnected)
        XCTAssertNotNil(service.errorMessage)
        XCTAssertNil(tokenStore.session)
        XCTAssertEqual(network.requests.count, 1)
    }

    func testConnectRejectsCallbackWithMismatchedState() async throws {
        authorizer.callbackState = "other-state"

        service = makeService(configuration: try makeConfiguration())
        await service.connect()
        await waitUntil { [self] in self.service.errorMessage != nil }

        XCTAssertFalse(service.isConnected)
        XCTAssertEqual(network.requests.count, 0)
    }

    // MARK: - Posting

    func testSuccessfulPostSendsExpectedFieldsAndClearsQueue() async throws {
        tokenStore.session = makeStoredSession()
        network.setResult(data: Data(), response: try httpResponse(statusCode: 201))
        service = makeService(configuration: try makeConfiguration())
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        service.enqueue(sessionID: UUID(), name: "StravaTest", startDate: start, endDate: start.addingTimeInterval(60))

        await waitUntil { [self] in self.service.pendingCount == 0 && self.network.requests.count == 1 }
        XCTAssertEqual(service.pendingCount, 0)

        let activity = try XCTUnwrap(network.requests.last)
        XCTAssertEqual(activity.url?.absoluteString, "https://www.strava.com/api/v3/activities")
        XCTAssertEqual(activity.httpMethod, "POST")
        XCTAssertEqual(activity.value(forHTTPHeaderField: "Authorization"), "Bearer access-token")
        let body = try XCTUnwrap(String(data: XCTUnwrap(activity.httpBody), encoding: .utf8))
        XCTAssertTrue(body.contains("name=StravaTest"))
        XCTAssertTrue(body.contains("sport_type=Workout"))
        XCTAssertTrue(body.contains("elapsed_time=60"))
        XCTAssertTrue(body.contains("start_date_local="))
    }

    func testServerErrorIsAmbiguousAndDoesNotRetry() async throws {
        tokenStore.session = makeStoredSession()
        network.setResult(data: Data(), response: try httpResponse(statusCode: 502))
        service = makeService(configuration: try makeConfiguration())
        let id = UUID()
        let start = Date(timeIntervalSince1970: 1_700_000_100)
        service.enqueue(sessionID: id, name: "Test Workout", startDate: start, endDate: start.addingTimeInterval(60))

        await waitUntil { [self] in self.service.errorMessage != nil }
        XCTAssertEqual(service.pendingCount, 0, "A 5xx response is ambiguous and must not be retried automatically")
        XCTAssertEqual(network.requests.count, 1)

        // Re-enqueue same session must not post again (reserved/sent ID).
        service.enqueue(sessionID: id, name: "Test Workout", startDate: start, endDate: start.addingTimeInterval(60))
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(network.requests.count, 1)
    }

    func testRateLimitedPostRetriesLater() async throws {
        tokenStore.session = makeStoredSession()
        network.setResult(data: Data(), response: try httpResponse(statusCode: 429))
        service = makeService(configuration: try makeConfiguration())
        service.enqueue(sessionID: UUID(), name: "Rate Limited", startDate: Date(), endDate: Date().addingTimeInterval(60))

        await waitUntil { [self] in self.service.errorMessage != nil }
        XCTAssertEqual(service.pendingCount, 1, "429 is a safe retry-later response")

        network.setResult(data: Data(), response: try httpResponse(statusCode: 201))
        service.resume()
        await waitUntil { [self] in self.service.pendingCount == 0 }
        XCTAssertEqual(network.requests.count, 2)
    }

    func testUnauthorizedRevokesAndClearsLocalState() async throws {
        tokenStore.session = makeStoredSession()
        network.setResult(data: Data(), response: try httpResponse(statusCode: 401))
        service = makeService(configuration: try makeConfiguration())
        service.enqueue(sessionID: UUID(), name: "Test Workout", startDate: Date(), endDate: Date().addingTimeInterval(60))

        await waitUntil { [self] in self.service.errorMessage != nil }
        XCTAssertFalse(service.isConnected)
        XCTAssertEqual(service.pendingCount, 0)
        XCTAssertNil(tokenStore.session)
    }

    func testOfflineKeepsQueueForRetry() async throws {
        tokenStore.session = makeStoredSession()
        network.setError(URLError(.notConnectedToInternet))
        service = makeService(configuration: try makeConfiguration())
        service.enqueue(sessionID: UUID(), name: "Offline", startDate: Date(), endDate: Date().addingTimeInterval(60))

        await waitUntil { [self] in self.service.errorMessage != nil }
        XCTAssertEqual(service.pendingCount, 1, "Offline must keep the post for retry")

        // Recovery comes online and succeeds.
        network.setResult(data: Data(), response: try httpResponse(statusCode: 201))
        service.resume()
        await waitUntil { [self] in self.service.pendingCount == 0 }
        XCTAssertEqual(network.requests.count, 2)
    }

    func testTokenRefreshHappensBeforePost() async throws {
        let expiring = StravaStoredSession(
            accountID: UUID(),
            tokens: StravaTokens(accessToken: "old", refreshToken: "refresh", expiresAt: Date().addingTimeInterval(-10))
        )
        tokenStore.session = expiring
        // First call: refresh tokens; second call: activity POST.
        network.queue = [
            .success((tokenJSON(access: "refreshed", refresh: "refreshed"), try httpResponse(statusCode: 200))),
            .success((Data(), try httpResponse(statusCode: 201))),
        ]
        service = makeService(configuration: try makeConfiguration())
        service.enqueue(sessionID: UUID(), name: "Refreshed", startDate: Date(), endDate: Date().addingTimeInterval(60))
        await waitUntil { [self] in self.service.pendingCount == 0 && self.network.requests.count == 2 }

        XCTAssertEqual(network.requests.count, 2)
        XCTAssertEqual(tokenStore.session?.tokens.accessToken, "refreshed")
        let refreshRequest = try XCTUnwrap(network.requests.first)
        let postRequest = try XCTUnwrap(network.requests.last)
        XCTAssertEqual(refreshRequest.url?.absoluteString, "https://tokens.example.invalid/token")
        XCTAssertEqual(postRequest.url?.absoluteString, "https://www.strava.com/api/v3/activities")
        XCTAssertEqual(postRequest.value(forHTTPHeaderField: "Authorization"), "Bearer refreshed")
    }

    func testStaleQueueFromPreviousAccountIsNotSentAfterReconnect() async throws {
        // A post queued under account A remains durable while reconnecting under account B.
        let accountA = UUID()
        defaults.set(
            try JSONEncoder().encode([
                XCTUnwrap(StravaPendingPost(sessionID: UUID(), name: "Old Workout", startDate: Date(), endDate: Date().addingTimeInterval(60), accountID: accountA))
            ]),
            forKey: "HangTen.strava.pendingPosts.v1"
        )

        tokenStore.session = StravaStoredSession(
            accountID: UUID(),
            tokens: StravaTokens(accessToken: "access-token", refreshToken: "refresh-token", expiresAt: .distantFuture)
        )
        let reloaded = makeService(configuration: try makeConfiguration())
        XCTAssertEqual(reloaded.pendingCount, 1)
        await waitUntil { [self] in reloaded.pendingCount == 1 && self.network.requests.isEmpty }
        XCTAssertEqual(network.requests.count, 0, "Stale post must not be sent to the new account")
    }

    // MARK: - Disconnect

    func testDisconnectClearsTokensQueueAndSendsBestEffortDeauthorize() async throws {
        tokenStore.session = makeStoredSession()
        service = makeService(configuration: try makeConfiguration())
        service.enqueue(sessionID: UUID(), name: "Workout", startDate: Date(), endDate: Date().addingTimeInterval(60))
        XCTAssertEqual(service.pendingCount, 1)

        service.disconnect()

        XCTAssertFalse(service.isConnected)
        XCTAssertFalse(service.isAutoPostEnabled)
        XCTAssertEqual(service.pendingCount, 0)
        XCTAssertNil(tokenStore.session)
        XCTAssertNil(defaults.object(forKey: "HangTen.strava.autoPostEnabled.v1"))
        await waitUntil { [self] in self.network.requests.contains { $0.url?.absoluteString == "https://www.strava.com/oauth/deauthorize" } }
        XCTAssertTrue(
            network.requests.contains { $0.url?.absoluteString == "https://www.strava.com/oauth/deauthorize" },
            "Disconnect must send a best-effort deauthorize"
        )
    }

    func testDisconnectWithoutSessionStillClearsLocalState() throws {
        service = makeService(configuration: try makeConfiguration())
        service.disconnect()
        XCTAssertFalse(service.isConnected)
        XCTAssertEqual(service.pendingCount, 0)
    }

    // MARK: - Form encoding

    func testFormEncodingEscapesPlusAndAmpersand() throws {
        let body = StravaPostingService.formBody([("name", "A+B & C")])
        let text = try XCTUnwrap(String(data: body, encoding: .utf8))
        let pairs = text.split(separator: "&").compactMap { pair -> (String, String)? in
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            let decode = { (value: String) in
                value.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
            }
            guard let key = decode(parts[0]), let value = decode(parts[1]) else { return nil }
            return (key, value)
        }
        XCTAssertEqual(pairs.count, 1)
        XCTAssertEqual(pairs.first?.0, "name")
        XCTAssertEqual(pairs.first?.1, "A+B & C")
        XCTAssertFalse(text.contains("A+B & C"))
        XCTAssertTrue(text.contains("%2B"))
        XCTAssertTrue(text.contains("%26"))
    }

    // MARK: - Helpers

    private func makeService(configuration: StravaConfiguration?, autoPostEnabled: Bool? = nil) -> StravaPostingService {
        if let autoPostEnabled {
            defaults.set(autoPostEnabled, forKey: "HangTen.strava.autoPostEnabled.v1")
        } else if defaults.object(forKey: "HangTen.strava.autoPostEnabled.v1") == nil {
            // Simulate an already-configured connected user for tests that seed a session.
            defaults.set(tokenStore.session != nil, forKey: "HangTen.strava.autoPostEnabled.v1")
        }
        return StravaPostingService(
            configuration: configuration,
            tokenStore: tokenStore,
            transport: network,
            authenticator: authorizer,
            defaults: defaults
        )
    }

    private func makeConfiguration() throws -> StravaConfiguration {
        StravaConfiguration(
            clientID: "123456",
            tokenURL: try XCTUnwrap(URL(string: "https://tokens.example.invalid/token"))
        )
    }

    private func makeStoredSession() -> StravaStoredSession {
        StravaStoredSession(
            accountID: UUID(),
            tokens: StravaTokens(accessToken: "access-token", refreshToken: "refresh-token", expiresAt: .distantFuture)
        )
    }

    private func makeCallbackURL(state: String, code: String, scope: String = "activity:write") throws -> URL {
        var components = URLComponents()
        components.scheme = "hangten"
        components.host = "tokens.example.invalid"
        components.path = "/callback"
        components.queryItems = [
            .init(name: "state", value: state),
            .init(name: "code", value: code),
            .init(name: "scope", value: scope)
        ]
        return try XCTUnwrap(components.url)
    }

    private func tokenJSON(access: String, refresh: String) -> Data {
        let payload: [String: Any] = [
            "access_token": access,
            "refresh_token": refresh,
            "expires_at": Int(Date().addingTimeInterval(3600).timeIntervalSince1970)
        ]
        return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
    }

    private func httpResponse(statusCode: Int) throws -> HTTPURLResponse {
        try XCTUnwrap(HTTPURLResponse(
            url: XCTUnwrap(URL(string: "https://www.strava.com")),
            statusCode: statusCode,
            httpVersion: nil,
            headerFields: nil
        ))
    }

    private func waitUntil(
        _ condition: @escaping () -> Bool,
        timeout: TimeInterval = 2,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(condition(), file: file, line: line)
    }
}

// MARK: - Mocks

final class MockStravaTokenStore: StravaSessionStoring {
    var session: StravaStoredSession?

    init(session: StravaStoredSession? = nil) {
        self.session = session
    }

    func load() -> StravaStoredSession? { session }
    func save(_ session: StravaStoredSession) -> Bool {
        self.session = session
        return true
    }
    func clear() { session = nil }
}

final class MockStravaTransport: StravaTransport, @unchecked Sendable {
    private let stateQueue = DispatchQueue(label: "MockStravaTransport")
    private var _requests: [URLRequest] = []
    private var _result: Result<(Data, HTTPURLResponse), Error> = .failure(StravaPostingError.invalidResponse)
    private var _queue: [Result<(Data, HTTPURLResponse), Error>] = []

    var requests: [URLRequest] {
        stateQueue.sync { _requests }
    }

    var queue: [Result<(Data, HTTPURLResponse), Error>] {
        get { stateQueue.sync { _queue } }
        set { stateQueue.sync { _queue = newValue } }
    }

    func setResult(data: Data, response: HTTPURLResponse) {
        stateQueue.sync { _result = .success((data, response)) }
    }

    func setResult(data: Data, statusCode: Int, url: URL = URL(string: "https://www.strava.com")!) {
        let response = HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil)!
        stateQueue.sync { _result = .success((data, response)) }
    }

    func setError(_ error: Error) {
        stateQueue.sync { _result = .failure(error) }
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let queuedOrCurrent: Result<(Data, HTTPURLResponse), Error> = stateQueue.sync {
            _requests.append(request)
            if !_queue.isEmpty {
                return _queue.removeFirst()
            }
            return _result
        }
        return try queuedOrCurrent.get()
    }
}

final class MockStravaAuthorizer: StravaAuthorizing {
    var callbackCode: String?
    var callbackState: String?
    var callbackScope: String?
    var received: (clientID: String, redirectURI: URL, state: String)?

    func authorize(
        clientID: String,
        redirectURI: URL,
        state: String,
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        received = (clientID, redirectURI, state)
        var components = URLComponents()
        components.scheme = redirectURI.scheme
        components.host = redirectURI.host
        components.path = redirectURI.path
        components.queryItems = [
            .init(name: "state", value: callbackState ?? state),
            .init(name: "code", value: callbackCode ?? "code"),
            .init(name: "scope", value: callbackScope ?? StravaOAuth.requiredScope)
        ]
        guard let url = components.url else {
            completion(.failure(StravaPostingError.invalidResponse))
            return
        }
        completion(.success(url))
    }
}
