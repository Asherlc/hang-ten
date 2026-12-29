import XCTest
@testable import HangTen

final class WorkoutSessionStoreTests: XCTestCase {
    private let asynchronousTimeout: TimeInterval = 30
    private var suite: String!
    private var directory: URL!

    override func setUp() {
        super.setUp()
        suite = "WorkoutSessionStoreTests-\(UUID().uuidString)"
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WorkoutSessionStoreTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testAbsentOrMalformedHistoryLoadsAsEmpty() {
        let defaults = UserDefaults(suiteName: suite)!
        let emptyStore = WorkoutSessionStore(defaults: defaults, directory: directory)
        emptyStore.flush()
        XCTAssertEqual(emptyStore.sessions, [])

        defaults.set(Data("not JSON".utf8), forKey: WorkoutSessionStore.legacyKey)
        let malformedStore = WorkoutSessionStore(defaults: defaults, directory: directory)
        malformedStore.flush()
        XCTAssertEqual(malformedStore.sessions, [])
    }

    func testStoreDoesNotDecodeFormerSessionHistoryKey() throws {
        let defaults = UserDefaults(suiteName: suite)!
        let formerRecord = session(
            id: "00000000-0000-0000-0000-000000000001",
            recordedAt: 20
        )
        defaults.set(
            try JSONEncoder().encode([formerRecord]),
            forKey: WorkoutSessionStore.legacyKey
        )

        let store = WorkoutSessionStore(defaults: defaults, directory: directory)
        store.flush()

        XCTAssertEqual(store.sessions, [])
        XCTAssertNil(defaults.object(forKey: WorkoutSessionStore.legacyKey))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testInitializationReturnsBeforeHistoryReadCompletes() throws {
        let defaults = UserDefaults(suiteName: suite)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileManager = BlockingHistoryFileManager()
        let initializationReturned = DispatchSemaphore(value: 0)
        let storeFinishedInitializing = DispatchSemaphore(value: 0)

        DispatchQueue.global().async {
            let store = WorkoutSessionStore(
                defaults: defaults,
                directory: self.directory,
                fileManager: fileManager
            )
            initializationReturned.signal()
            _ = store
            storeFinishedInitializing.signal()
        }

        XCTAssertEqual(
            initializationReturned.wait(timeout: .now() + asynchronousTimeout),
            .success,
            "Store initialization should not wait for the full history read"
        )
        XCTAssertEqual(
            fileManager.historyReadStarted.wait(timeout: .now() + asynchronousTimeout),
            .success
        )

        fileManager.allowHistoryRead.signal()
        XCTAssertEqual(
            storeFinishedInitializing.wait(timeout: .now() + asynchronousTimeout),
            .success
        )
    }

    func testFormerSessionFilesAreRemovedWithoutDecoding() throws {
        let defaults = UserDefaults(suiteName: suite)!
        let formerRecord = session(id: "00000000-0000-0000-0000-000000000001", recordedAt: 20)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let formerFile = directory.appendingPathComponent("session-\(formerRecord.id.uuidString).json")
        try JSONEncoder().encode(formerRecord).write(to: formerFile)

        let store = WorkoutSessionStore(defaults: defaults, directory: directory)
        store.flush()

        XCTAssertEqual(store.sessions, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: formerFile.path))
    }

    func testStaleSessionDeletionFailureDoesNotPreventLoadingCurrentSessions() throws {
        let defaults = UserDefaults(suiteName: suite)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let current = session(id: "00000000-0000-0000-0000-000000000001", recordedAt: 10)
        try JSONEncoder().encode(current).write(to: currentSessionFileURL(for: current))
        try Data().write(to: directory.appendingPathComponent("session-obsolete.json"))
        let fileManager = StaleDeletionFailingFileManager()

        let store = WorkoutSessionStore(
            defaults: defaults,
            directory: directory,
            fileManager: fileManager
        )
        store.flush()

        XCTAssertEqual(store.sessions, [current])
        XCTAssertNil(store.persistenceError)
        XCTAssertTrue(fileManager.didAttemptStaleDeletion)
    }

    func testAppendDoesNotOverwriteUnreadSessionWithSameIDAndKeepsReadError() throws {
        let defaults = UserDefaults(suiteName: suite)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let unread = session(id: "00000000-0000-0000-0000-000000000009", recordedAt: 1)
        let file = currentSessionFileURL(for: unread)
        let original = Data("unread original bytes".utf8)
        try original.write(to: file)

        let store = WorkoutSessionStore(defaults: defaults, directory: directory)
        store.flush()
        XCTAssertNotNil(store.persistenceError)
        let write = expectation(description: "blocked unread overwrite")
        store.append(session(id: unread.id.uuidString, recordedAt: 2)) { result in
            if case .success = result {
                XCTFail("Unread same-ID write must fail")
                write.fulfill()
            } else {
                write.fulfill()
            }
        }
        store.flush()
        wait(for: [write], timeout: asynchronousTimeout)

        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertNotNil(store.persistenceError)

        let validAppend = expectation(description: "new ID append succeeds after protected collision")
        let newIDSession = session(id: "00000000-0000-0000-0000-000000000010", recordedAt: 3)
        store.append(newIDSession) { result in
            if case .failure = result {
                XCTFail("A distinct new ID should persist")
                validAppend.fulfill()
            } else {
                validAppend.fulfill()
            }
        }
        wait(for: [validAppend], timeout: asynchronousTimeout)
        XCTAssertTrue(FileManager.default.fileExists(atPath: currentSessionFileURL(for: newIDSession).path))
        XCTAssertNotNil(store.persistenceError)
    }

    func testNewAppendDuringPartialReadSucceedsAndKeepsReadWarning() throws {
        let defaults = UserDefaults(suiteName: suite)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let unread = session(id: "00000000-0000-0000-0000-000000000011", recordedAt: 1)
        try Data("unread".utf8).write(to: currentSessionFileURL(for: unread))
        let fileManager = BlockingHistoryFileManager()
        let store = WorkoutSessionStore(defaults: defaults, directory: directory, fileManager: fileManager)
        XCTAssertEqual(fileManager.historyReadStarted.wait(timeout: .now() + asynchronousTimeout), .success)
        let added = session(id: "00000000-0000-0000-0000-000000000012", recordedAt: 2)
        let write = expectation(description: "new append succeeds")
        store.append(added) { result in
            if case .failure = result {
                XCTFail("New unique append should persist")
                write.fulfill()
            } else {
                write.fulfill()
            }
        }
        fileManager.allowHistoryRead.signal()
        wait(for: [write], timeout: asynchronousTimeout)
        store.flush()

        XCTAssertTrue(FileManager.default.fileExists(atPath: currentSessionFileURL(for: added).path))
        XCTAssertNotNil(store.persistenceError)
    }

    func testAppendAfterPartialReadPrunesOnlyVerifiedOldestRecord() throws {
        let defaults = UserDefaults(suiteName: suite)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let malformed = session(id: "00000000-0000-0000-0000-000000000099", recordedAt: 0)
        let malformedData = Data("not JSON".utf8)
        try malformedData.write(to: currentSessionFileURL(for: malformed))
        let readable = (1...20).map {
            session(id: String(format: "00000000-0000-0000-0000-%012d", $0), recordedAt: TimeInterval($0))
        }
        for record in readable {
            try JSONEncoder().encode(record).write(to: currentSessionFileURL(for: record))
        }

        let store = WorkoutSessionStore(defaults: defaults, directory: directory)
        store.flush()
        XCTAssertEqual(store.sessions, readable.sorted(by: { $0.recordedAt > $1.recordedAt }))
        XCTAssertNotNil(store.persistenceError)

        let newest = session(id: "00000000-0000-0000-0000-000000000021", recordedAt: 21)
        let append = expectation(description: "append newest during partial read")
        store.append(newest) { result in
            if case .failure = result {
                XCTFail("New unique append should persist during partial read")
            }
            append.fulfill()
        }
        wait(for: [append], timeout: asynchronousTimeout)
        store.flush()

        XCTAssertFalse(FileManager.default.fileExists(atPath: currentSessionFileURL(for: readable[0]).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: currentSessionFileURL(for: newest).path))
        for record in readable.dropFirst() {
            XCTAssertTrue(FileManager.default.fileExists(atPath: currentSessionFileURL(for: record).path))
        }
        XCTAssertEqual(try Data(contentsOf: currentSessionFileURL(for: malformed)), malformedData)
        XCTAssertNotNil(store.persistenceError)

        let reloaded = WorkoutSessionStore(defaults: defaults, directory: directory)
        reloaded.flush()
        let expected = ([newest] + Array(readable.dropFirst())).sorted(by: { $0.recordedAt > $1.recordedAt })
        XCTAssertEqual(reloaded.sessions, expected)
        XCTAssertEqual(try Data(contentsOf: currentSessionFileURL(for: malformed)), malformedData)
        XCTAssertNotNil(reloaded.persistenceError)
    }

    func testExplicitRemoveDeletesReadableRecordDuringPartialRead() throws {
        let defaults = UserDefaults(suiteName: suite)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let readable = session(id: "00000000-0000-0000-0000-000000000031", recordedAt: 2)
        let corrupt = session(id: "00000000-0000-0000-0000-000000000032", recordedAt: 1)
        try JSONEncoder().encode(readable).write(to: currentSessionFileURL(for: readable))
        try Data("bad record".utf8).write(to: currentSessionFileURL(for: corrupt))
        let store = WorkoutSessionStore(defaults: defaults, directory: directory)
        store.flush()
        XCTAssertEqual(store.sessions, [readable])

        store.remove(readable)
        store.flush()

        XCTAssertFalse(FileManager.default.fileExists(atPath: currentSessionFileURL(for: readable).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: currentSessionFileURL(for: corrupt).path))
        XCTAssertNotNil(store.persistenceError)
        let reloaded = WorkoutSessionStore(defaults: defaults, directory: directory)
        reloaded.flush()
        XCTAssertTrue(reloaded.sessions.isEmpty)
        XCTAssertNotNil(reloaded.persistenceError)
    }

    func testDirectoryListingFailureProtectsExistingFileButWritesNewID() throws {
        let defaults = UserDefaults(suiteName: suite)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let prior = session(id: "00000000-0000-0000-0000-000000000021", recordedAt: 1)
        let original = Data("unknown file bytes".utf8)
        try original.write(to: currentSessionFileURL(for: prior))
        let store = WorkoutSessionStore(defaults: defaults, directory: directory, fileManager: ListingFailureFileManager())
        store.flush()
        let collision = expectation(description: "unknown destination collision is rejected")
        store.append(prior) { result in
            if case .success = result {
                XCTFail("Unknown existing destination must not be overwritten")
                collision.fulfill()
            } else {
                collision.fulfill()
            }
        }
        wait(for: [collision], timeout: asynchronousTimeout)
        XCTAssertEqual(try Data(contentsOf: currentSessionFileURL(for: prior)), original)
        let added = session(id: "00000000-0000-0000-0000-000000000022", recordedAt: 2)
        store.append(added)
        store.flush()

        XCTAssertEqual(try Data(contentsOf: currentSessionFileURL(for: prior)), original)
        XCTAssertTrue(FileManager.default.fileExists(atPath: currentSessionFileURL(for: added).path))
        XCTAssertNotNil(store.persistenceError)

        let protected = expectation(description: "failed append never authorizes deletion")
        store.remove(prior) { result in
            if case .success = result { XCTFail("Cannot delete an unknown file") }
            protected.fulfill()
        }
        wait(for: [protected], timeout: asynchronousTimeout)
        let removed = expectation(description: "newly written session can be deleted")
        store.remove(added) { result in
            if case .failure(let error) = result { XCTFail("Delete failed: \(error)") }
            removed.fulfill()
        }
        wait(for: [removed], timeout: asynchronousTimeout)

        let reloaded = WorkoutSessionStore(defaults: defaults, directory: directory)
        reloaded.flush()
        XCTAssertTrue(reloaded.sessions.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: currentSessionFileURL(for: added).path))
        XCTAssertEqual(try Data(contentsOf: currentSessionFileURL(for: prior)), original)
    }

