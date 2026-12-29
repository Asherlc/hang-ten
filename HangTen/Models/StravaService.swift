import AuthenticationServices
import Combine
import Foundation
import Security
import UIKit

// MARK: - Public build settings and OAuth

/// Public OAuth client configuration supplied through Info.plist build settings.
/// STRAVA_CLIENT_ID is public; the client secret lives only in the token broker.
struct StravaConfiguration: Equatable {
    static let scope = "activity:write"
    static let callbackScheme = "hangten"
    static let callbackPath = "/strava/callback"

    let clientID: String
    let tokenHost: String

    init?(clientID: String, tokenHost: String) {
        let trimmedID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedHost = tokenHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let validHostCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-."))
        guard let id = Int(trimmedID), id > 0, trimmedID.allSatisfy(\.isNumber),
              trimmedHost.contains("."),
              trimmedHost.unicodeScalars.allSatisfy({ validHostCharacters.contains($0) }),
              let brokerURL = URL(string: "https://\(trimmedHost)/token"),
              brokerURL.host == trimmedHost else {
            return nil
        }
        self.clientID = trimmedID
        self.tokenHost = trimmedHost
    }

    init?(bundle: Bundle) {
        guard let clientID = bundle.object(forInfoDictionaryKey: "STRAVA_CLIENT_ID") as? String,
              let tokenHost = bundle.object(forInfoDictionaryKey: "STRAVA_TOKEN_HOST") as? String else {
            return nil
        }
        self.init(clientID: clientID, tokenHost: tokenHost)
    }

    var callbackURL: URL {
        URL(string: "\(Self.callbackScheme)://\(tokenHost)\(Self.callbackPath)")!
    }

    var tokenBrokerURL: URL {
        URL(string: "https://\(tokenHost)/token")!
    }

    var tokenRevokeURL: URL {
        URL(string: "https://\(tokenHost)/revoke")!
    }

    func authorizeURL(state: String) -> URL {
        var components = URLComponents(string: "https://www.strava.com/oauth/mobile/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: callbackURL.absoluteString),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: Self.scope),
            URLQueryItem(name: "approval_prompt", value: "force"),
            URLQueryItem(name: "state", value: state),
        ]
        return components.url!
    }
}

enum StravaOAuthCallback {
    /// Verifies the exact custom-scheme callback, state, scope and denial errors
    /// before returning the authorization code.
    static func parse(_ url: URL, expectedState: String, expectedHost: String) throws -> String {
        guard url.scheme == StravaConfiguration.callbackScheme,
              url.user == nil, url.password == nil, url.port == nil, url.fragment == nil,
              url.host?.lowercased() == expectedHost.lowercased(),
              url.path == StravaConfiguration.callbackPath else {
            throw StravaError.invalidCallback
        }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let names = query.map(\.name)
        guard Set(names).count == names.count else { throw StravaError.invalidCallback }
        guard Set(names).isSubset(of: ["code", "state", "scope", "error"]) else {
            throw StravaError.invalidCallback
        }
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }

        guard !expectedState.isEmpty, value("state") == expectedState else {
            throw StravaError.invalidState
        }
        if let error = value("error") {
            throw error == "access_denied" ? StravaError.cancelled : StravaError.authorizationDenied
        }
        let scopes = value("scope")?.split { $0 == "," || $0 == " " || $0 == "+" }
        guard scopes?.contains(Substring(StravaConfiguration.scope)) == true else {
            throw StravaError.invalidScope
        }
        guard let code = value("code"), !code.isEmpty else {
            throw StravaError.invalidCallback
        }
        return code
    }
}

enum StravaError: LocalizedError, Equatable {
    case invalidCallback
    case invalidState
    case invalidScope
    case cancelled
    case authorizationDenied
    case authorizationUnavailable
    case unauthorized
    case rateLimited
    case invalidResponse
    case keychainFailed(OSStatus)

    var errorDescription: String? {
        switch self {
        case .invalidCallback: "Strava returned an unexpected callback URL."
        case .invalidState: "Strava returned an unrecognized sign-in state."
        case .invalidScope: "Allow activity uploads to connect Strava."
        case .cancelled: "Strava sign-in was cancelled."
        case .authorizationDenied: "Strava authorization was denied."
        case .authorizationUnavailable: "Strava sign-in could not open."
        case .unauthorized: "Strava access expired."
        case .rateLimited: "Strava rate limit reached."
        case .invalidResponse: "Strava returned an invalid response."
        case .keychainFailed: "Could not save Strava credentials on this device."
        }
    }
}

