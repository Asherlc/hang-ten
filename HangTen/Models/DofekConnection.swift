import AuthenticationServices
import Combine
import CryptoKit
import Foundation
import Security
import SwiftUI

struct DofekConfiguration {
    let clientID: String
    let callbackHost: String
    let enabled: Bool

    init(clientID: String, callbackHost: String, enabled: Bool = true) {
        self.clientID = clientID
        self.callbackHost = callbackHost
        self.enabled = enabled
    }

    var callbackURL: URL? {
        guard enabled, !clientID.isEmpty, !clientID.contains("$("),
            !callbackHost.isEmpty, !callbackHost.contains("$(")
        else { return nil }
        guard let hostURL = URLComponents(string: "https://\(callbackHost)"),
            let host = hostURL.host,
            hostURL.user == nil, hostURL.password == nil, hostURL.port == nil,
            hostURL.path.isEmpty, hostURL.query == nil, hostURL.fragment == nil,
            host == callbackHost.lowercased()
        else { return nil }
        var callback = URLComponents()
        callback.scheme = "https"
        callback.host = host
        callback.path = "/oauth/dofek"
        return callback.url
    }
}

struct DofekActivity: Codable, Equatable, Identifiable {
    let id: UUID
    let name: String
    let sport: String
    let startedAt: String
    let durationSeconds: Int
    enum CodingKeys: String, CodingKey {
        case id = "external_id"
        case name
        case sport
        case startedAt = "started_at"
        case durationSeconds = "duration_seconds"
    }
    init(id: UUID, name: String, startedAt: String, durationSeconds: Int) {
        self.id = id
        self.name = name
        sport = "hangboard"
        self.startedAt = startedAt
        self.durationSeconds = durationSeconds
    }
}

struct DofekStoredActivity: Codable, Equatable {
    let id: UUID
    let payload: Data
    let attempts: Int
    let retryDate: Date?
    var retryIsRateLimited: Bool? = nil
}

struct DofekSaveSnapshot: Equatable {
    let grantID: String
    let activity: DofekActivity
}

private enum DofekRequestError: Error {
    case oauth(String)
    case transient(TimeInterval?)
    case rateLimited(TimeInterval?)
    case credentialWrite
}

struct DofekTokens: Codable, Equatable {
    let access: String
    let refresh: String
    let expires: Date
}

@MainActor
struct DofekAuthorizationAttempt: Equatable {
    let state: String
    let verifier: String
    private(set) var consumed = false

    mutating func consume(callbackURL: URL, callback: URL) -> String? {
        guard !consumed else { return nil }
        consumed = true
        return DofekConnection.authorizationCode(from: callbackURL, callback: callback, state: state)
    }
}

protocol DofekTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

private struct URLSessionDofekTransport: DofekTransport {
    let session: URLSession
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, response)
    }
}

@MainActor
protocol DofekCredentialStore {
    func read(_ id: String) -> Data?
    func write(_ data: Data, id: String) throws
    func delete(_ id: String)
}

struct KeychainDofekCredentialStore: DofekCredentialStore {
    func read(_ id: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "HangTen.Dofek",
            kSecAttrAccount as String: id,
            kSecReturnData as String: true,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    func write(_ data: Data, id: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "HangTen.Dofek",
            kSecAttrAccount as String: id,
        ]
        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            for (key, value) in update {
                insert[key] = value
            }
            guard SecItemAdd(insert as CFDictionary, nil) == errSecSuccess else {
                throw CocoaError(.fileWriteUnknown)
            }
        } else if status != errSecSuccess {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    func delete(_ id: String) {
        SecItemDelete(
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "HangTen.Dofek",
                kSecAttrAccount as String: id,
            ] as CFDictionary)
    }
}

