import AuthenticationServices
import Foundation
import Security
import UIKit

/// Public configuration supplied through Info.plist build settings. The client
/// ID is public by design; no client secret is ever bundled in the app.
struct StravaConfiguration: Equatable {
    static let authorizeURL = URL(string: "https://www.strava.com/oauth/mobile/authorize")!
    static let activitiesURL = URL(string: "https://www.strava.com/api/v3/activities")!
    static let deauthorizeURL = URL(string: "https://www.strava.com/oauth/deauthorize")!

    let clientID: String
    let tokenURL: URL

    /// `hangten://<token-service-host>/callback`; matches the callback domain
    /// registered on the Strava developer dashboard.
    var callbackURL: URL? {
        guard let host = tokenURL.host?.lowercased(), !host.isEmpty else { return nil }
        return URL(string: "hangten://\(host)/callback")
    }

    static var current: StravaConfiguration? {
        let bundle = Bundle.main
        guard let clientID = bundle.object(forInfoDictionaryKey: "STRAVA_CLIENT_ID") as? String,
              !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let tokenValue = bundle.object(forInfoDictionaryKey: "STRAVA_TOKEN_URL") as? String,
              let tokenURL = URL(string: tokenValue.trimmingCharacters(in: .whitespacesAndNewlines)),
              tokenURL.scheme?.lowercased() == "https",
              let host = tokenURL.host, !host.isEmpty else { return nil }
        return StravaConfiguration(clientID: clientID, tokenURL: tokenURL)
    }
}

enum StravaOAuth {
    static let requiredScope = "activity:write"

    static func makeState() -> String {
        "\(UUID().uuidString)-\(UUID().uuidString)"
    }

    static func authorizeURL(clientID: String, redirectURI: URL, state: String) -> URL? {
        var components = URLComponents(url: StravaConfiguration.authorizeURL, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI.absoluteString),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "approval_prompt", value: "auto"),
            URLQueryItem(name: "scope", value: requiredScope),
            URLQueryItem(name: "state", value: state)
        ]
        return components?.url
    }

    /// Returns the authorization code only when the callback matches the
    /// expected `hangten://<host>/callback` with matching state and scope.
    static func validate(callback: URL, expected: URL, state expectedState: String) -> String? {
        guard !expectedState.isEmpty,
              let components = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              let expectedComponents = URLComponents(url: expected, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == expectedComponents.scheme?.lowercased(),
              components.host?.lowercased() == expectedComponents.host?.lowercased(),
              components.port == expectedComponents.port,
              components.user == nil,
              components.password == nil,
              components.path == expectedComponents.path,
              components.fragment == nil else { return nil }

        var values: [String: String] = [:]
        for item in components.queryItems ?? [] {
            guard let value = item.value else { return nil }
            if values[item.name] != nil { return nil }
            values[item.name] = value
        }
        guard values["error"] == nil,
              values["state"] == expectedState,
              let scope = values["scope"],
              scope.split(separator: ",").map(String.init).contains(requiredScope),
              let code = values["code"], !code.isEmpty else { return nil }
        return code
    }
}

struct StravaTokens: Codable, Equatable {
    let accessToken: String
    let refreshToken: String
    let expiresAt: Date

    /// Explicit snake_case keys keep decoding independent of key strategy; the
    /// network decoder supplies `.secondsSince1970` for `expires_at`.
    private enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresAt = "expires_at"
    }

    var expiresSoon: Bool {
        expiresAt <= Date().addingTimeInterval(60)
    }
}

struct StravaStoredSession: Codable, Equatable {
    /// Local identity for a connected Strava account; queued posts carry it so
    /// a disconnect or reconnect can never deliver stale results to a new account.
    let accountID: UUID
    let tokens: StravaTokens
}

protocol StravaSessionStoring: AnyObject {
    func load() -> StravaStoredSession?
    @discardableResult func save(_ session: StravaStoredSession) -> Bool
    func clear()
}

/// Device-only Keychain storage for Strava tokens.
final class KeychainStravaSessionStore: StravaSessionStoring {
    private let service = "com.hangten.strava"
    private let account = "session-v1"

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }()

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }()

    func load() -> StravaStoredSession? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? Self.decoder.decode(StravaStoredSession.self, from: data)
    }

    @discardableResult
    func save(_ session: StravaStoredSession) -> Bool {
        guard let data = try? Self.encoder.encode(session) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let updates: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data
        ]
        let addStatus = SecItemAdd(query.merging(updates) { $1 } as CFDictionary, nil)
        if addStatus == errSecDuplicateItem {
            return SecItemUpdate(query as CFDictionary, updates as CFDictionary) == errSecSuccess
        }
        return addStatus == errSecSuccess
    }

    func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        _ = SecItemDelete(query as CFDictionary)
    }
}