// MARK: - Tokens, credentials and pending uploads

struct StravaTokenSet: Codable, Equatable {
    let accessToken: String
    let refreshToken: String
    let expiresAt: TimeInterval

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresAt = "expires_at"
    }

}

/// Device-only Keychain credentials. `accountID` is a local generation marker:
/// pending uploads must match it, so a new Strava account can never inherit
/// sessions queued under a previous account.
struct StravaCredentials: Codable, Equatable {
    let tokens: StravaTokenSet
    let accountID: UUID
}

struct StravaWorkoutUpload: Codable, Equatable {
    let sessionID: UUID
    var uncertain = false
    let name: String
    let startDateLocal: String
    let elapsedTime: Int

    static func make(session: WorkoutSessionRecord, timeZone: TimeZone = .current) -> Self? {
        let duration = session.endDate.timeIntervalSince(session.startDate)
        guard duration > 0 else { return nil }
        let name = session.planTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        return Self(
            sessionID: session.id,
            name: name,
            startDateLocal: formattedLocalStart(for: session.startDate, timeZone: timeZone),
            elapsedTime: max(1, Int(duration.rounded(.up)))
        )
    }

    /// ISO8601 local date/time with the UTC offset in effect at the workout date.
    static func formattedLocalStart(for date: Date, timeZone: TimeZone = .current) -> String {
        date.ISO8601Format(.init(timeZoneSeparator: .colon, timeZone: timeZone))
    }

    var formBody: String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        func encode(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        }
        return [
            "name=\(encode(name))",
            "sport_type=Workout",
            "start_date_local=\(encode(startDateLocal))",
            "elapsed_time=\(elapsedTime)",
        ].joined(separator: "&")
    }

}

protocol StravaKeychainStoring {
    func read() -> StravaCredentials?
    func save(_ credentials: StravaCredentials) throws
    func delete()
}

/// `WhenUnlockedThisDeviceOnly` keeps tokens out of iCloud Keychain and backups.
final class StravaSystemKeychain: StravaKeychainStoring {
    private static let service = "com.hangten.training.strava"
    private static let account = "device-credentials"

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    func read() -> StravaCredentials? {
        var query = Self.baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(StravaCredentials.self, from: data)
    }

    func save(_ credentials: StravaCredentials) throws {
        let data = try JSONEncoder().encode(credentials)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemAdd(Self.baseQuery.merging(attributes) { _, new in new } as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let updateStatus = SecItemUpdate(Self.baseQuery as CFDictionary, attributes as CFDictionary)
            guard updateStatus == errSecSuccess else { throw StravaError.keychainFailed(updateStatus) }
        } else {
            guard status == errSecSuccess else { throw StravaError.keychainFailed(status) }
        }
    }

    func delete() {
        _ = SecItemDelete(Self.baseQuery as CFDictionary)
    }
}

struct StravaHTTPResult {
    let status: Int
    let data: Data
}

@MainActor
protocol StravaTransporting {
    func authorize(configuration: StravaConfiguration, state: String) async throws -> URL
    func send(_ request: URLRequest) async throws -> StravaHTTPResult
}

@MainActor
private final class StravaURLSessionTransport: NSObject, StravaTransporting, ASWebAuthenticationPresentationContextProviding {
    private let session = URLSession(configuration: .ephemeral)
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow } ?? UIWindow()
    }

    func authorize(configuration: StravaConfiguration, state: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let authentication = ASWebAuthenticationSession(
                url: configuration.authorizeURL(state: state),
                callbackURLScheme: StravaConfiguration.callbackScheme
            ) { url, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let url {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(throwing: StravaError.invalidCallback)
                }
            }
            authentication.presentationContextProvider = self
            if !authentication.start() {
                continuation.resume(throwing: StravaError.authorizationUnavailable)
            }
        }
    }

    func send(_ request: URLRequest) async throws -> StravaHTTPResult {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw StravaError.invalidResponse }
        return StravaHTTPResult(status: http.statusCode, data: data)
    }
}

