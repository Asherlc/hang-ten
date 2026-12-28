import Foundation

/// Locale-aware decimal parse/format for free-workout weight (and similar) text fields.
/// `.decimalPad` emits `,` in many locales; `Double(String)` only accepts `.`.
enum FreeWorkoutDecimalText {
    static func parse(_ text: String, locale: Locale = .current) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.generatesDecimalNumbers = true
        guard let number = formatter.number(from: trimmed) else { return nil }
        let value = number.doubleValue
        guard value.isFinite else { return nil }
        return value
    }

    /// Parses a non-negative decimal suitable for kg/weight entry.
    static func parseNonNegative(_ text: String, locale: Locale = .current) -> Double? {
        guard let value = parse(text, locale: locale), value >= 0, value <= 1_000_000 else { return nil }
        return value
    }

    /// Parses a positive whole-number rep count.
    static func parsePositiveReps(_ text: String, locale: Locale = .current) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // Reject decimal/fractional reps explicitly.
        if trimmed.contains(where: { $0 == "." || $0 == "," }) { return nil }
        guard let value = Int(trimmed), value > 0 else { return nil }
        return value
    }

    /// Parses a non-negative whole-number second duration.
    static func parseNonNegativeSeconds(_ text: String, locale: Locale = .current) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains(where: { $0 == "." || $0 == "," }) { return nil }
        guard let value = Int(trimmed), value >= 0 else { return nil }
        return value
    }

    static func format(_ value: Double?, locale: Locale = .current) -> String {
        guard let value, value.isFinite else { return "" }

        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        if value.rounded() == value {
            formatter.minimumFractionDigits = 0
            formatter.maximumFractionDigits = 0
        } else {
            formatter.minimumFractionDigits = 0
            formatter.maximumFractionDigits = 6
        }
        return formatter.string(from: NSNumber(value: value)) ?? ""
    }

    /// Canonical kgf text without rounding away meaningful precision.
    static func formatCanonicalKGF(_ kgf: Double?, locale: Locale = .current) -> String {
        guard let kgf, kgf.isFinite else { return "" }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 6
        return formatter.string(from: NSNumber(value: kgf)) ?? ""
    }
}

enum FreeWorkoutInputValidation {
    static func isValidHangSet(weightKGF: Double?, duration: TimeInterval?) -> Bool {
        guard FreeWorkoutGuidedHangCountdown.isValidDurationInput(duration) else { return false }
        if let weightKGF, (!weightKGF.isFinite || weightKGF < 0) { return false }
        return true
    }

    static func isValidPullUpSet(weightKGF: Double?, reps: Int?, duration: TimeInterval? = nil) -> Bool {
        if let weightKGF, (!weightKGF.isFinite || weightKGF < 0) { return false }
        guard let reps, reps >= 0 else { return false }
        if let duration, (!duration.isFinite || duration <= 0) { return false }
        return true
    }

    static func isValidCompletedSet(_ set: FreeSet, type: FreeExerciseType) -> Bool {
        switch type {
        case .hang:
            return isValidHangSet(weightKGF: set.weightKGF, duration: set.duration)
        case .pullUp:
            return isValidPullUpSet(weightKGF: set.weightKGF, reps: set.reps, duration: set.duration)
        }
    }

    static func invalidCompletedSetIDs(in log: FreeWorkoutLog) -> [UUID] {
        var ids: [UUID] = []
        for exercise in log.exercises {
            for set in exercise.sets where set.isCompleted {
                if !isValidCompletedSet(set, type: exercise.type) {
                    ids.append(set.id)
                }
            }
        }
        return ids
    }
}