enum StravaPostingError: Error, Equatable {
    /// 400/401 from the token endpoint or 401 from the activity endpoint.
    case invalidGrant
    /// Definite HTTP failure that is safe to retry later.
    case server(status: Int)
    /// No HTTP response (timeout or dropped connection); the server may have
    /// accepted the write, so automatic retry would risk a duplicate post.
    case ambiguous
    case invalidResponse
    case insecureURL
}

/// Tiny injectable async transport, allowing isolated tests without network.
protocol StravaTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Ephemeral URLSession with no caches or cookie storage.
final class URLSessionStravaTransport: NSObject, StravaTransport, URLSessionTaskDelegate, @unchecked Sendable {
    private let session: URLSession

    override init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        session = URLSession(configuration: configuration)
        super.init()
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard request.url?.scheme?.lowercased() == "https" else {
            throw StravaPostingError.insecureURL
        }
        let (data, response) = try await session.data(for: request, delegate: self)
        guard let http = response as? HTTPURLResponse else {
            throw StravaPostingError.invalidResponse
        }
        return (data, http)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // Do not forward credentials to unexpected redirect targets.
        completionHandler(nil)
    }
}

protocol StravaAuthorizing: AnyObject {
    func authorize(
        clientID: String,
        redirectURI: URL,
        state: String,
        completion: @escaping (Result<URL, Error>) -> Void
    )
}

/// Retains the ASWebAuthenticationSession for the duration of an explicit
/// Connect action. It is never started on launch or in the background.
final class ASWebStravaAuthorizer: NSObject, StravaAuthorizing,
    ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var completion: ((Result<URL, Error>) -> Void)?

    func authorize(
        clientID: String,
        redirectURI: URL,
        state: String,
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        guard let authorizationURL = StravaOAuth.authorizeURL(
            clientID: clientID,
            redirectURI: redirectURI,
            state: state
        ) else {
            completion(.failure(StravaPostingError.invalidResponse))
            return
        }
        let authSession = ASWebAuthenticationSession(
            url: authorizationURL,
            callbackURLScheme: redirectURI.scheme
        ) { [weak self] callbackURL, error in
            let result: Result<URL, Error>
            if let callbackURL {
                result = .success(callbackURL)
            } else if let error {
                result = .failure(error)
            } else {
                result = .failure(StravaPostingError.invalidResponse)
            }
            self?.session = nil
            self?.completion = nil
            completion(result)
        }
        authSession.presentationContextProvider = self
        authSession.prefersEphemeralWebBrowserSession = false
        self.session = authSession
        self.completion = completion
        guard authSession.start() else {
            self.session = nil
            self.completion = nil
            completion(.failure(StravaPostingError.invalidResponse))
            return
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
}

/// Minimal snapshot queued after a successful local workout save.
struct StravaPendingPost: Codable, Equatable, Identifiable {
    let sessionID: UUID
    let accountID: UUID
    let name: String
    let startDateLocal: String
    let elapsedTime: Int

    var id: UUID { sessionID }

    private static let localDateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [
            .withFullDate, .withTime, .withDashSeparatorInDate, .withColonSeparatorInTime
        ]
        formatter.timeZone = .current
        return formatter
    }()

    init?(
        sessionID: UUID,
        name: String,
        startDate: Date,
        endDate: Date,
        accountID: UUID
    ) {
        let duration = endDate.timeIntervalSince(startDate)
        guard duration.isFinite, duration > 0 else { return nil }
        let elapsed = duration >= Double(Int.max) ? Int.max : Int(ceil(duration))
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sessionID = sessionID
        self.accountID = accountID
        self.name = trimmedName.isEmpty ? "Hang Ten Workout" : trimmedName
        startDateLocal = Self.localDateFormatter.string(from: startDate)
        self.elapsedTime = elapsed
    }
}

/// Opt-in, serialized Strava uploader for newly saved workouts.
@MainActor
final class StravaPostingService: ObservableObject {
    static let isConfigured: Bool = StravaConfiguration.current != nil

    private static let queueKey = "HangTen.strava.pendingPosts.v1"
    private static let autoPostEnabledKey = "HangTen.strava.autoPostEnabled.v1"
    private static let inFlightKey = "HangTen.strava.inFlightIDs.v1"
    private static let maximumQueueCount = 20
    private static let maximumInFlightCount = 50

    @Published private(set) var isConnected = false
    @Published private(set) var isConnecting = false
    @Published private(set) var isAutoPostEnabled = true
    @Published private(set) var errorMessage: String?
    @Published private(set) var pendingCount = 0