@MainActor
final class DofekConnection: ObservableObject {
    @Published private(set) var connected = false
    @Published private(set) var pendingCount = 0
    @Published private(set) var status = "Not connected"
    @Published private(set) var requiresReconnect = false
    @Published private(set) var lastSkippedUploadError: String?
    @Published private(set) var pendingRetryDate: Date?
    private let configuration: DofekConfiguration
    private let defaults: UserDefaults
    private let transport: any DofekTransport
    private let credentials: any DofekCredentialStore
    private let redirectDelegate = DofekRedirectDelegate()
    private var authorizationAttempt: DofekAuthorizationAttempt?
    private var grantID: String?
    private var draining = false
    private var clearSkippedErrorOnSuccess = false
    private var generation = 0
    private var retryTask: Task<Void, Never>?
    private var queueKey: String { "HangTen.dofek.pending.v1.\(grantID ?? "disconnected")" }
    private let grantKey = "HangTen.dofek.grant.v1"
    private let consentKey = "HangTen.dofek.consent-date.v1"
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(
        configuration: DofekConfiguration,
        defaults: UserDefaults = .standard,
        transport: (any DofekTransport)? = nil,
        credentials: (any DofekCredentialStore)? = nil
    ) {
        self.configuration = configuration
        self.defaults = defaults
        self.credentials = credentials ?? KeychainDofekCredentialStore()
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.httpCookieStorage = nil
        sessionConfiguration.urlCache = nil
        sessionConfiguration.httpShouldSetCookies = false
        let session = URLSession(
            configuration: sessionConfiguration, delegate: redirectDelegate, delegateQueue: nil)
        self.transport = transport ?? URLSessionDofekTransport(session: session)
        grantID = defaults.string(forKey: grantKey)
        connected = available && loadTokens() != nil
        pendingCount = connected ? queue.count : 0
        pendingRetryDate = connected ? queue.first?.retryDate : nil
        if connected { status = "Connected · \(pendingCount) pending" }
        if connected { Task { drain() } }
    }

    var available: Bool { configuration.callbackURL != nil }
    var connectedAt: Date? { defaults.object(forKey: consentKey) as? Date }
    var retryBlockedByRateLimit: Bool {
        guard let item = queue.first, item.retryIsRateLimited == true,
            let retryDate = item.retryDate
        else { return false }
        return retryDate > Date()
    }
    private var queue: [DofekStoredActivity] {
        guard available, connected else { return [] }
        guard let data = defaults.data(forKey: queueKey) else { return [] }
        return (try? decoder.decode([DofekStoredActivity].self, from: data)) ?? []
    }
    private func loadTokens() -> DofekTokens? {
        guard available, let grantID, let data = credentials.read(grantID),
            let value = try? decoder.decode(DofekTokens.self, from: data)
        else { return nil }
        return value
    }
    func beginConnect(using webAuthenticationSession: WebAuthenticationSession) async {
        guard authorizationAttempt == nil else { return }
        guard let callback = configuration.callbackURL, let callbackHost = callback.host else {
            status = "Dofek setup is unavailable"
            return
        }
        guard let (attempt, url) = startAuthorization() else {
            status = "Dofek setup is unavailable"
            return
        }
        let attemptGeneration = generation
        do {
            let callbackURL = try await webAuthenticationSession.authenticate(
                using: url,
                callback: .https(host: callbackHost, path: callback.path),
                additionalHeaderFields: [:]
            )
            guard generation == attemptGeneration else { return }
            completeAuthorization(callbackURL, error: nil, attempt: attempt)
        } catch {
            guard generation == attemptGeneration else { return }
            completeAuthorization(nil, error: error, attempt: attempt)
        }
    }

