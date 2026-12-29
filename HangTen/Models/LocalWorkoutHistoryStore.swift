import Foundation

protocol WorkoutHistoryPersistence: AnyObject {
    var loadIssue: String? { get }
    func load() -> [PendingWorkoutRecord]
    @discardableResult func replace(_ records: [PendingWorkoutRecord]) -> Bool
}

extension WorkoutHistoryPersistence {
    var loadIssue: String? { nil }
}

final class LocalWorkoutHistoryStore: WorkoutHistoryPersistence {
    static let defaultKey = "HangTen.pendingWorkoutHistory.v2"
    static let legacyKey = "HangTen.pendingWorkoutHistory.v1"

    private let defaults: UserDefaults
    private let key: String
    private var quarantineKey: String { "\(key).unread" }

    var loadIssue: String? {
        guard let unread = defaults.array(forKey: quarantineKey) as? [Data], !unread.isEmpty else { return nil }
        return "Some original pending workout history could not be read; a recovery copy was preserved."
    }

    init(
        defaults: UserDefaults = .standard,
        key: String = LocalWorkoutHistoryStore.defaultKey
    ) {
        self.defaults = defaults
        self.key = key
        defaults.removeObject(forKey: Self.legacyKey)
    }

    deinit {}

    func load() -> [PendingWorkoutRecord] {
        guard let data = defaults.data(forKey: key) else { return [] }
        do {
            return try JSONDecoder().decode([PendingWorkoutRecord].self, from: data)
        } catch {
            quarantine(data)
            let records = Self.salvage(data)
            if let recoveredData = try? JSONEncoder().encode(records) {
                defaults.set(recoveredData, forKey: key)
            }
            return records
        }
    }

    @discardableResult func replace(_ records: [PendingWorkoutRecord]) -> Bool {
        var recordsToWrite = records
        if let existing = defaults.data(forKey: key), (try? JSONDecoder().decode([PendingWorkoutRecord].self, from: existing)) == nil {
            quarantine(existing)
            recordsToWrite = Self.merging(Self.salvage(existing), records)
        }
        guard let data = try? JSONEncoder().encode(recordsToWrite) else { return false }
        defaults.set(data, forKey: key)
        return true
    }

    private func quarantine(_ data: Data) {
        var unread = defaults.array(forKey: quarantineKey) as? [Data] ?? []
        guard !unread.contains(data) else { return }
        unread.append(data)
        defaults.set(unread, forKey: quarantineKey)
    }

    private static func salvage(_ data: Data) -> [PendingWorkoutRecord] {
        guard let items = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return [] }
        var seen = Set<UUID>()
        return items.compactMap { item in
            guard JSONSerialization.isValidJSONObject(item),
                  let bytes = try? JSONSerialization.data(withJSONObject: item),
                  let record = try? JSONDecoder().decode(PendingWorkoutRecord.self, from: bytes),
                  seen.insert(record.id).inserted else { return nil }
            return record
        }
    }

    private static func merging(
        _ recovered: [PendingWorkoutRecord],
        _ replacement: [PendingWorkoutRecord]
    ) -> [PendingWorkoutRecord] {
        var result = recovered
        for record in replacement {
            result.removeAll { $0.id == record.id }
            result.append(record)
        }
        return result
    }
}