    var statusLabel: String {
        if isConnecting { return "Connecting" }
        guard isConnected else { return "Not connected" }
        return isAutoPostEnabled ? "Posting on" : "Paused"
    }

    var statusDetail: String? {
        guard isConnected, isAutoPostEnabled, pendingCount > 0 else { return nil }
        return "\(pendingCount) workout\(pendingCount == 1 ? "" : "s") waiting to post."
    }

    private let configuration: StravaConfiguration?
    private let tokenStore: StravaSessionStoring
    private let transport: StravaTransport
    private let authenticator: StravaAuthorizing
    private let defaults: UserDefaults
    private var storedSession: StravaStoredSession?
    private var pendingPosts: [StravaPendingPost] = []
    private var inFlightIDs: [UUID] = []
    private var isProcessing = false
    private var activeTask: Task<Void, Never>?

    init(
        configuration: StravaConfiguration? = .current,
        tokenStore: StravaSessionStoring = KeychainStravaSessionStore(),
        transport: StravaTransport = URLSessionStravaTransport(),
        authenticator: StravaAuthorizing? = nil,
        defaults: UserDefaults = .standard
    ) {
        self.configuration = configuration
        self.tokenStore = tokenStore
        self.transport = transport
        self.authenticator = authenticator ?? ASWebStravaAuthorizer()
        self.defaults = defaults
        isAutoPostEnabled = defaults.object(forKey: Self.autoPostEnabledKey) as? Bool ?? false

        guard configuration != nil else { return }
        storedSession = tokenStore.load()
        isConnected = storedSession != nil
        pendingPosts = Self.loadQueue(from: defaults)
        pendingCount = pendingPosts.count
        inFlightIDs = Self.loadInFlight(from: defaults)
        if isConnected {
            resume()
        }
    }

    func connect() async {
        guard let configuration, !isConnecting else { return }
        guard let callbackURL = configuration.callbackURL else {
            errorMessage = "Strava is not configured correctly."
            return
        }
        isConnecting = true
        errorMessage = nil
        defer { isConnecting = false }

        let state = StravaOAuth.makeState()
        let returnedCallback: URL
        do {
            returnedCallback = try await withCheckedThrowingContinuation { continuation in
                authenticator.authorize(
                    clientID: configuration.clientID,
                    redirectURI: callbackURL,
                    state: state
                ) { continuation.resume(with: $0) }
            }
        } catch {
            errorMessage = "Strava sign-in was cancelled or failed."
            return
        }

        guard let code = StravaOAuth.validate(
            callback: returnedCallback,
            expected: callbackURL,
            state: state
        ) else {
            errorMessage = "Strava returned an invalid authorization response."
            return
        }

        do {
            let tokens = try await requestTokens(
                url: configuration.tokenURL,
                body: ["grant_type": "authorization_code", "code": code]
            )
            let session = StravaStoredSession(accountID: UUID(), tokens: tokens)
            guard tokenStore.save(session) else {
                errorMessage = "Could not store Strava credentials securely."
                return
            }
            storedSession = session
            // Any queued post predates this account and must never be sent with it.
            pendingPosts.removeAll()
            persistQueue()
            inFlightIDs.removeAll()
            persistInFlight()
            isConnected = true
            isAutoPostEnabled = true
            defaults.set(true, forKey: Self.autoPostEnabledKey)
            errorMessage = nil
            resume()
        } catch StravaPostingError.invalidGrant {
            errorMessage = "Strava authorization was rejected. Try connecting again."
        } catch {
            errorMessage = "Could not connect to Strava. Try again."
        }
    }

    func setAutoPostEnabled(_ enabled: Bool) {
        isAutoPostEnabled = enabled
        defaults.set(enabled, forKey: Self.autoPostEnabledKey)
        if enabled {
            resume()
        }
    }

    func disconnect() {
        let accessToken = storedSession?.tokens.accessToken
        activeTask?.cancel()
        activeTask = nil
        isProcessing = false
        clearLocalState()
        // Best effort only: failures must never block local disconnect.
        if let accessToken {
            performBestEffortDeauthorize(accessToken: accessToken)
        }
    }