// MARK: - Connection state and service

enum StravaConnectionState: Equatable {
    case notConnected
    case connecting
    case connected
    case error(String)
    case needsReconnect(String)

    var label: String {
        switch self {
        case .notConnected: "Not connected"
        case .connecting: "Connecting…"
        case .connected: "Connected"
        case .error: "Needs attention"
        case .needsReconnect: "Reconnect required"
        }
    }
}

@MainActor
final class StravaService: ObservableObject {
    // A connection ID binds the queue to both this installation and the Keychain
    // entry. Reinstalling, switching accounts or changing broker must not opt in.
    private struct Queue: Codable {
        let connectionID: UUID
        let clientID: String
        let host: String
        var pending: [StravaWorkoutUpload] = []
        var posted: [UUID] = []
    }

    private static let queueKey = "HangTen.strava.queue.v1"
    private let configuration: StravaConfiguration?
    private let transport: any StravaTransporting
    private let keychain: any StravaKeychainStoring
    private let defaults: UserDefaults
    private var credentials: StravaCredentials?
    @Published private var queue: Queue? {
        didSet {
            defaults.set(queue.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.queueKey)
        }
    }
    @Published private(set) var connectionState: StravaConnectionState = .notConnected
    @Published private(set) var isSyncing = false

    init(
        configuration: StravaConfiguration? = StravaConfiguration(bundle: .main),
        transport: (any StravaTransporting)? = nil,
        keychain: any StravaKeychainStoring = StravaSystemKeychain(),
        defaults: UserDefaults = .standard
    ) {
        self.configuration = configuration
        self.transport = transport ?? StravaURLSessionTransport()
        self.keychain = keychain
        self.defaults = defaults
        guard let configuration else { return }
        guard let data = defaults.data(forKey: Self.queueKey),
              let saved = try? JSONDecoder().decode(Queue.self, from: data),
              saved.host == configuration.tokenHost, saved.clientID == configuration.clientID else {
            keychain.delete()
            return
        }
        if let stored = keychain.read(), stored.accountID == saved.connectionID {
            credentials = stored
            queue = saved
            connectionState = .connected
        }
    }

    var isConfigured: Bool { configuration != nil }
    var connectionID: UUID? { queue?.connectionID }
    var isConnected: Bool { connectionID != nil }
    var hasPendingUploads: Bool { queue?.pending.isEmpty == false }
    var hasUncertainUpload: Bool { queue?.pending.contains(where: \.uncertain) == true }

    var statusMessage: String? {
        switch connectionState {
        case .notConnected: nil
        case .connecting: "Finish signing in to Strava."
        case .connected: isSyncing ? "Posting to Strava…" : nil
        case .error(let message), .needsReconnect(let message): message
        }
    }

    func connect() async {
        guard let configuration, !isConnected, connectionState != .connecting else { return }
        connectionState = .connecting
        do {
            let state = UUID().uuidString
            let callback = try await transport.authorize(configuration: configuration, state: state)
            let code = try StravaOAuthCallback.parse(callback, expectedState: state, expectedHost: configuration.tokenHost)
            let tokens = try await exchange(["code": code], configuration)
            let entry = StravaCredentials(tokens: tokens, accountID: UUID())
            try keychain.save(entry)
            credentials = entry
            queue = Queue(connectionID: entry.accountID, clientID: configuration.clientID, host: configuration.tokenHost)
            connectionState = .connected
        } catch ASWebAuthenticationSessionError.canceledLogin, StravaError.cancelled {
            connectionState = .notConnected
        } catch {
            connectionState = .error((error as? StravaError)?.localizedDescription ?? "Couldn’t connect to Strava. Try again.")
        }
    }

    func disconnect() async {
        guard let configuration, let previous = credentials else { return }
        clearConnection()
        connectionState = .notConnected
        _ = try? await transport.send(brokerRequest(configuration.tokenRevokeURL, ["refresh_token": previous.tokens.refreshToken]))
    }

    private func clearConnection() {
        credentials = nil
        queue = nil
        keychain.delete()
        isSyncing = false
    }