    func startAuthorization() -> (attempt: DofekAuthorizationAttempt, url: URL)? {
        guard authorizationAttempt == nil, let callback = configuration.callbackURL else { return nil }
        generation += 1
        let attempt = DofekAuthorizationAttempt(state: randomToken(), verifier: randomToken())
        guard let url = authorizationURL(callback: callback, state: attempt.state, verifier: attempt.verifier)
        else { return nil }
        authorizationAttempt = attempt
        return (attempt, url)
    }
    func authorizationURL(callback: URL, state: String, verifier: String) -> URL? {
        var c = URLComponents(string: "https://dofek.fit/authorize")
        c?.queryItems = [
            URLQueryItem(name: "client_id", value: configuration.clientID),
            URLQueryItem(name: "redirect_uri", value: callback.absoluteString),
            URLQueryItem(name: "resource", value: "https://dofek.fit/api/v1"),
            URLQueryItem(name: "state", value: state), URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "activity:write offline_access"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: Self.challenge(verifier)),
        ]
        return c?.url
    }
    func completeAuthorization(_ url: URL?, error: Error?, attempt: DofekAuthorizationAttempt) {
        guard authorizationAttempt == attempt else { return }
        defer {
            authorizationAttempt = nil
        }
        guard error == nil, let url, let callback = configuration.callbackURL,
            var currentAttempt = authorizationAttempt,
            let code = currentAttempt.consume(callbackURL: url, callback: callback)
        else {
            status =
                error == nil
                ? "Connection declined or invalid response"
                : "Dofek sign-in was canceled or could not be completed"
            return
        }
        authorizationAttempt = currentAttempt
        let attemptGeneration = generation
        Task { await exchange(code: code, verifier: attempt.verifier, generation: attemptGeneration) }
    }
    static func authorizationCode(from url: URL, callback: URL, state: String) -> String? {
        guard url.scheme == "https", url.host?.lowercased() == callback.host?.lowercased(),
            url.port == nil, url.path == callback.path,
            url.user == nil, url.password == nil, url.fragment == nil,
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            Set(components.queryItems?.map(\.name) ?? []).count == (components.queryItems?.count ?? 0),
            components.queryItems?.filter({ $0.name == "state" }).count == 1,
            components.queryItems?.filter({ $0.name == "iss" }).count == 1,
            components.queryItems?.filter({ $0.name == "code" }).count == 1,
            components.queryItems?.contains(where: { $0.name == "error" }) == false,
            components.queryItems?.first(where: { $0.name == "state" })?.value == state,
            components.queryItems?.first(where: { $0.name == "iss" })?.value == "https://dofek.fit/",
            let code = components.queryItems?.first(where: { $0.name == "code" })?.value,
            !code.isEmpty
        else {
            return nil
        }
        return code
    }
    private func exchange(code: String, verifier: String, generation attemptGeneration: Int) async {
        guard let callback = configuration.callbackURL else { return }
        var request = URLRequest(url: URL(string: "https://dofek.fit/token")!)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form([
            "grant_type": "authorization_code", "client_id": configuration.clientID,
            "redirect_uri": callback.absoluteString, "resource": "https://dofek.fit/api/v1", "code": code,
            "code_verifier": verifier,
        ])
        do {
            let (data, http) = try await transport.send(request)
            guard generation == attemptGeneration else { return }
            guard (200...299).contains(http.statusCode) else {
                let code = (try? decoder.decode(OAuthError.self, from: data).error) ?? ""
                status =
                    code == "invalid_client"
                    ? "Dofek app setup error. Check the registered client ID."
                    : "Could not connect to Dofek"
                return
            }
            let tokenResponse = try decoder.decode(TokenResponse.self, from: data)
            let id = UUID().uuidString
            let token = DofekTokens(
                access: tokenResponse.accessToken, refresh: tokenResponse.refreshToken,
                expires: Date().addingTimeInterval(TimeInterval(tokenResponse.expiresIn)))
            try credentials.write(encoder.encode(token), id: id)
            guard generation == attemptGeneration else {
                credentials.delete(id)
                return
            }
            if let oldGrantID = grantID {
                defaults.removeObject(forKey: "HangTen.dofek.pending.v1.\(oldGrantID)")
                credentials.delete(oldGrantID)
            }
            grantID = id
            defaults.set(id, forKey: grantKey)
            defaults.set(Date(), forKey: consentKey)
            connected = true
            requiresReconnect = false
            lastSkippedUploadError = nil
            clearSkippedErrorOnSuccess = false
            status = "Connected"
            drain()
        } catch {
            guard generation == attemptGeneration else { return }
            status = "Could not connect to Dofek"
        }
    }
    private struct TokenResponse: Decodable {
        let accessToken: String
        let refreshToken: String
        let expiresIn: Int

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case refreshToken = "refresh_token"
            case expiresIn = "expires_in"
        }
    }

    private struct OAuthError: Decodable { let error: String }
    func disconnect() {
        generation += 1
        retryTask?.cancel()
        authorizationAttempt = nil
        draining = false
        if let id = grantID {
            if let tokens = loadTokens() {
                Task { await revoke(tokens.refresh) }
            }
            credentials.delete(id)
        }
        defaults.removeObject(forKey: queueKey)
        grantID = nil
        defaults.removeObject(forKey: grantKey)
        defaults.removeObject(forKey: consentKey)
        pendingCount = 0
        pendingRetryDate = nil
        connected = false
        requiresReconnect = false
        lastSkippedUploadError = nil
        clearSkippedErrorOnSuccess = false
        status = "Not connected"
    }
    func recordSaved(_ activity: DofekActivity) {
        guard available, connected, let payload = try? encoder.encode(activity) else { return }
        var items = queue
        guard !items.contains(where: { $0.id == activity.id }) else { return }
        if items.isEmpty {
            clearSkippedErrorOnSuccess = lastSkippedUploadError != nil
            if !clearSkippedErrorOnSuccess {
                status = "Connected · 0 pending"
            }
        }
        items.append(DofekStoredActivity(id: activity.id, payload: payload, attempts: 0, retryDate: nil))
        persist(items)
        drain()
    }

    func captureForSave(
        id: UUID,
        title: String,
        startDate: Date,
        endDate: Date,
        startUTCOffsetSeconds: Int?
    ) -> DofekSaveSnapshot? {
        guard available, connected, let grantID,
            let connectedAt,
            startDate >= connectedAt
        else { return nil }
        let elapsed = endDate.timeIntervalSince(startDate)
        guard elapsed.isFinite, elapsed > 0 else { return nil }
        let boundedElapsed = min(elapsed.rounded(.down), Double(Int32.max))
        let seconds = Int(max(1, boundedElapsed))
        let offset = startUTCOffsetSeconds ?? TimeZone.current.secondsFromGMT(for: startDate)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: offset)
        return DofekSaveSnapshot(
            grantID: grantID,
            activity: DofekActivity(
                id: id,
                name: String(title.prefix(256)),
                startedAt: formatter.string(from: startDate),
                durationSeconds: seconds
            )
        )
    }

    func recordSaved(_ snapshot: DofekSaveSnapshot) {
        guard connected, grantID == snapshot.grantID else { return }
        recordSaved(snapshot.activity)
    }
    func resumeUploads() { drain() }

    func retry() {
        startDrain(allowTransientRetry: true)
    }
    private func persist(_ items: [DofekStoredActivity]) {
        defaults.set(try? encoder.encode(items), forKey: queueKey)
        pendingCount = items.count
        pendingRetryDate = items.first?.retryDate
    }
    private func drain() { startDrain(allowTransientRetry: false) }

    private func startDrain(allowTransientRetry: Bool) {
        guard available, connected, !draining, let item = queue.first else { return }
        if let retryDate = item.retryDate, retryDate > Date(),
            !(allowTransientRetry && item.retryIsRateLimited != true)
        {
            scheduleDrain(at: retryDate)
            return
        }
        retryTask?.cancel()
        draining = true
        let run = generation
        Task { await uploadHead(item, generation: run) }
    }
    private func uploadHead(_ item: DofekStoredActivity, generation run: Int) async {
        guard run == generation else { return }
        guard connected, let id = grantID, var tokens = loadTokens() else {
            draining = false
            return
        }
        if tokens.expires <= Date().addingTimeInterval(60) {
            do {
                tokens = try await refresh(tokens, generation: run)
                guard run == generation, id == grantID else { return }
            } catch let error as DofekRequestError {
                guard run == generation else { return }
                if case .transient(let delay) = error {
                    scheduleRetry(item, after: delay ?? backoff(item.attempts), generation: run)
                    return
                }
                if case .rateLimited(let delay) = error {
                    scheduleRetry(
                        item, after: delay ?? backoff(item.attempts), rateLimited: true, generation: run)
                    return
                }
                if case .credentialWrite = error {
                    stopAfterCredentialRotationFailure()
                    return
                }
                handleOAuthFailure(error)
                if case .oauth("invalid_grant") = error { return }
                draining = false
                return
            } catch {
                guard run == generation else { return }
                scheduleTransientRetry(item, generation: run)
                return
            }
        }
        guard run == generation else { return }
        guard id == grantID, connected else {
            draining = false
            return
        }
        do {
            var response = try await send(item.payload, accessToken: tokens.access)
            guard run == generation else { return }
            guard id == grantID, connected else {
                draining = false
                return
            }
            if response.1.statusCode == 401 {
                tokens = try await refresh(tokens, generation: run)
                guard run == generation else { return }
                guard id == grantID, connected else {
                    draining = false
                    return
                }
                response = try await send(item.payload, accessToken: tokens.access)
                guard run == generation else { return }
                guard id == grantID, connected else {
                    draining = false
                    return
                }
            }
            handleUploadResponse(response, item: item, generation: run)
        } catch let error as DofekRequestError {
            guard run == generation else { return }
            if case .transient(let delay) = error {
                scheduleRetry(item, after: delay ?? backoff(item.attempts), generation: run)
                return
            }
            if case .rateLimited(let delay) = error {
                scheduleRetry(
                    item, after: delay ?? backoff(item.attempts), rateLimited: true, generation: run)
                return
            }
            if case .credentialWrite = error {
                stopAfterCredentialRotationFailure()
                return
            }
            handleOAuthFailure(error)
            if case .oauth("invalid_grant") = error { return }
            draining = false
        } catch {
            guard run == generation else { return }
            scheduleTransientRetry(item, generation: run)
        }
    }
    private func send(_ payload: Data, accessToken: String) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: URL(string: "https://dofek.fit/api/v1/activities")!)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = payload
        let (data, response) = try await transport.send(request)
        return (data, response)
    }
    private func refresh(_ current: DofekTokens, generation run: Int) async throws -> DofekTokens {
        var request = URLRequest(url: URL(string: "https://dofek.fit/token")!)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form([
            "grant_type": "refresh_token",
            "client_id": configuration.clientID,
            "resource": "https://dofek.fit/api/v1",
            "refresh_token": current.refresh,
        ])
        let (data, response) = try await transport.send(request)
        guard run == generation else { throw CancellationError() }
        guard let id = grantID, connected else { throw CancellationError() }
        guard (200...299).contains(response.statusCode) else {
            if response.statusCode == 429 {
                throw DofekRequestError.rateLimited(retryAfter(response))
            }
            if (500...599).contains(response.statusCode) {
                if response.statusCode == 503, let delay = retryAfter(response) {
                    throw DofekRequestError.rateLimited(delay)
                }
                throw DofekRequestError.transient(nil)
            }
            let error = (try? decoder.decode(OAuthError.self, from: data).error) ?? "request_failed"
            throw DofekRequestError.oauth(error)
        }
        let decoded = try decoder.decode(TokenResponse.self, from: data)
        let rotated = DofekTokens(
            access: decoded.accessToken,
            refresh: decoded.refreshToken,
            expires: Date().addingTimeInterval(TimeInterval(decoded.expiresIn))
        )
        guard run == generation, id == grantID, connected else { throw CancellationError() }
        do {
            try credentials.write(encoder.encode(rotated), id: id)
        } catch {
            guard run == generation else { throw CancellationError() }
            throw DofekRequestError.credentialWrite
        }
        return rotated
    }
    private func handleUploadResponse(
        _ response: (Data, HTTPURLResponse),
        item: DofekStoredActivity,
        generation run: Int
    ) {
        guard run == generation else { return }
        let http = response.1
        switch http.statusCode {
        case 200, 201:
            persist(Array(queue.dropFirst()))
            if clearSkippedErrorOnSuccess {
                lastSkippedUploadError = nil
                clearSkippedErrorOnSuccess = false
            }
            if queue.isEmpty, let lastSkippedUploadError {
                status = lastSkippedUploadError
            } else {
                status = "Connected · \(pendingCount) pending"
            }
            draining = false
            drain()
        case 429:
            scheduleRetry(
                item, after: retryAfter(http) ?? backoff(item.attempts), rateLimited: true, generation: run)
        case 500...599:
            if http.statusCode == 503, let delay = retryAfter(http) {
                scheduleRetry(item, after: delay, rateLimited: true, generation: run)
            } else {
                scheduleTransientRetry(item, generation: run)
            }
        case 401:
            disconnect()
            requiresReconnect = true
            status = "Dofek rejected the refreshed credentials. Reconnect to Dofek."
        default:
            persist(Array(queue.dropFirst()))
            clearSkippedErrorOnSuccess = false
            lastSkippedUploadError =
                "A workout could not be uploaded (HTTP \(http.statusCode)); removed from retry queue."
            status = lastSkippedUploadError ?? "A workout could not be uploaded."
            draining = false
            drain()
        }
    }
    private func handleOAuthFailure(_ error: DofekRequestError) {
        guard case .oauth(let code) = error else { return }
        switch code {
        case "invalid_grant":
            disconnect()
            requiresReconnect = true
            status = "Dofek authorization expired. Pending uploads were cleared. Your workouts are still saved in Hang Ten. Reconnect to send new workouts."
        case "invalid_client":
            draining = false
            status = "Dofek app setup error. Check the registered client ID."
        default:
            status = "Dofek refresh failed. Tap Retry to try again."
        }
    }
    private func retryAfter(_ response: HTTPURLResponse) -> TimeInterval? {
        guard let value = response.value(forHTTPHeaderField: "Retry-After") else { return nil }
        if let seconds = Double(value), seconds.isFinite { return max(1, min(seconds, 31_536_000)) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss z"
        return formatter.date(from: value).map { max(1, min($0.timeIntervalSinceNow, 31_536_000)) }
    }
    private func backoff(_ attempts: Int) -> TimeInterval { min(3600, pow(2, Double(min(attempts, 11))) * 5) }
    private func scheduleTransientRetry(_ item: DofekStoredActivity, generation run: Int) {
        scheduleRetry(item, after: backoff(item.attempts), generation: run)
    }
    private func scheduleRetry(
        _ item: DofekStoredActivity,
        after delay: TimeInterval,
        rateLimited: Bool = false,
        generation run: Int
    ) {
        guard run == generation else { return }
        guard let index = queue.firstIndex(where: { $0.id == item.id }) else {
            draining = false
            return
        }
        var items = queue
        let finiteDelay = delay.isFinite ? max(1, min(delay, 31_536_000)) : backoff(item.attempts)
        items[index] = DofekStoredActivity(
            id: item.id,
            payload: item.payload,
            attempts: item.attempts + 1,
            retryDate: Date().addingTimeInterval(finiteDelay),
            retryIsRateLimited: rateLimited
        )
        persist(items)
        status = "Upload paused · retry scheduled"
        draining = false
        guard let retryDate = items[index].retryDate else { return }
        scheduleDrain(at: retryDate)
    }
    private func stopAfterCredentialRotationFailure() {
        disconnect()
        requiresReconnect = true
        status = "Could not securely store rotated Dofek credentials. Reconnect to Dofek."
    }
    private func scheduleDrain(at date: Date) {
        retryTask?.cancel()
        let run = generation
        let delay = max(1, date.timeIntervalSinceNow)
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.generation == run else { return }
            self.drain()
        }
    }
    private func revoke(_ refreshToken: String) async {
        var request = URLRequest(url: URL(string: "https://dofek.fit/revoke")!)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form([
            "client_id": configuration.clientID, "token": refreshToken, "token_type_hint": "refresh_token",
        ])
        _ = try? await transport.send(request)
    }
    private func form(_ values: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return values.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            return "\(k)=\(v)"
        }.joined(separator: "&").data(using: .utf8)!
    }
    private func randomToken() -> String {
        Data((0..<32).map { _ in UInt8.random(in: 0...255) }).base64EncodedString().replacingOccurrences(
            of: "+", with: "-"
        ).replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func challenge(_ value: String) -> String {
        Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

private final class DofekRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