    /// Called only after a successful local workout save. There is no history scan.
    func enqueue(sessionID: UUID, name: String, startDate: Date, endDate: Date) {
        guard configuration != nil, isConnected, isAutoPostEnabled,
              let accountID = storedSession?.accountID,
              !pendingPosts.contains(where: { $0.sessionID == sessionID }),
              !inFlightIDs.contains(sessionID),
              let post = StravaPendingPost(
                  sessionID: sessionID, name: name, startDate: startDate,
                  endDate: endDate, accountID: accountID
              ) else { return }
        pendingPosts.append(post)
        if pendingPosts.count > Self.maximumQueueCount {
            pendingPosts.removeFirst(pendingPosts.count - Self.maximumQueueCount)
        }
        persistQueue()
        errorMessage = nil
        resume()
    }

    /// Replays durable queued posts on relaunch or activation without auth prompts.
    func resume() {
        guard configuration != nil, isConnected, isAutoPostEnabled,
              !isProcessing, storedSession != nil, !pendingPosts.isEmpty, activeTask == nil else { return }
        isProcessing = true
        activeTask = Task { [weak self] in
            await self?.processQueue()
        }
    }

    private func clearLocalState() {
        storedSession = nil
        tokenStore.clear()
        pendingPosts.removeAll()
        persistQueue()
        inFlightIDs.removeAll()
        persistInFlight()
        isConnected = false
        isAutoPostEnabled = false
        defaults.removeObject(forKey: Self.autoPostEnabledKey)
        errorMessage = nil
    }

    private func revokeAndClear(_ message: String) {
        activeTask?.cancel()
        activeTask = nil
        isProcessing = false
        clearLocalState()
        errorMessage = message
    }

    private enum ActivityPostOutcome {
        case success
        case unauthorized
        case ambiguous
        case rejected(Int)
        case retryLater
    }

    private func processQueue() async {
        defer {
            isProcessing = false
            activeTask = nil
        }
        while let post = pendingPosts.first {
            guard let session = storedSession, isConnected, isAutoPostEnabled,
                  post.accountID == session.accountID else { return }

            if inFlightIDs.contains(post.sessionID) {
                // A prior run was interrupted after issuing the request; the
                // outcome is unknown, so do not risk a duplicate post.
                removePending(post)
                errorMessage = "Posting \"\(post.name)\" to Strava was uncertain and was not retried to avoid duplicates."
                return
            }

            do {
                let accessToken = try await validAccessToken(for: session)
                guard let current = storedSession, current.accountID == session.accountID,
                      isConnected, isAutoPostEnabled else { return }

                reserve(post)
                let outcome = await sendActivity(post, accessToken: accessToken)
                guard let now = storedSession, now.accountID == session.accountID,
                      isConnected, isAutoPostEnabled else { return }

                switch outcome {
                case .success:
                    removePending(post)
                    errorMessage = nil
                case .unauthorized:
                    clearReserve(post)
                    revokeAndClear("Strava authorization was revoked. Reconnect to post new workouts.")
                    return
                case .ambiguous:
                    removePending(post)
                    errorMessage = "Posting \"\(post.name)\" to Strava was uncertain and was not retried to avoid duplicates."
                    return
                case .rejected(let status):
                    removePending(post)
                    errorMessage = "Strava rejected \"\(post.name)\" (\(status))."
                case .retryLater:
                    clearReserve(post)
                    errorMessage = "Could not post \"\(post.name)\" to Strava. It will retry when the app becomes active."
                    return
                }
            } catch StravaPostingError.invalidGrant {
                guard storedSession?.accountID == session.accountID else { return }
                clearReserve(post)
                revokeAndClear("Strava authorization was revoked. Reconnect to post new workouts.")
                return
            } catch {
                guard storedSession?.accountID == session.accountID, isConnected else { return }
                clearReserve(post)
                errorMessage = "Could not post \"\(post.name)\" to Strava. It will retry when the app becomes active."
                return
            }
        }
    }

    private func validAccessToken(for session: StravaStoredSession) async throws -> String {
        guard let configuration else { throw StravaPostingError.invalidResponse }
        let tokens = session.tokens
        if !tokens.expiresSoon {
            return tokens.accessToken
        }
        let refreshed = try await requestTokens(
            url: configuration.tokenURL,
            body: ["grant_type": "refresh_token", "refresh_token": tokens.refreshToken]
        )
        guard storedSession?.accountID == session.accountID else {
            throw StravaPostingError.invalidResponse
        }
        let updated = StravaStoredSession(
            accountID: session.accountID,
            tokens: StravaTokens(
                accessToken: refreshed.accessToken,
                refreshToken: refreshed.refreshToken.isEmpty ? tokens.refreshToken : refreshed.refreshToken,
                expiresAt: refreshed.expiresAt
            )
        )
        guard tokenStore.save(updated) else {
            // Refreshed tokens may already be rotated server-side; force reconnect.
            throw StravaPostingError.invalidGrant
        }
        storedSession = updated
        return updated.tokens.accessToken
    }