    func handleSavedSession(_ session: WorkoutSessionRecord, for connection: UUID) async {
        guard connectionID == connection, let upload = StravaWorkoutUpload.make(session: session),
              queue?.posted.contains(session.id) == false,
              queue?.pending.contains(where: { $0.sessionID == session.id }) == false else { return }
        queue?.pending.append(upload)
        await retryOnActivation()
    }

    func retryPendingUploads() async {
        guard !isSyncing else { return }
        queue?.pending = (queue?.pending ?? []).map { item in
            var ready = item
            ready.uncertain = false
            return ready
        }
        await retryOnActivation()
    }

    func discardPendingUploads() {
        guard isConnected, !isSyncing else { return }
        queue?.pending.removeAll()
        connectionState = .connected
    }

    func retryOnActivation() async {
        guard let configuration, let id = connectionID, !isSyncing, hasPendingUploads else { return }
        isSyncing = true
        defer { if connectionID == id { isSyncing = false } }

        while connectionID == id, let item = queue?.pending.first(where: { !$0.uncertain }) {
            do {
                guard var entry = credentials else { return }
                if entry.tokens.expiresAt <= Date().timeIntervalSince1970 + 60 {
                    let tokens = try await exchange(["refresh_token": entry.tokens.refreshToken], configuration)
                    guard connectionID == id else { return }
                    entry = StravaCredentials(tokens: tokens, accountID: id)
                    try keychain.save(entry)
                    credentials = entry
                }

                // A crash or lost response can leave a successful POST unconfirmed.
                // Only a definite rejection permits another automatic attempt.
                guard let index = queue?.pending.firstIndex(of: item) else { return }
                queue?.pending[index].uncertain = true
                let status = try await post(item, token: entry.tokens.accessToken)
                guard connectionID == id else { return }
                switch status {
                case 201:
                    queue?.pending.remove(at: index)
                    queue?.posted.append(item.sessionID)
                    if let count = queue?.posted.count, count > 100 { queue?.posted.removeFirst(count - 100) }
                    connectionState = .connected
                case 401, 403:
                    throw StravaError.unauthorized
                case 429:
                    queue?.pending[index].uncertain = false
                    throw StravaError.rateLimited
                case 400..<500 where status != 408:
                    queue?.pending.remove(at: index)
                    connectionState = .error("Strava rejected this workout. It’s still saved in Hang Ten.")
                default:
                    connectionState = .error("Strava didn’t confirm the upload.")
                }
            } catch {
                guard connectionID == id else { return }
                if case StravaError.unauthorized = error {
                    clearConnection()
                    connectionState = .needsReconnect("Strava access expired. Connect again to post future workouts.")
                } else if case StravaError.rateLimited = error {
                    connectionState = .error("Strava is busy. Open Hang Ten later to retry.")
                } else {
                    if let code = (error as? URLError)?.code,
                       [.notConnectedToInternet, .cannotFindHost, .cannotConnectToHost].contains(code),
                       let index = queue?.pending.firstIndex(where: { $0.sessionID == item.sessionID }) {
                        queue?.pending[index].uncertain = false
                    }
                    connectionState = .error(hasUncertainUpload ? "Strava didn’t confirm the upload." : "Couldn’t reach Strava. Open Hang Ten later to retry.")
                }
                return
            }
        }
    }

    private func post(_ item: StravaWorkoutUpload, token: String) async throws -> Int {
        var request = URLRequest(url: URL(string: "https://www.strava.com/api/v3/activities")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(item.formBody.utf8)
        return try await transport.send(request).status
    }

    private func brokerRequest(_ url: URL, _ body: [String: String]) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    private func exchange(_ body: [String: String], _ configuration: StravaConfiguration) async throws -> StravaTokenSet {
        let result = try await transport.send(brokerRequest(configuration.tokenBrokerURL, body))
        switch result.status {
        case 200:
            let tokens = try JSONDecoder().decode(StravaTokenSet.self, from: result.data)
            guard !tokens.refreshToken.isEmpty, !tokens.accessToken.isEmpty, tokens.expiresAt > 0 else {
                throw StravaError.invalidResponse
            }
            return tokens
        case 400, 401, 403: throw StravaError.unauthorized
        case 429: throw StravaError.rateLimited
        default: throw StravaError.invalidResponse
        }
    }
}
