import Foundation

extension HoldTarget {
    static func feature(
        _ feature: HoldFeature,
        fallbacks: [HoldFeature]
    ) -> HoldTarget {
        HoldTarget(
            holdIDs: [],
            kind: nil,
            feature: feature,
            fallbackFeatures: fallbacks
        )
    }
}

struct RecordedActivitySegment: Codable, Hashable {
    let stepID: String
    let stepNumber: Int
    let kind: WorkoutSegmentKind
    let holdIDs: [String]
    let holdType: String?
    let sizeMillimeters: Int?
    let durationSeconds: TimeInterval?

    enum CodingKeys: String, CodingKey { case stepID, stepNumber, kind, holdIDs, holdType, sizeMillimeters, durationSeconds }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(stepID, forKey: .stepID)
        try container.encode(stepNumber, forKey: .stepNumber)
        try container.encode(kind, forKey: .kind)
        try container.encode(holdIDs, forKey: .holdIDs)
        try container.encodeIfPresent(holdType, forKey: .holdType)
        try container.encodeIfPresent(sizeMillimeters, forKey: .sizeMillimeters)
        try container.encodeIfPresent(durationSeconds, forKey: .durationSeconds)
    }
}

struct RecordedActivityStepMeasurement: Codable, Hashable {
    let stepID: String
    let peakLoadKGF: Double?
    let actualLoadedDurationSeconds: TimeInterval?
}

struct WorkoutActivityMetadata: Codable, Hashable {
    let version: Int
    let segments: [RecordedActivitySegment]
    let measurements: [RecordedActivityStepMeasurement]?

    init(
        version: Int = 1,
        segments: [RecordedActivitySegment],
        measurements: [RecordedActivityStepMeasurement]? = nil
    ) {
        self.version = version
        self.segments = segments
        self.measurements = measurements
    }
}

struct WorkoutActivitySegmentKey: Hashable {
    let stepID: String
    let segmentIndex: Int
}

enum WorkoutActivityRecordingError: LocalizedError, Equatable {
    case unresolvedTarget(stepID: String, segmentIndex: Int)
    case invalidObservedDuration(WorkoutActivitySegmentKey)

    var errorDescription: String? {
        switch self {
        case .unresolvedTarget:
            "Hang Ten could not match a workout activity to the selected board."
        case .invalidObservedDuration:
            "Hang Ten could not use the recorded workout duration."
        }
    }
}

internal enum BoardTargetResolver {
    struct Choice: Equatable {
        let holdIDs: [String]
        let label: String
        let isSubstitution: Bool
    }

    static func choices(for target: HoldTarget, on board: TrainingBoard) -> [Choice] {
        guard target.holdIDs.isEmpty, let prescription = target.prescription else {
            let ids = resolveHoldIDs(for: target, on: board)
            let holds = board.holds.filter { ids.contains($0.id) }
            let fallback = target.feature.map { feature in !holds.contains { $0.features?.contains(feature) == true } } ?? false
            return groupedChoices(holds, requestedDepth: nil, depthPreference: nil, hand: nil, featureFallback: fallback)
        }
        let matches = board.holds.filter { hold in
            if let kind = prescription.kind, hold.kind != kind { return false }
            if let feature = prescription.feature, hold.features?.contains(feature) != true { return false }
            return true
        }
        let options = groupedChoices(matches, requestedDepth: prescription.depth, depthPreference: prescription.depthPreference, hand: prescription.hand, featureFallback: false)
        if options.isEmpty, prescription.feature == .mediumPinch { return [Choice(holdIDs: [], label: "External pinch block", isSubstitution: true)] }
        return options
    }

