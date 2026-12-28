import Foundation

protocol WorkoutSessionStoring: AnyObject {
    var sessions: [WorkoutSessionRecord] { get }
    var persistenceError: String? { get }
    /// Loads the persisted snapshot without blocking the caller.
    /// Completion handlers are delivered asynchronously on the main queue.
    func load(completion: @escaping (Result<Void, Error>) -> Void)
    /// Completion handlers are delivered asynchronously on the main queue.
    func append(_ session: WorkoutSessionRecord, completion: @escaping (Result<Void, Error>) -> Void)
    func remove(_ session: WorkoutSessionRecord, completion: @escaping (Result<Void, Error>) -> Void)
    /// Waits for all queued persistence work to finish.
    func flush()
    /// Queues a completion after all currently queued persistence work finishes.
    /// This method never waits for the persistence queue on the caller's thread.
    func flush(completion: @escaping (Result<Void, Error>) -> Void)
}

extension WorkoutSessionStoring {
    func load(completion: @escaping (Result<Void, Error>) -> Void) {
        DispatchQueue.main.async {
            completion(.success(()))
        }
    }

    func append(_ session: WorkoutSessionRecord) {
        append(session) { _ in }
    }

    func remove(_ session: WorkoutSessionRecord) {
        remove(session) { _ in }
    }

}

final class WorkoutSessionStore: WorkoutSessionStoring {
    static let legacyKey = "workout.sessionHistory"

    private static let maximumSessionCount = 20
    private static let sessionFilePrefix = "session-v2-"

    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let directory: URL
    private let legacyDirectory: URL?
    private let fileManager: FileManager
    private let persistenceQueue = DispatchQueue(
        label: "com.hangten.workout-session-store",
        qos: .utility
    )
    private let persistenceQueueIdentity = DispatchSpecificKey<UInt8>()
    private let sessionsLock = NSLock()
    private let persistenceErrorLock = NSLock()
    private var persistenceErrorStorage: String?
    private var sessionsStorage: [WorkoutSessionRecord] = []
    private var didFinishLoading = false
    private var pendingMutations: [SessionMutation] = []
    private var loadResult: Result<Void, Error>?
    private var mustPreserveUnreadFiles = false
    private var unreadSessionIDs = Set<UUID>()
    // After an incomplete directory read, only files we decoded or created
    // are safe to delete. An optimistic in-memory append can still fail.
    private var knownSessionIDs: Set<UUID>?

    private var loadCompletions: [(Result<Void, Error>) -> Void] = []

    var sessions: [WorkoutSessionRecord] {
        sessionsLock.lock()
        defer { sessionsLock.unlock() }
        return sessionsStorage
    }

    var persistenceError: String? {
        persistenceErrorLock.lock()
        defer { persistenceErrorLock.unlock() }
        return persistenceErrorStorage
    }

    init(
        defaults: UserDefaults = .standard,
        directory: URL? = nil,
        fileManager: FileManager = .default
    ) {
        self.fileManager = fileManager
        encoder = JSONEncoder()
        decoder = JSONDecoder()
        self.directory = directory ?? Self.defaultDirectory(using: fileManager)
        legacyDirectory = directory == nil ? Self.legacyDirectory(using: fileManager) : nil
        defaults.removeObject(forKey: Self.legacyKey)
        persistenceQueue.setSpecific(key: persistenceQueueIdentity, value: 1)

        persistenceQueue.async { [self] in
            loadPersistedState()
        }
    }

    func load(completion: @escaping (Result<Void, Error>) -> Void) {
        sessionsLock.lock()
        if let loadResult {
            sessionsLock.unlock()
            deliverLoadResult(loadResult, to: completion)
        } else {
            loadCompletions.append(completion)
            sessionsLock.unlock()
        }
    }

