import Foundation

enum WorkoutLaunchDecision: Equatable {
    case allowed
    case requiresPurchase
}

final class WorkoutAccessStore {
    private struct Receipt: Codable, Equatable {
        var count: Int
        var ids: Set<UUID>
    }

    private enum Key {
        static let freeWorkoutsUsed = "HangTen.freeWorkoutsUsed.v1"
        static let receipt = "HangTen.freeWorkoutAccessReceipt.v1"
    }

    private let defaults: UserDefaults
    private let freeWorkoutLimit = 2

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var freeWorkoutsUsed: Int {
        receiptState().count
    }

    func launchDecision(hasLifetimeEntitlement: Bool) -> WorkoutLaunchDecision {
        hasLifetimeEntitlement || freeWorkoutsUsed < freeWorkoutLimit ? .allowed : .requiresPurchase
    }

    func recordSavedFreeWorkout(id: UUID = UUID(), hasLifetimeEntitlement: Bool) {
        guard !hasLifetimeEntitlement else { return }
        var receipt = receiptState()
        guard receipt.count < freeWorkoutLimit else { return }
        guard !receipt.ids.contains(id) else { return }
        receipt.ids.insert(id)
        receipt.count = min(receipt.count + 1, freeWorkoutLimit)
        persist(receipt)
    }

    func hasRecordedSavedFreeWorkout(id: UUID) -> Bool {
        receiptState().ids.contains(id)
    }

    private func receiptState() -> Receipt {
        if let data = defaults.data(forKey: Key.receipt),
           let decoded = try? JSONDecoder().decode(Receipt.self, from: data) {
            var ids = decoded.ids
            if ids.count > freeWorkoutLimit {
                ids = Set(Array(ids).prefix(freeWorkoutLimit))
            }
            let count = min(max(decoded.count, ids.count), freeWorkoutLimit)
            return Receipt(count: count, ids: ids)
        }
        let legacyCount = min(max(0, defaults.integer(forKey: Key.freeWorkoutsUsed)), freeWorkoutLimit)
        return Receipt(count: legacyCount, ids: [])
    }

    private func persist(_ receipt: Receipt) {
        var ids = receipt.ids
        if ids.count > freeWorkoutLimit {
            ids = Set(Array(ids).prefix(freeWorkoutLimit))
        }
        let bounded = Receipt(
            count: min(max(receipt.count, ids.count), freeWorkoutLimit),
            ids: ids
        )
        guard let data = try? JSONEncoder().encode(bounded) else { return }
        defaults.set(data, forKey: Key.receipt)
        // Mirror for legacy readers/tests; receipt remains the source of truth.
        defaults.set(bounded.count, forKey: Key.freeWorkoutsUsed)
    }
}