    func testSuccessfulRetryOfCreatedIDAfterListingFailure() throws {
        let defaults = UserDefaults(suiteName: suite)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileManager = ListingFailureFileManager()
        let store = WorkoutSessionStore(defaults: defaults, directory: directory, fileManager: fileManager)
        store.flush()
        XCTAssertNotNil(store.persistenceError)

        let first = session(id: "00000000-0000-0000-0000-000000000060", recordedAt: 1)
        let firstWrite = expectation(description: "first append creates the file")
        store.append(first) { result in
            if case .failure = result { XCTFail("Created append must persist") }
            firstWrite.fulfill()
        }
        wait(for: [firstWrite], timeout: asynchronousTimeout)
        XCTAssertTrue(FileManager.default.fileExists(atPath: currentSessionFileURL(for: first).path))

        let second = session(id: first.id.uuidString, recordedAt: 2)
        let retryWrite = expectation(description: "retry of created ID succeeds")
        store.append(second) { result in
            if case .failure = result { XCTFail("Retry of a created ID must succeed") }
            retryWrite.fulfill()
        }
        wait(for: [retryWrite], timeout: asynchronousTimeout)

        XCTAssertEqual(try sessionFiles().count, 1)
        XCTAssertEqual(
            try JSONDecoder().decode(WorkoutSessionRecord.self, from: Data(contentsOf: currentSessionFileURL(for: first))),
            second
        )
    }