    func append(_ session: WorkoutSessionRecord, completion: @escaping (Result<Void, Error>) -> Void) {
        let previousSessions: [WorkoutSessionRecord]
        let updatedSessions: [WorkoutSessionRecord]
        sessionsLock.lock()
        previousSessions = sessionsStorage
        sessionsStorage = Self.appending(session, to: sessionsStorage)
        updatedSessions = sessionsStorage
        if !didFinishLoading {
            pendingMutations.append(.append(session))
        }
        sessionsLock.unlock()

        let retainedIDs = Set(updatedSessions.map(\.id))
        var removedIDs = Set(previousSessions.map(\.id)).subtracting(retainedIDs)
        if !retainedIDs.contains(session.id) {
            removedIDs.insert(session.id)
        }
        enqueueWrite(
            removing: removedIDs,
            requestedSessionID: session.id,
            completion: completion
        )
    }

    func remove(_ session: WorkoutSessionRecord, completion: @escaping (Result<Void, Error>) -> Void) {
        sessionsLock.lock()
        sessionsStorage = Self.removing(session.id, from: sessionsStorage)
        if !didFinishLoading {
            pendingMutations.append(.remove(session.id))
        }
        sessionsLock.unlock()

        enqueueWrite(
            removing: [session.id],
            requestedSessionID: nil,
            completion: completion
        )
    }

    func flush(completion: @escaping (Result<Void, Error>) -> Void) {
        persistenceQueue.async { [self] in
            let result = currentPersistenceResult()
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }

    func flush() {
        guard DispatchQueue.getSpecific(key: persistenceQueueIdentity) == nil else { return }
        persistenceQueue.sync {}
    }

    private static func defaultDirectory(using fileManager: FileManager) -> URL {
        let applicationSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return applicationSupport
            .appendingPathComponent("Hang Ten", isDirectory: true)
            .appendingPathComponent("Workout Sessions v2", isDirectory: true)
    }

    private static func legacyDirectory(using fileManager: FileManager) -> URL {
        let applicationSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return applicationSupport
            .appendingPathComponent("Hang Ten", isDirectory: true)
            .appendingPathComponent("Workout Sessions", isDirectory: true)
    }

    private static func load(
        from directory: URL,
        decoder: JSONDecoder,
        fileManager: FileManager
    ) -> (sessions: [WorkoutSessionRecord], errorDescription: String?, unreadIDs: Set<UUID>, unknownContents: Bool) {
        let isDirectory: Bool
        do {
            let attributes = try fileManager.attributesOfItem(atPath: directory.path)
            isDirectory = (attributes[.type] as? FileAttributeType) == .typeDirectory
        } catch {
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain &&
                (nsError.code == NSFileNoSuchFileError || nsError.code == NSFileReadNoSuchFileError) {
                return ([], nil, [], false)
            }
            return ([], "Could not inspect workout session storage: \(error.localizedDescription)", [], true)
        }
        guard isDirectory else {
            return ([], "Workout session storage is not a directory.", [], false)
        }

        do {
            let files = try fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil
            )
            var storedSessions: [WorkoutSessionRecord] = []
            var loadError: String?
            var unreadIDs = Set<UUID>()
            var unknownContents = false
            for file in files where file.pathExtension == "json" {
                guard isCurrentSessionFile(file) else {
                    try? fileManager.removeItem(at: file)
                    continue
                }
                do {
                    let data = try Data(contentsOf: file)
                    storedSessions.append(try decoder.decode(WorkoutSessionRecord.self, from: data))
                } catch {
                    if let id = sessionID(from: file) {
                        unreadIDs.insert(id)
                    } else {
                        unknownContents = true
                    }
                    loadError = loadError ?? "Could not load \(file.lastPathComponent): \(error.localizedDescription)"
                }
            }
            return (Array(storedSessions.sorted(by: isOrderedNewestFirst).prefix(maximumSessionCount)), loadError, unreadIDs, unknownContents)
        } catch {
            return ([], "Could not load workout sessions: \(error.localizedDescription)", [], true)
        }
    }