    private func sendActivity(
        _ post: StravaPendingPost,
        accessToken: String
    ) async -> ActivityPostOutcome {
        let body = Self.formBody([
            ("name", post.name),
            ("sport_type", "Workout"),
            ("start_date_local", post.startDateLocal),
            ("elapsed_time", String(post.elapsedTime))
        ])
        var request = URLRequest(url: StravaConfiguration.activitiesURL)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        do {
            let (_, response) = try await transport.data(for: request)
            if response.statusCode == 401 { return .unauthorized }
            if (200..<300).contains(response.statusCode) { return .success }
            if response.statusCode == 429 { return .retryLater }
            // 5xx (including 502/504 proxy responses) can arrive after backend
            // commit; treat as ambiguous to avoid duplicate activities.
            if (500..<600).contains(response.statusCode) { return .ambiguous }
            if (400..<500).contains(response.statusCode) { return .rejected(response.statusCode) }
            return .ambiguous
        } catch {
            return classifyTransportError(error)
        }
    }

    private func classifyTransportError(_ error: Error) -> ActivityPostOutcome {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .dataNotAllowed, .cannotFindHost,
                 .cannotConnectToHost, .dnsLookupFailed, .internationalRoamingOff,
                 .secureConnectionFailed, .serverCertificateUntrusted,
                 .serverCertificateHasBadDate, .serverCertificateNotYetValid,
                 .serverCertificateHasUnknownRoot, .clientCertificateRejected,
                 .clientCertificateRequired:
                return .retryLater
            default:
                return .ambiguous
            }
        }
        if error is CancellationError { return .ambiguous }
        if let posting = error as? StravaPostingError {
            switch posting {
            case .insecureURL:
                return .retryLater
            default:
                return .ambiguous
            }
        }
        return .ambiguous
    }

    private func requestTokens(
        url: URL,
        body: [String: String]
    ) async throws -> StravaTokens {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await transport.data(for: request)
        if [400, 401].contains(response.statusCode) { throw StravaPostingError.invalidGrant }
        guard (200..<300).contains(response.statusCode) else {
            throw StravaPostingError.server(status: response.statusCode)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let tokens = try? decoder.decode(StravaTokens.self, from: data) else {
            throw StravaPostingError.invalidResponse
        }
        return tokens
    }

    private func performBestEffortDeauthorize(accessToken: String) {
        var request = URLRequest(url: StravaConfiguration.deauthorizeURL)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let transport = self.transport
        Task {
            _ = try? await transport.data(for: request)
        }
    }

    // MARK: - Durable queue and in-flight reservation

    private func reserve(_ post: StravaPendingPost) {
        guard !inFlightIDs.contains(post.sessionID) else { return }
        inFlightIDs.append(post.sessionID)
        if inFlightIDs.count > Self.maximumInFlightCount {
            inFlightIDs.removeFirst(inFlightIDs.count - Self.maximumInFlightCount)
        }
        persistInFlight()
    }

    private func clearReserve(_ post: StravaPendingPost) {
        inFlightIDs.removeAll { $0 == post.sessionID }
        persistInFlight()
    }

    private func removePending(_ post: StravaPendingPost) {
        pendingPosts.removeAll { $0.sessionID == post.sessionID }
        persistQueue()
    }

    private func persistQueue() {
        pendingCount = pendingPosts.count
        guard let data = try? JSONEncoder().encode(pendingPosts) else { return }
        defaults.set(data, forKey: Self.queueKey)
    }

    private func persistInFlight() {
        guard let data = try? JSONEncoder().encode(inFlightIDs) else { return }
        defaults.set(data, forKey: Self.inFlightKey)
    }

    private static func loadQueue(from defaults: UserDefaults) -> [StravaPendingPost] {
        guard let data = defaults.data(forKey: queueKey) else { return [] }
        return (try? JSONDecoder().decode([StravaPendingPost].self, from: data)) ?? []
    }

    private static func loadInFlight(from defaults: UserDefaults) -> [UUID] {
        guard let data = defaults.data(forKey: inFlightKey) else { return [] }
        return (try? JSONDecoder().decode([UUID].self, from: data)) ?? []
    }

    // MARK: - Form encoding

    /// Percent-encodes a form field, ensuring a literal `+` becomes `%2B`.
    static func formEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        return encoded.replacingOccurrences(of: "%20", with: "+")
    }

    static func formBody(_ items: [(String, String)]) -> Data {
        let text = items
            .map { "\(formEncode($0.0))=\(formEncode($0.1))" }
            .joined(separator: "&")
        return Data(text.utf8)
    }
}