    func testDirectoryAttributeFailureDoesNotTreatInaccessibleStoreAsEmpty() throws {
        let defaults = UserDefaults(suiteName: suite)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let prior = session(id: "00000000-0000-0000-0000-000000000041", recordedAt: 1)
        try JSONEncoder().encode(prior).write(to: currentSessionFileURL(for: prior))
        let store = WorkoutSessionStore(defaults: defaults, directory: directory, fileManager: InaccessibleDirectoryFileManager(path: directory.path))
        store.flush()
        let added = session(id: "00000000-0000-0000-0000-000000000042", recordedAt: 2)
        store.append(added)
        store.flush()

        XCTAssertTrue(FileManager.default.fileExists(atPath: currentSessionFileURL(for: prior).path))
        XCTAssertNotNil(store.persistenceError)
    }

    func testFormerMigrationMarkerIsRemoved() throws {
        let defaults = UserDefaults(suiteName: suite)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let marker = directory.appendingPathComponent("legacy-migration-complete")
        try Data().write(to: marker)

        let store = WorkoutSessionStore(defaults: defaults, directory: directory)
        store.flush()

        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    func testCurrentV2FileLoadsWithoutConsultingFormerBlob() throws {
        let defaults = UserDefaults(suiteName: suite)!
        let former = session(id: "00000000-0000-0000-0000-000000000001", recordedAt: 20)
        let current = session(id: "00000000-0000-0000-0000-000000000003", recordedAt: 30)
        defaults.set(try JSONEncoder().encode([former]), forKey: WorkoutSessionStore.legacyKey)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(current).write(to: currentSessionFileURL(for: current))

        let store = WorkoutSessionStore(defaults: defaults, directory: directory)
        store.flush()

        XCTAssertEqual(store.sessions, [current])
        XCTAssertNil(defaults.data(forKey: WorkoutSessionStore.legacyKey))
    }

    func testCurrentV2FilesUseStableNewestFirstOrdering() throws {
        let defaults = UserDefaults(suiteName: suite)!
        let older = session(id: "00000000-0000-0000-0000-000000000002", recordedAt: 10)
        let newer = session(id: "00000000-0000-0000-0000-000000000001", recordedAt: 20)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(older).write(to: currentSessionFileURL(for: older))
        try JSONEncoder().encode(newer).write(to: currentSessionFileURL(for: newer))

        let store = WorkoutSessionStore(defaults: defaults, directory: directory)
        store.flush()

        XCTAssertEqual(store.sessions, [newer, older])
    }

    func testAppendWritesOneRoundTrippableFilePerSession() throws {
        let defaults = UserDefaults(suiteName: suite)!
        let record = session(id: "00000000-0000-0000-0000-000000000001", recordedAt: 20)
        let store = WorkoutSessionStore(defaults: defaults, directory: directory)

        store.append(record)
        store.flush()

        let files = try sessionFiles()
        XCTAssertEqual(files.map(\.lastPathComponent), ["session-v2-\(record.id.uuidString).json"])
        XCTAssertEqual(try JSONDecoder().decode(WorkoutSessionRecord.self, from: Data(contentsOf: files[0])), record)
        let reloadedStore = WorkoutSessionStore(defaults: defaults, directory: directory)
        reloadedStore.flush()
        XCTAssertEqual(reloadedStore.sessions, [record])
    }

    func testAppendCompletesSuccessfullyAfterWriting() {
        dispatchPrecondition(condition: .onQueue(.main))
        let expectation = expectation(description: "append completion")
        let store = WorkoutSessionStore(defaults: UserDefaults(suiteName: suite)!, directory: directory)
        var isAcceptingCompletion = true
        defer { isAcceptingCompletion = false }

        store.append(session(id: "00000000-0000-0000-0000-000000000001", recordedAt: 20)) { result in
            guard isAcceptingCompletion else { return }
            defer { expectation.fulfill() }

            if case .failure(let error) = result {
                XCTFail("Expected append to succeed, got \(error)")
            }
        }

        wait(for: [expectation], timeout: asynchronousTimeout)
    }

    func testAppendCompletionRunsOnMainQueueAndCanFlush() {
        dispatchPrecondition(condition: .onQueue(.main))
        let completion = expectation(description: "append completion flushes")
        let store = WorkoutSessionStore(defaults: UserDefaults(suiteName: suite)!, directory: directory)
        var isAcceptingCompletion = true
        defer { isAcceptingCompletion = false }

        store.append(session(id: "00000000-0000-0000-0000-000000000001", recordedAt: 20)) { result in
            guard isAcceptingCompletion else { return }
            defer { completion.fulfill() }
            XCTAssertTrue(Thread.isMainThread)
            store.flush()

            switch result {
            case .success:
                break
            case .failure(let error):
                XCTFail("Expected append to succeed, got \(error)")
            }
        }

        wait(for: [completion], timeout: asynchronousTimeout)
    }

    func testRemoveCompletionRunsOnMainQueueAndCanFlush() {
        dispatchPrecondition(condition: .onQueue(.main))
        let completion = expectation(description: "remove completion flushes")
        let record = session(id: "00000000-0000-0000-0000-000000000001", recordedAt: 20)
        let store = WorkoutSessionStore(defaults: UserDefaults(suiteName: suite)!, directory: directory)
        var isAcceptingCompletion = true
        defer { isAcceptingCompletion = false }
        store.append(record)

        store.remove(record) { result in
            guard isAcceptingCompletion else { return }
            defer { completion.fulfill() }
            XCTAssertTrue(Thread.isMainThread)
            store.flush()

            switch result {
            case .success:
                break
            case .failure(let error):
                XCTFail("Expected remove to succeed, got \(error)")
            }
        }

        wait(for: [completion], timeout: asynchronousTimeout)
    }

    func testFlushCompletionRunsOnMainQueue() {
        dispatchPrecondition(condition: .onQueue(.main))
        let completion = expectation(description: "flush completion")
        let store = WorkoutSessionStore(defaults: UserDefaults(suiteName: suite)!, directory: directory)
        var isAcceptingCompletion = true
        defer { isAcceptingCompletion = false }

        DispatchQueue.global().async {
            store.flush { result in
                guard isAcceptingCompletion else { return }
                defer { completion.fulfill() }
                XCTAssertTrue(Thread.isMainThread)

                switch result {
                case .success:
                    break
                case .failure(let error):
                    XCTFail("Expected flush to succeed, got \(error)")
                }
            }
        }

        wait(for: [completion], timeout: asynchronousTimeout)
    }

    func testAsynchronousFlushDoesNotBlockCallerOnPendingWrite() {
        let defaults = UserDefaults(suiteName: suite)!
        let fileManager = BlockingWriteFileManager()
        let store = WorkoutSessionStore(
            defaults: defaults,
            directory: directory,
            fileManager: fileManager
        )
        store.append(session(id: "00000000-0000-0000-0000-000000000001", recordedAt: 20))

        XCTAssertEqual(
            fileManager.writeStarted.wait(timeout: .now() + asynchronousTimeout),
            .success
        )

        dispatchPrecondition(condition: .onQueue(.main))
        let flushReturned = DispatchSemaphore(value: 0)
        let completion = expectation(description: "flush completion")
        var isAcceptingCompletion = true
        defer { isAcceptingCompletion = false }
        DispatchQueue.global().async {
            store.flush { result in
                guard isAcceptingCompletion else { return }
                if case .failure(let error) = result {
                    XCTFail("Expected flush to succeed, got \(error)")
                }
                completion.fulfill()
            }
            flushReturned.signal()
        }

        XCTAssertEqual(
            flushReturned.wait(timeout: .now() + asynchronousTimeout),
            .success,
            "Asynchronous flush should return while the pending write remains blocked"
        )
        fileManager.allowWrite.signal()
        wait(for: [completion], timeout: asynchronousTimeout)
    }

    func testAppendUsesStableIDOrderingWhenRecordedDatesMatch() {
        let defaults = UserDefaults(suiteName: suite)!
        let laterID = session(id: "00000000-0000-0000-0000-000000000002", recordedAt: 10)
        let earlierID = session(id: "00000000-0000-0000-0000-000000000001", recordedAt: 10)

        let store = WorkoutSessionStore(defaults: defaults, directory: directory)
        store.append(laterID)
        store.append(earlierID)

        XCTAssertEqual(store.sessions, [earlierID, laterID])
    }

    func testAppendKeepsOnlyTwentyNewestSessions() throws {
        let defaults = UserDefaults(suiteName: suite)!
        let store = WorkoutSessionStore(defaults: defaults, directory: directory)
        for index in 0..<21 {
            store.append(session(id: String(format: "00000000-0000-0000-0000-%012d", index), recordedAt: TimeInterval(index)))
        }

        XCTAssertEqual(store.sessions.count, 20)
        XCTAssertEqual(store.sessions.first?.recordedAt, Date(timeIntervalSince1970: 20))
        XCTAssertEqual(store.sessions.last?.recordedAt, Date(timeIntervalSince1970: 1))
        store.flush()
        XCTAssertEqual(try sessionFiles().count, 20)
    }

    func testConcurrentAppendsExposeCoherentSnapshots() {
        let defaults = UserDefaults(suiteName: suite)!
        let store = WorkoutSessionStore(defaults: defaults, directory: directory)

        DispatchQueue.concurrentPerform(iterations: 40) { index in
            store.append(
                session(
                    id: String(format: "00000000-0000-0000-0000-%012d", index),
                    recordedAt: TimeInterval(index)
                )
            )
            _ = store.sessions
        }
        store.flush()

        XCTAssertEqual(store.sessions.count, 20)
        XCTAssertEqual(store.sessions.first?.recordedAt, Date(timeIntervalSince1970: 39))
        XCTAssertEqual(store.sessions.last?.recordedAt, Date(timeIntervalSince1970: 20))
        XCTAssertEqual(Set(store.sessions.map(\.id)).count, store.sessions.count)
    }

    func testAppendDoesNotPersistARecordTrimmedFromRetainedHistory() throws {
        let defaults = UserDefaults(suiteName: suite)!
        let store = WorkoutSessionStore(defaults: defaults, directory: directory)
        for index in 1...20 {
            store.append(session(id: String(format: "00000000-0000-0000-0000-%012d", index), recordedAt: TimeInterval(index)))
        }
        store.flush()

        let oldRecord = session(id: "00000000-0000-0000-0000-000000000000", recordedAt: 0)
        let trimmedAppend = expectation(description: "trimmed append fails")
        store.append(oldRecord) { result in
            if case .success = result {
                XCTFail("Append of a trimmed record must fail")
                trimmedAppend.fulfill()
            } else {
                trimmedAppend.fulfill()
            }
        }
        wait(for: [trimmedAppend], timeout: asynchronousTimeout)

        XCTAssertFalse(try sessionFiles().contains {
            $0.lastPathComponent == "session-v2-\(oldRecord.id.uuidString).json"
        })
        let reloadedStore = WorkoutSessionStore(defaults: defaults, directory: directory)
        reloadedStore.flush()
        XCTAssertFalse(reloadedStore.sessions.contains(oldRecord))
    }

    func testReappendedTrimmedIDIsNotRemovedByEarlierWrite() throws {
        let defaults = UserDefaults(suiteName: suite)!
        let reused = session(id: "00000000-0000-0000-0000-000000000000", recordedAt: 0)
        let store = WorkoutSessionStore(defaults: defaults, directory: directory)
        store.append(reused)
        store.flush()

        for index in 1...20 {
            store.append(session(
                id: String(format: "00000000-0000-0000-0000-%012d", index),
                recordedAt: TimeInterval(index)
            ))
        }
        let reappended = session(id: reused.id.uuidString, recordedAt: 21)
        store.append(reappended)
        store.flush()

        XCTAssertTrue(try sessionFiles().contains {
            $0.lastPathComponent == "session-v2-\(reappended.id.uuidString).json"
        })
        let reloadedStore = WorkoutSessionStore(defaults: defaults, directory: directory)
        reloadedStore.flush()
        XCTAssertEqual(reloadedStore.sessions.first, reappended)
    }

    func testAppendRecoveryRewritesAnEarlierFailedSession() throws {
        let defaults = UserDefaults(suiteName: suite)!
        let first = session(id: "00000000-0000-0000-0000-000000000001", recordedAt: 10)
        let second = session(id: "00000000-0000-0000-0000-000000000002", recordedAt: 20)
        try Data("not a directory".utf8).write(to: directory)
        let store = WorkoutSessionStore(defaults: defaults, directory: directory)

        store.flush()
        XCTAssertNotNil(store.persistenceError)
        store.append(first)
        store.flush()
        XCTAssertNotNil(store.persistenceError)

        try FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store.append(second)
        store.flush()

        XCTAssertNil(store.persistenceError)
        let reloadedStore = WorkoutSessionStore(defaults: defaults, directory: directory)
        reloadedStore.flush()
        XCTAssertEqual(reloadedStore.sessions, [second, first])
    }

    func testCorruptSessionFilePreservesReadableHistoryAndSurfacesLoadError() throws {
        let defaults = UserDefaults(suiteName: suite)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let valid = session(id: "00000000-0000-0000-0000-000000000001", recordedAt: 10)
        try JSONEncoder().encode(valid).write(
            to: currentSessionFileURL(for: valid)
        )
        try Data("not JSON".utf8).write(
            to: directory.appendingPathComponent("session-v2-00000000-0000-0000-0000-000000000002.json")
        )

        let store = WorkoutSessionStore(defaults: defaults, directory: directory)
        store.flush()

        XCTAssertEqual(store.sessions, [valid])
        XCTAssertNotNil(store.persistenceError)
    }

    func testRemoveDeletesSavedSessionAndPersistsTheChange() throws {
        let defaults = UserDefaults(suiteName: suite)!
        let first = session(id: "00000000-0000-0000-0000-000000000001", recordedAt: 10)
        let second = session(id: "00000000-0000-0000-0000-000000000002", recordedAt: 20)
        let store = WorkoutSessionStore(defaults: defaults, directory: directory)
        store.append(first)
        store.append(second)

        store.remove(first)
        store.flush()

        let reloadedStore = WorkoutSessionStore(defaults: defaults, directory: directory)
        reloadedStore.flush()
        XCTAssertEqual(reloadedStore.sessions, [second])
        XCTAssertEqual(try sessionFiles().map(\.lastPathComponent), ["session-v2-\(second.id.uuidString).json"])
    }

    func testReportsPersistenceErrorWhenStorageDirectoryCannotBeCreated() throws {
        let defaults = UserDefaults(suiteName: suite)!
        try Data("not a directory".utf8).write(to: directory)
        let store = WorkoutSessionStore(defaults: defaults, directory: directory)

        store.append(session(id: "00000000-0000-0000-0000-000000000001", recordedAt: 10))
        store.flush()

        XCTAssertEqual(store.sessions.count, 1)
        XCTAssertNotNil(store.persistenceError)
    }

    private func sessionFiles() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )
        .filter { $0.pathExtension == "json" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func currentSessionFileURL(for session: WorkoutSessionRecord) -> URL {
        directory.appendingPathComponent("session-v2-\(session.id.uuidString).json")
    }

    private func session(id: String, recordedAt: TimeInterval) -> WorkoutSessionRecord {
        WorkoutSessionRecord(
            id: UUID(uuidString: id)!,
            planID: "plan",
            planTitle: "Plan",
            recordedAt: Date(timeIntervalSince1970: recordedAt),
            startDate: Date(timeIntervalSince1970: 0),
            endDate: Date(timeIntervalSince1970: recordedAt),
            motherboardIdentifier: nil,
            batteryValue: nil,
            steps: []
        )
    }
}

private final class BlockingHistoryFileManager: FileManager {
    let historyReadStarted = DispatchSemaphore(value: 0)
    let allowHistoryRead = DispatchSemaphore(value: 0)