    private static func appending(
        _ session: WorkoutSessionRecord,
        to sessions: [WorkoutSessionRecord]
    ) -> [WorkoutSessionRecord] {
        var updatedSessions = sessions
        updatedSessions.removeAll { $0.id == session.id }
        updatedSessions.append(session)
        updatedSessions.sort(by: isOrderedNewestFirst)
        return Array(updatedSessions.prefix(maximumSessionCount))
    }

    private static func removing(
        _ id: UUID,
        from sessions: [WorkoutSessionRecord]
    ) -> [WorkoutSessionRecord] {
        sessions.filter { $0.id != id }
    }

    private static func isOrderedNewestFirst(_ lhs: WorkoutSessionRecord, _ rhs: WorkoutSessionRecord) -> Bool {
        if lhs.recordedAt != rhs.recordedAt {
            return lhs.recordedAt > rhs.recordedAt
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private func enqueueWrite(
        removing idsToRemove: Set<UUID>,
        requestedSessionID: UUID?,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        persistenceQueue.async { [self] in
            let result = write(removing: idsToRemove, requestedSessionID: requestedSessionID)
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }

    private func write(removing idsToRemove: Set<UUID>, requestedSessionID: UUID?) -> Result<Void, Error> {
        do {
            if let requestedSessionID, unreadSessionIDs.contains(requestedSessionID), let persistenceError {
                return .failure(PersistenceFailure(message: persistenceError))
            }
            let sessionsToWrite = sessions
            let retainedIDs = Set(sessionsToWrite.map(\.id))
            if let requestedSessionID, !retainedIDs.contains(requestedSessionID) {
                return .failure(PersistenceFailure(message: "Requested workout session is not retained."))
            }
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            for session in sessionsToWrite {
                if unreadSessionIDs.contains(session.id) {
                    if session.id == requestedSessionID, let persistenceError {
                        return .failure(PersistenceFailure(message: persistenceError))
                    }
                    continue
                }
                let data = try encoder.encode(session)
                let isVerifiedDestination = knownSessionIDs?.contains(session.id) ?? true
                do {
                    try data.write(to: fileURL(for: session.id),
                                   options: isVerifiedDestination ? .atomic : .withoutOverwriting)
                    knownSessionIDs?.insert(session.id)
                } catch {
                    let nsError = error as NSError
                    if !isVerifiedDestination && session.id != requestedSessionID &&
                        nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileWriteFileExistsError {
                        continue
                    }
                    throw error
                }
            }
            let candidates = requestedSessionID == nil
                ? idsToRemove
                : (knownSessionIDs ?? []).subtracting(unreadSessionIDs)
            for id in candidates.subtracting(retainedIDs) {
                let url = fileURL(for: id)
                do {
                    _ = try fileManager.attributesOfItem(atPath: url.path)
                } catch {
                    if Self.isMissingFile(error) { continue }
                    throw error
                }
                guard !unreadSessionIDs.contains(id), knownSessionIDs?.contains(id) ?? true else {
                    throw PersistenceFailure(message: "Could not safely delete an unread workout session.")
                }
                try fileManager.removeItem(at: url)
                knownSessionIDs?.remove(id)
            }
            guard !mustPreserveUnreadFiles else {
                return .success(())
            }
            try removeUnretainedSessionFiles(except: retainedIDs)
            setPersistenceError(nil)
            return .success(())
        } catch {
            if persistenceError == nil {
                setPersistenceError("Could not save workout sessions: \(error.localizedDescription)")
            }
            return .failure(error)
        }
    }

    private func removeUnretainedSessionFiles(except retainedIDs: Set<UUID>) throws {
        let files = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for file in files where Self.isCurrentSessionFile(file) {
            let filename = file.deletingPathExtension().lastPathComponent
            guard let id = UUID(
                uuidString: String(filename.dropFirst(Self.sessionFilePrefix.count))
            ),
                  !retainedIDs.contains(id) else { continue }
            try fileManager.removeItem(at: file)
        }
    }

    private func fileURL(for id: UUID) -> URL {
        directory.appendingPathComponent("\(Self.sessionFilePrefix)\(id.uuidString).json")
    }

    private static func isCurrentSessionFile(_ file: URL) -> Bool {
        file.pathExtension == "json"
            && file.deletingPathExtension().lastPathComponent.hasPrefix(sessionFilePrefix)
    }

    private static func sessionID(from file: URL) -> UUID? {
        let name = file.deletingPathExtension().lastPathComponent
        guard name.hasPrefix(sessionFilePrefix) else { return nil }
        return UUID(uuidString: String(name.dropFirst(sessionFilePrefix.count)))
    }

    private static func isMissingFile(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == NSCocoaErrorDomain &&
            (nsError.code == NSFileNoSuchFileError || nsError.code == NSFileReadNoSuchFileError)
    }

    private func loadPersistedState() {
        let cleanupError = removeLegacyPersistence()
        let loaded = Self.load(from: directory, decoder: decoder, fileManager: fileManager)
        mustPreserveUnreadFiles = loaded.unknownContents || !loaded.unreadIDs.isEmpty
        unreadSessionIDs = loaded.unreadIDs
        knownSessionIDs = mustPreserveUnreadFiles ? Set(loaded.sessions.map(\.id)) : nil
        setPersistenceError(cleanupError ?? loaded.errorDescription)

        var mergedSessions = loaded.sessions

        sessionsLock.lock()
        for mutation in pendingMutations {
            switch mutation {
            case .append(let session):
                mergedSessions = Self.appending(session, to: mergedSessions)
            case .remove(let id):
                mergedSessions = Self.removing(id, from: mergedSessions)
            }
        }
        pendingMutations.removeAll()
        sessionsStorage = mergedSessions
        didFinishLoading = true
        sessionsLock.unlock()

        let loadResult: Result<Void, Error> = (cleanupError ?? loaded.errorDescription).map {
            .failure(PersistenceFailure(message: $0))
        } ?? .success(())
        finishLoading(loadResult)
    }

    private func removeLegacyPersistence() -> String? {
        do {
            if let legacyDirectory,
               fileManager.fileExists(atPath: legacyDirectory.path) {
                try fileManager.removeItem(at: legacyDirectory)
            }
            guard fileManager.fileExists(atPath: directory.path) else { return nil }
            let migrationMarker = directory.appendingPathComponent("legacy-migration-complete")
            if fileManager.fileExists(atPath: migrationMarker.path) {
                try fileManager.removeItem(at: migrationMarker)
            }
            return nil
        } catch {
            return "Could not remove former workout sessions: \(error.localizedDescription)"
        }
    }

    private func finishLoading(_ result: Result<Void, Error>) {
        sessionsLock.lock()
        loadResult = result
        let completions = loadCompletions
        loadCompletions.removeAll()
        sessionsLock.unlock()

        for completion in completions {
            deliverLoadResult(result, to: completion)
        }
    }

    private func deliverLoadResult(
        _ result: Result<Void, Error>,
        to completion: @escaping (Result<Void, Error>) -> Void
    ) {
        DispatchQueue.main.async {
            completion(result)
        }
    }

    private func currentPersistenceResult() -> Result<Void, Error> {
        if let persistenceError {
            return .failure(PersistenceFailure(message: persistenceError))
        }
        return .success(())
    }

    private func setPersistenceError(_ error: String?) {
        persistenceErrorLock.lock()
        persistenceErrorStorage = error
        persistenceErrorLock.unlock()
    }

    private struct PersistenceFailure: LocalizedError {
        let message: String

        var errorDescription: String? { message }
    }

    private enum SessionMutation {
        case append(WorkoutSessionRecord)
        case remove(UUID)
    }

}