    private static func groupedChoices(_ holds: [BoardHold], requestedDepth: ClosedRange<Int>?, depthPreference: HoldPrescription.DepthPreference?, hand: HoldPrescription.Hand?, featureFallback: Bool) -> [Choice] {
        let boardOrder = Dictionary(uniqueKeysWithValues: holds.enumerated().map { ($0.element.id, $0.offset) })
        let partitions = Dictionary(grouping: holds) { "\($0.kind.rawValue)|\($0.sizeMillimeters.map(String.init) ?? "?")|\($0.fingerCapacity.map(String.init) ?? "?")" }
        var groups: [[BoardHold]] = []
        for key in partitions.keys.sorted() {
            var remaining = (partitions[key] ?? []).sorted { boardOrder[$0.id, default: 0] < boardOrder[$1.id, default: 0] }
            while let hold = remaining.first {
                remaining.removeFirst()
                let center = hold.frame.rect.midX
                if abs(center - 0.5) <= 0.04 { groups.append([hold]); continue }
                if let mate = remaining.first(where: { abs(($0.frame.rect.midX + center) - 1) < 0.04 && abs($0.frame.rect.midY - hold.frame.rect.midY) < 0.04 }) {
                    remaining.removeAll { $0.id == mate.id }; groups.append([hold, mate])
                } else { groups.append([hold]) }
            }
        }
        func range(_ hold: BoardHold) -> ClosedRange<Int>? { hold.depthRangeMillimeters ?? hold.sizeMillimeters.map { $0...$0 } }
        func distance(_ group: [BoardHold]) -> Int {
            guard let requestedDepth else { return 0 }
            return group.compactMap(range).map { actual in actual.overlaps(requestedDepth) ? 0 : min(abs(actual.upperBound - requestedDepth.lowerBound), abs(requestedDepth.upperBound - actual.lowerBound)) }.min() ?? Int.max
        }
        groups.sort {
            if distance($0) != distance($1) { return distance($0) < distance($1) }
            if let preference = depthPreference {
                let a = $0.first.flatMap(range)?.upperBound ?? $0.first?.sizeMillimeters ?? 0
                let b = $1.first.flatMap(range)?.upperBound ?? $1.first?.sizeMillimeters ?? 0
                if a != b { return preference == .deep ? a > b : a < b }
            }
            if $0.count != $1.count { return $0.count > $1.count }
            return ($0.map(\.id).sorted().joined(separator: ",")) < ($1.map(\.id).sorted().joined(separator: ","))
        }
        let preferredDepth = depthPreference.flatMap { _ in groups.first?.first.flatMap(range) }
        return groups.compactMap { group in
            let selected = hand.map { side in group.filter { side == .left ? $0.frame.rect.midX < 0.5 : $0.frame.rect.midX > 0.5 } } ?? group
            guard let hold = selected.first else { return nil }
            let size = hold.sizeMillimeters.map { ", \($0) mm" } ?? ""
            let capacity = hold.kind == .pocket ? hold.fingerCapacity.map { ", \($0)-finger" } ?? "" : ""
            let requestedDepthSubstitution = requestedDepth.map { requested in range(hold).map { !$0.overlaps(requested) } ?? true } ?? false
            let preferenceSubstitution = preferredDepth.map { preferred in range(hold) != preferred } ?? false
            let substituted = requestedDepthSubstitution || preferenceSubstitution
            let suffix = featureFallback || substituted ? " (substitute)" : ""
            let physicalLabel = hold.kind == .sloper && selected.count == 1 ? hold.name : "\(hold.kind.label)\(size)\(capacity)\(hold.kind == .sloper ? ", pair" : "")"
            return Choice(holdIDs: selected.map(\.id), label: "\(physicalLabel)\(suffix)", isSubstitution: featureFallback || substituted)
        }
    }

    static func resolveHoldIDs(for target: HoldTarget, on board: TrainingBoard) -> [String] {
        if !target.holdIDs.isEmpty {
            let available = Set(board.holds.map(\.id))
            return target.holdIDs.filter(available.contains)
        }
        if target.prescription != nil { return choices(for: target, on: board).first?.holdIDs ?? [] }
        if let feature = target.feature {
            let exact = board.holds.filter { $0.features?.contains(feature) == true }
            if !exact.isEmpty { return exact.map(\.id) }
            for fallback in target.fallbackFeatures {
                let matches = board.holds.filter { $0.features?.contains(fallback) == true }
                if !matches.isEmpty { return matches.map(\.id) }
            }
            return []
        }
        guard let kind = target.kind else { return [] }
        return board.holds.filter { $0.kind == kind }.map(\.id)
    }

    static func resolveHolds(for target: HoldTarget, on board: TrainingBoard) -> [BoardHold] {
        let ids = Set(resolveHoldIDs(for: target, on: board))
        return board.holds.filter { ids.contains($0.id) }
    }
}