    override func contentsOfDirectory(
        at url: URL,
        includingPropertiesForKeys keys: [URLResourceKey]?,
        options mask: FileManager.DirectoryEnumerationOptions = []
    ) throws -> [URL] {
        historyReadStarted.signal()
        allowHistoryRead.wait()
        return try super.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: keys,
            options: mask
        )
    }
}

private final class ListingFailureFileManager: FileManager {
    override func contentsOfDirectory(
        at url: URL,
        includingPropertiesForKeys keys: [URLResourceKey]?,
        options mask: FileManager.DirectoryEnumerationOptions = []
    ) throws -> [URL] {
        throw CocoaError(.fileReadNoPermission)
    }
}

private final class InaccessibleDirectoryFileManager: FileManager {
    private let inaccessiblePath: String

    init(path: String) { inaccessiblePath = path; super.init() }

    override func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool {
        if path == inaccessiblePath { return false }
        return super.fileExists(atPath: path, isDirectory: isDirectory)
    }

    override func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
        if path == inaccessiblePath { throw CocoaError(.fileReadNoPermission) }
        return try super.attributesOfItem(atPath: path)
    }
}

private final class StaleDeletionFailingFileManager: FileManager {
    private(set) var didAttemptStaleDeletion = false

    override func removeItem(at URL: URL) throws {
        if URL.lastPathComponent == "session-obsolete.json" {
            didAttemptStaleDeletion = true
            throw CocoaError(.fileWriteNoPermission)
        }
        try super.removeItem(at: URL)
    }
}

private final class BlockingWriteFileManager: FileManager {
    let writeStarted = DispatchSemaphore(value: 0)
    let allowWrite = DispatchSemaphore(value: 0)

    override func createDirectory(
        at url: URL,
        withIntermediateDirectories createIntermediates: Bool,
        attributes: [FileAttributeKey: Any]? = nil
    ) throws {
        writeStarted.signal()
        allowWrite.wait()
        try super.createDirectory(
            at: url,
            withIntermediateDirectories: createIntermediates,
            attributes: attributes
        )
    }
}