struct WorkoutActivityRecorder {
    func segments(
        for plan: TrainingPlan,
        on board: TrainingBoard,
        stopwatchDurations: [WorkoutActivitySegmentKey: TimeInterval] = [:]
    ) throws -> [RecordedActivitySegment] {
        var result: [RecordedActivitySegment] = []
        for step in plan.steps {
            for (index, segment) in step.segments.enumerated() {
                let key = WorkoutActivitySegmentKey(stepID: step.id, segmentIndex: index)
                let duration: TimeInterval?
                switch segment.kind {
                case .rest:
                    duration = segment.duration
                case .work:
                    switch segment.timing {
                    case .fixed: duration = segment.duration
                    case .undefined: duration = nil
                    case .stopwatch:
                        if let observed = stopwatchDurations[key] {
                            guard observed.isFinite, observed >= 0 else { throw WorkoutActivityRecordingError.invalidObservedDuration(key) }
                            duration = observed
                        } else { duration = nil }
                    }
                }
                if segment.kind == .rest {
                    result.append(RecordedActivitySegment(stepID: step.id, stepNumber: step.number, kind: .rest, holdIDs: [], holdType: nil, sizeMillimeters: nil, durationSeconds: duration))
                    continue
                }
                guard !segment.targets.isEmpty else { throw WorkoutActivityRecordingError.unresolvedTarget(stepID: step.id, segmentIndex: index) }
                if segment.targets.count == 1,
                   segment.targets[0].prescription?.feature == .mediumPinch,
                   BoardTargetResolver.choices(for: segment.targets[0], on: board).first?.holdIDs.isEmpty == true {
                    result.append(RecordedActivitySegment(stepID: step.id, stepNumber: step.number, kind: .work, holdIDs: [], holdType: HoldKind.pinch.rawValue, sizeMillimeters: nil, durationSeconds: duration))
                    continue
                }
                let holdsByTarget = segment.targets.map {
                    BoardTargetResolver.resolveHolds(for: $0, on: board)
                }
                guard holdsByTarget.allSatisfy({ !$0.isEmpty }) else { throw WorkoutActivityRecordingError.unresolvedTarget(stepID: step.id, segmentIndex: index) }
                let holds = holdsByTarget.flatMap { $0 }
                guard !holds.isEmpty else { throw WorkoutActivityRecordingError.unresolvedTarget(stepID: step.id, segmentIndex: index) }
                if segment.targets.count > 1 {
                    result.append(
                        RecordedActivitySegment(
                            stepID: step.id,
                            stepNumber: step.number,
                            kind: .work,
                            holdIDs: holds.map(\.id),
                            holdType: nil,
                            sizeMillimeters: nil,
                            durationSeconds: duration
                        )
                    )
                    continue
                }
                var groups: [(HoldKind, Int?, [String])] = []
                for hold in holds {
                    let descriptor = (hold.kind, hold.sizeMillimeters)
                    if let i = groups.firstIndex(where: { $0.0 == descriptor.0 && $0.1 == descriptor.1 }) { groups[i].2.append(hold.id) }
                    else { groups.append((hold.kind, hold.sizeMillimeters, [hold.id])) }
                }
                result += groups.map { kind, size, ids in
                    RecordedActivitySegment(
                        stepID: step.id,
                        stepNumber: step.number,
                        kind: .work,
                        holdIDs: ids,
                        holdType: kind.rawValue,
                        sizeMillimeters: size,
                        durationSeconds: duration
                    )
                }
            }
        }
        return result
    }

    func metadata(
        for plan: TrainingPlan,
        on board: TrainingBoard,
        stopwatchDurations: [WorkoutActivitySegmentKey: TimeInterval] = [:],
        stepMeasurements: [WorkoutStepMeasurement] = []
    ) throws -> WorkoutActivityMetadata {
        WorkoutActivityMetadata(
            segments: try segments(
                for: plan,
                on: board,
                stopwatchDurations: stopwatchDurations
            ),
            measurements: measuredSteps(from: stepMeasurements)
        )
    }

    private func measuredSteps(
        from measurements: [WorkoutStepMeasurement]
    ) -> [RecordedActivityStepMeasurement]? {
        let result = measurements.compactMap { measurement -> RecordedActivityStepMeasurement? in
            guard measurement.sampleCount > 0 else { return nil }
            let peakLoadKGF = measurement.peakLoadKGF.flatMap {
                $0.isFinite && $0 >= 0 ? $0 : nil
            }
            let loadedDuration = measurement.actualLoadedDuration
            let actualLoadedDurationSeconds = loadedDuration.isFinite && loadedDuration >= 0
                ? loadedDuration
                : nil
            guard peakLoadKGF != nil || actualLoadedDurationSeconds != nil else { return nil }
            return RecordedActivityStepMeasurement(
                stepID: measurement.stepID,
                peakLoadKGF: peakLoadKGF,
                actualLoadedDurationSeconds: actualLoadedDurationSeconds
            )
        }
        return result.isEmpty ? nil : result
    }

    func json(for metadata: WorkoutActivityMetadata) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(metadata)
        return String(decoding: data, as: UTF8.self)
    }
}
