import Foundation
import Combine

enum MotherboardForceUnit: String, CaseIterable, Codable, Identifiable {
    case kgf
    case lbf
    case newtons

    var id: String { rawValue }

    var label: String {
        switch self {
        case .kgf: "kgf"
        case .lbf: "lbf"
        case .newtons: "N"
        }
    }

    func value(fromKilogramsForce kgf: Double) -> Double {
        switch self {
        case .kgf: kgf
        case .lbf: kgf * 2.20462262185
        case .newtons: kgf * 9.80665
        }
    }

    func kilogramsForce(fromDisplayedForce value: Double) -> Double {
        guard value.isFinite else { return 0 }

        return switch self {
        case .kgf: value
        case .lbf: value / 2.20462262185
        case .newtons: value / 9.80665
        }
    }
}

enum WorkoutLoadAdjustmentDisplayUnit: String, CaseIterable, Codable, Identifiable {
    case pounds = "lb"
    case kilograms = "kg"

    var id: String { rawValue }
    var label: String { rawValue }

    func value(fromKilogramsForce kgf: Double) -> Double {
        switch self {
        case .pounds: kgf * 2.20462262185
        case .kilograms: kgf
        }
    }

    func kilogramsForce(fromDisplayedForce value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return switch self {
        case .pounds: value / 2.20462262185
        case .kilograms: value
        }
    }
}

enum WorkoutInitialWeightSource: String, CaseIterable, Codable, Identifiable {
    case untracked
    case sensor
    case manual

    var id: String { rawValue }

    var label: String {
        switch self {
        case .untracked: "Skip"
        case .sensor: "Scale"
        case .manual: "Manual"
        }
    }
}

struct WorkoutInitialWeightConfiguration: Codable, Equatable {
    let source: WorkoutInitialWeightSource
    let manualWeightKGF: Double?
    let manualWeightIncludesBodyweight: Bool

    static let untracked = WorkoutInitialWeightConfiguration(
        source: .untracked,
        manualWeightKGF: nil,
        manualWeightIncludesBodyweight: false
    )

    static let sensor = WorkoutInitialWeightConfiguration(
        source: .sensor,
        manualWeightKGF: nil,
        manualWeightIncludesBodyweight: false
    )

    static func manual(weightKGF: Double, includesBodyweight: Bool) -> WorkoutInitialWeightConfiguration {
        WorkoutInitialWeightConfiguration(
            source: .manual,
            manualWeightKGF: weightKGF.isFinite ? max(0, weightKGF) : 0,
            manualWeightIncludesBodyweight: includesBodyweight
        )
    }
}

struct MotherboardMeasurement: Codable, Equatable {
    let timestamp: Date
    let sampleNumber: UInt16
    let batteryValue: UInt16
    let rawADCValues: [Int32]
    let sensorLoadsKGF: [Double]
    let aggregateLoadKGF: Double

    private enum CodingKeys: String, CodingKey {
        case timestamp, sampleNumber, batteryValue, rawADCValues, sensorLoadsKGF, aggregateLoadKGF
    }

    init(
        timestamp: Date,
        sampleNumber: UInt16,
        batteryValue: UInt16,
        rawADCValues: [Int32] = [],
        sensorLoadsKGF: [Double],
        aggregateLoadKGF: Double
    ) {
        self.timestamp = timestamp
        self.sampleNumber = sampleNumber
        self.batteryValue = batteryValue
        self.rawADCValues = rawADCValues
        self.sensorLoadsKGF = sensorLoadsKGF
        self.aggregateLoadKGF = aggregateLoadKGF
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        timestamp = try container.decode(Date.self, forKey: .timestamp)
        sampleNumber = try container.decode(UInt16.self, forKey: .sampleNumber)
        batteryValue = try container.decode(UInt16.self, forKey: .batteryValue)
        rawADCValues = try container.decodeIfPresent([Int32].self, forKey: .rawADCValues) ?? []
        sensorLoadsKGF = try container.decode([Double].self, forKey: .sensorLoadsKGF)
        aggregateLoadKGF = try container.decode(Double.self, forKey: .aggregateLoadKGF)
    }

    private enum ReferenceZone {
        static let left = 0
        static let center = 1
        static let right = 2
    }

    var leftLoadKGF: Double {
        load(for: [(ReferenceZone.left, 1), (ReferenceZone.center, 0.5)])
    }

    var rightLoadKGF: Double {
        load(for: [(ReferenceZone.center, 0.5), (ReferenceZone.right, 1)])
    }

    var leftShare: Double { share(for: leftLoadKGF) }

    var rightShare: Double { share(for: rightLoadKGF) }

    func bodyweightPercentage(for bodyweightKGF: Double) -> Double {
        guard bodyweightKGF.isFinite, bodyweightKGF > 0,
              aggregateLoadKGF.isFinite, aggregateLoadKGF > 0 else { return 0 }
        let ratio = aggregateLoadKGF / bodyweightKGF
        guard ratio.isFinite else { return .greatestFiniteMagnitude }

        let percentage = ratio * 100
        return percentage.isFinite ? percentage : .greatestFiniteMagnitude
    }

    private func load(for weightedChannels: [(index: Int, weight: Double)]) -> Double {
        weightedChannels.reduce(0) { total, channel in
            guard sensorLoadsKGF.indices.contains(channel.index),
                  sensorLoadsKGF[channel.index].isFinite,
                  channel.weight.isFinite else { return total }
            let weightedLoad = max(0, sensorLoadsKGF[channel.index]) * max(0, channel.weight)
            let sum = total + weightedLoad
            return sum.isFinite ? sum : .greatestFiniteMagnitude
        }
    }

    private func share(for load: Double) -> Double {
        let left = leftLoadKGF
        let right = rightLoadKGF
        let scale = max(left, right)
        guard scale.isFinite, scale > 0, load.isFinite else { return 0 }

        let normalizedTotal = left / scale + right / scale
        guard normalizedTotal.isFinite, normalizedTotal > 0 else { return 0 }
        return min(max(0, load / scale / normalizedTotal), 1)
    }
}

enum MotherboardConnectionState: Equatable {
    case bluetoothUnavailable
    case unauthorized
    case idle
    case scanning
    case connecting
    case calibrating
    case streaming
    case disconnected
    case failed

    var showsWorkoutMeter: Bool {
        self == .streaming
    }

    var disablesManualLoadAdjustment: Bool {
        self == .streaming
    }
}

struct MotherboardBalanceRocker {
    static let accessibilityLabel = "Left/right load balance"

    enum State: Equatable {
        case unavailable
        case available(tiltFraction: Double)

        var tiltFraction: Double {
            switch self {
            case .unavailable:
                0
            case let .available(tiltFraction):
                tiltFraction
            }
        }

        var accessibilityValue: String {
            switch self {
            case .unavailable:
                return "Unavailable"
            case let .available(tiltFraction):
                if abs(tiltFraction) < 0.01 {
                    return "Balanced"
                }
                return tiltFraction > 0 ? "Right side lower" : "Left side lower"
            }
        }
    }

    private(set) var displayedState: State = .unavailable

    private var pendingTransitionStart: TimeInterval?
    private var lastThresholdKGF: Double?
    private var lastTime: TimeInterval?

    private static let detectionDefaults = MotherboardDetectionConfiguration()

    /// Validated geometry for a single sample; retained as the sole source of tilt values.
    static func state(measurement: MotherboardMeasurement?, thresholdKGF: Double) -> State {
        guard thresholdKGF.isFinite, thresholdKGF > 0,
              let measurement,
              measurement.aggregateLoadKGF.isFinite,
              measurement.aggregateLoadKGF >= thresholdKGF else {
            return .unavailable
        }

        guard Self.hasUsableChannels(measurement) else {
            return .unavailable
        }

        let leftLoad = measurement.leftLoadKGF
        let rightLoad = measurement.rightLoadKGF
        guard leftLoad + rightLoad > 0 else {
            return .unavailable
        }

        return .available(tiltFraction: measurement.rightShare - measurement.leftShare)
    }

    /// Feeds one sample into the display gate. `at` must be monotonic process uptime.
    mutating func consume(
        measurement: MotherboardMeasurement?,
        thresholdKGF: Double,
        at: TimeInterval
    ) {
        guard thresholdKGF.isFinite, thresholdKGF > 0, at.isFinite else {
            reset()
            return
        }
        if let lastTime, at < lastTime {
            reset()
            return
        }
        if let lastThresholdKGF, lastThresholdKGF != thresholdKGF {
            reset()
            return
        }
        lastTime = at
        lastThresholdKGF = thresholdKGF

        guard let measurement,
              measurement.aggregateLoadKGF.isFinite,
              measurement.aggregateLoadKGF >= 0,
              Self.hasUsableChannels(measurement) else {
            reset()
            return
        }

        let candidate = Self.state(measurement: measurement, thresholdKGF: thresholdKGF)
        let releaseCandidate = Self.state(
            measurement: measurement,
            thresholdKGF: thresholdKGF * Self.detectionDefaults.releaseRatio
        )

        switch displayedState {
        case .unavailable:
            guard case .available = candidate else {
                pendingTransitionStart = nil
                return
            }
            guard let pending = pendingTransitionStart else {
                pendingTransitionStart = at
                return
            }
            if at - pending >= Self.detectionDefaults.debounceDuration {
                displayedState = candidate
                pendingTransitionStart = nil
            }
        case .available:
            if case .available = releaseCandidate {
                displayedState = releaseCandidate
                pendingTransitionStart = nil
                return
            }
            guard let pending = pendingTransitionStart else {
                pendingTransitionStart = at
                return
            }
            if at - pending >= Self.detectionDefaults.debounceDuration {
                displayedState = .unavailable
                pendingTransitionStart = nil
            }
        }
    }

    mutating func reset() {
        displayedState = .unavailable
        pendingTransitionStart = nil
        lastThresholdKGF = nil
        lastTime = nil
    }

    private static func hasUsableChannels(_ measurement: MotherboardMeasurement) -> Bool {
        let referenceChannels = measurement.sensorLoadsKGF.prefix(3)
        return referenceChannels.count == 3 && referenceChannels.allSatisfy { $0.isFinite }
    }
}

enum MotherboardBalancePresentation: Equatable {
    case available
    case aggregateOnly
    case unavailable

    init(for measurement: MotherboardMeasurement?) {
        guard let measurement else {
            self = .unavailable
            return
        }
        self = measurement.sensorLoadsKGF.isEmpty ? .aggregateOnly : .available
    }

    var unavailableCopy: String? {
        switch self {
        case .available:
            nil
        case .aggregateOnly:
            "Balance unavailable — this sensor provides total force only."
        case .unavailable:
            "Balance unavailable — waiting for a measured load."
        }
    }
}

struct MotherboardDetectionConfiguration: Codable, Equatable {
    var thresholdKGF: Double = 2.5
    var releaseRatio: Double = 0.8
    var debounceDuration: TimeInterval = 0.10
    var mergeGapDuration: TimeInterval = 0.15
}

struct LoadInterval: Codable, Equatable {
    let start: TimeInterval
    let end: TimeInterval

    var duration: TimeInterval { max(0, end - start) }
}

/// One auto-detected loaded effort: its measured interval plus the peak and
/// sample count observed while that interval was open. Produced by
/// ``MotherboardWorkoutRecorder`` for self-paced (unstructured) recording.
struct RecordedEffort: Codable, Equatable {
    let interval: LoadInterval
    let peakLoadKGF: Double
    let sampleCount: Int

    var duration: TimeInterval { interval.duration }
}

struct WorkoutStepMeasurement: Codable, Equatable {
    let stepID: String
    let plannedActiveDuration: TimeInterval
    let intervals: [LoadInterval]
    let peakLoadKGF: Double?
    let sampleCount: Int
    let status: Status
    let handUse: WorkoutHandUse
    let side: WorkoutSide
    let action: WorkoutAction
    let repetitions: Int?
    let completedRepetitions: Int?
    let externalLoadKGF: Double?
    let isRest: Bool
    let isGeneralActivity: Bool
    let repResults: [WorkoutRepResult]
    /// Actual work/rest boundary inside a source-defined timed cycle.
    let cycleWorkEnd: TimeInterval?
    let cycleRestDuration: TimeInterval?
    let cycleDuration: TimeInterval?

    enum Status: String, Codable {
        case measured
        case unmeasured
        case interrupted
    }

    private enum CodingKeys: String, CodingKey {
        case stepID, plannedActiveDuration, intervals, peakLoadKGF, sampleCount, status
        case handUse, side, action, repetitions, completedRepetitions, externalLoadKGF, isRest
        case isGeneralActivity
        case repResults, cycleWorkEnd, cycleRestDuration, cycleDuration
    }

    init(
        stepID: String,
        plannedActiveDuration: TimeInterval,
        intervals: [LoadInterval],
        peakLoadKGF: Double?,
        sampleCount: Int,
        status: Status,
        handUse: WorkoutHandUse = .double,
        side: WorkoutSide = .both,
        action: WorkoutAction = .hang,
        repetitions: Int? = nil,
        completedRepetitions: Int? = nil,
        externalLoadKGF: Double? = nil,
        isRest: Bool = false,
        isGeneralActivity: Bool = false,
        repResults: [WorkoutRepResult] = [],
        cycleWorkEnd: TimeInterval? = nil,
        cycleRestDuration: TimeInterval? = nil,
        cycleDuration: TimeInterval? = nil
    ) {
        self.stepID = stepID
        self.plannedActiveDuration = plannedActiveDuration
        self.intervals = intervals
        self.peakLoadKGF = peakLoadKGF
        self.sampleCount = sampleCount
        self.status = status
        self.handUse = handUse
        self.side = side
        self.action = action
        self.repetitions = repetitions
        self.completedRepetitions = completedRepetitions
        self.externalLoadKGF = externalLoadKGF
        self.isRest = isRest
        self.isGeneralActivity = isGeneralActivity
        self.repResults = repResults
        self.cycleWorkEnd = cycleWorkEnd
        self.cycleRestDuration = cycleRestDuration
        self.cycleDuration = cycleDuration
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        stepID = try container.decode(String.self, forKey: .stepID)
        plannedActiveDuration = try container.decode(TimeInterval.self, forKey: .plannedActiveDuration)
        intervals = try container.decode([LoadInterval].self, forKey: .intervals)
        peakLoadKGF = try container.decodeIfPresent(Double.self, forKey: .peakLoadKGF)
        sampleCount = try container.decode(Int.self, forKey: .sampleCount)
        status = try container.decode(Status.self, forKey: .status)
        handUse = try container.decodeIfPresent(WorkoutHandUse.self, forKey: .handUse) ?? .double
        side = try container.decodeIfPresent(WorkoutSide.self, forKey: .side) ?? .both
        action = try container.decodeIfPresent(WorkoutAction.self, forKey: .action) ?? .hang
        repetitions = try container.decodeIfPresent(Int.self, forKey: .repetitions)
        completedRepetitions = try container.decodeIfPresent(Int.self, forKey: .completedRepetitions)
        externalLoadKGF = try container.decodeIfPresent(Double.self, forKey: .externalLoadKGF)
        isRest = try container.decodeIfPresent(Bool.self, forKey: .isRest) ?? false
        isGeneralActivity = try container.decodeIfPresent(Bool.self, forKey: .isGeneralActivity) ?? false
        repResults = try container.decodeIfPresent([WorkoutRepResult].self, forKey: .repResults) ?? []
        cycleWorkEnd = try container.decodeIfPresent(TimeInterval.self, forKey: .cycleWorkEnd)
        cycleRestDuration = try container.decodeIfPresent(TimeInterval.self, forKey: .cycleRestDuration)
        cycleDuration = try container.decodeIfPresent(TimeInterval.self, forKey: .cycleDuration)
    }

    var actualLoadedDuration: TimeInterval {
        intervals.reduce(0) { $0 + $1.duration }
    }
}

struct WorkoutSessionRecord: Codable, Equatable, Identifiable {
    let id: UUID
    let planID: String
    let planTitle: String
    let recordedAt: Date
    let startDate: Date
    let endDate: Date
    let motherboardIdentifier: String?
    let batteryValue: UInt16?
    let steps: [WorkoutStepMeasurement]
    let stepTitles: [String]
    let forceSensorProfile: ForceSensorProfile
    let bodyweightKGF: Double?
    let initialWeightSource: WorkoutInitialWeightSource
    let manualWeightKGF: Double?
    let manualWeightIncludesBodyweight: Bool
    let loadAdjustmentKGF: Double
    let loadAdjustmentDisplayUnit: WorkoutLoadAdjustmentDisplayUnit
    let motherboardMeasurements: [MotherboardMeasurement]
    let motherboardMeasurementsTruncated: Bool
    /// User-entered edge depth in millimeters for a Freeform (scale-only) session.
    /// Optional so previously saved sessions remain decodable.
    let edgeDepthMM: Double?
    let startUTCOffsetSeconds: Int?

    private enum CodingKeys: String, CodingKey {
        case id, planID, planTitle, recordedAt, startDate, endDate
        case motherboardIdentifier, batteryValue, steps, stepTitles, forceSensorProfile, bodyweightKGF
        case initialWeightSource, manualWeightKGF, manualWeightIncludesBodyweight
        case loadAdjustmentKGF
        case loadAdjustmentDisplayUnit
        case motherboardMeasurements, motherboardMeasurementsTruncated
        case edgeDepthMM
        case startUTCOffsetSeconds
    }

    init(
        id: UUID,
        planID: String,
        planTitle: String,
        recordedAt: Date,
        startDate: Date,
        endDate: Date,
        motherboardIdentifier: String?,
        batteryValue: UInt16?,
        steps: [WorkoutStepMeasurement],
        stepTitles: [String] = [],
        forceSensorProfile: ForceSensorProfile = .motherboard,
        bodyweightKGF: Double? = nil,
        initialWeight: WorkoutInitialWeightConfiguration = .untracked,
        loadAdjustmentKGF: Double = 0,
        loadAdjustmentDisplayUnit: WorkoutLoadAdjustmentDisplayUnit = .kilograms,
        motherboardMeasurements: [MotherboardMeasurement] = [],
        motherboardMeasurementsTruncated: Bool = false,
        edgeDepthMM: Double? = nil,
        startUTCOffsetSeconds: Int? = nil
    ) {
        self.id = id
        self.planID = planID
        self.planTitle = planTitle
        self.recordedAt = recordedAt
        self.startDate = startDate
        self.endDate = endDate
        self.motherboardIdentifier = motherboardIdentifier
        self.batteryValue = batteryValue
        self.steps = steps
        self.stepTitles = stepTitles
        self.forceSensorProfile = forceSensorProfile
        self.bodyweightKGF = bodyweightKGF
        initialWeightSource = initialWeight.source
        manualWeightKGF = initialWeight.manualWeightKGF
        manualWeightIncludesBodyweight = initialWeight.manualWeightIncludesBodyweight
        self.loadAdjustmentKGF = Self.normalizedLoadAdjustment(loadAdjustmentKGF)
        self.loadAdjustmentDisplayUnit = loadAdjustmentDisplayUnit
        self.motherboardMeasurements = motherboardMeasurements
        self.motherboardMeasurementsTruncated = motherboardMeasurementsTruncated
        self.edgeDepthMM = edgeDepthMM
        self.startUTCOffsetSeconds = startUTCOffsetSeconds
    }

    func stepTitle(at index: Int) -> String {
        guard stepTitles.indices.contains(index),
              !stepTitles[index].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "Step \(index + 1)"
        }
        return stepTitles[index]
    }

    var initialWeight: WorkoutInitialWeightConfiguration {
        switch initialWeightSource {
        case .untracked:
            return .untracked
        case .sensor:
            return .sensor
        case .manual:
            guard let manualWeightKGF else { return .sensor }
            return .manual(
                weightKGF: manualWeightKGF,
                includesBodyweight: manualWeightIncludesBodyweight
            )
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        planID = try container.decode(String.self, forKey: .planID)
        planTitle = try container.decode(String.self, forKey: .planTitle)
        recordedAt = try container.decode(Date.self, forKey: .recordedAt)
        startDate = try container.decode(Date.self, forKey: .startDate)
        endDate = try container.decode(Date.self, forKey: .endDate)
        motherboardIdentifier = try container.decodeIfPresent(String.self, forKey: .motherboardIdentifier)
        batteryValue = try container.decodeIfPresent(UInt16.self, forKey: .batteryValue)
        steps = try container.decode([WorkoutStepMeasurement].self, forKey: .steps)
        stepTitles = try container.decode([String].self, forKey: .stepTitles)
        forceSensorProfile = try container.decode(ForceSensorProfile.self, forKey: .forceSensorProfile)
        bodyweightKGF = try container.decodeIfPresent(Double.self, forKey: .bodyweightKGF)
        initialWeightSource = try container.decodeIfPresent(WorkoutInitialWeightSource.self, forKey: .initialWeightSource) ?? .sensor
        if initialWeightSource == .manual {
            manualWeightKGF = try container.decodeIfPresent(Double.self, forKey: .manualWeightKGF)
            manualWeightIncludesBodyweight = try container.decodeIfPresent(Bool.self, forKey: .manualWeightIncludesBodyweight) ?? false
        } else {
            manualWeightKGF = nil
            manualWeightIncludesBodyweight = false
        }
        loadAdjustmentKGF = Self.normalizedLoadAdjustment(try container.decode(Double.self, forKey: .loadAdjustmentKGF))
        loadAdjustmentDisplayUnit = try container.decode(WorkoutLoadAdjustmentDisplayUnit.self, forKey: .loadAdjustmentDisplayUnit)
        motherboardMeasurements = try container.decode([MotherboardMeasurement].self, forKey: .motherboardMeasurements)
        motherboardMeasurementsTruncated = try container.decode(Bool.self, forKey: .motherboardMeasurementsTruncated)
        edgeDepthMM = try container.decodeIfPresent(Double.self, forKey: .edgeDepthMM)
        startUTCOffsetSeconds = try container.decodeIfPresent(Int.self, forKey: .startUTCOffsetSeconds)
    }

    private static func normalizedLoadAdjustment(_ value: Double) -> Double {
        value.isFinite ? value : 0
    }
}

final class MotherboardSettingsStore: ObservableObject {
    private enum Key {
        static let forceSensorProfile = "motherboard.forceSensorProfile"
        static let forceUnit = "motherboard.forceUnit"
        static let loadAdjustmentUnit = "motherboard.loadAdjustmentUnit"
        static let thresholdKGF = "motherboard.thresholdKGF"
        static let bodyweightCaptureDuration = "motherboard.bodyweightCaptureDuration"
    }

    private let defaults: UserDefaults

    @Published var forceSensorProfile: ForceSensorProfile {
        didSet { defaults.set(forceSensorProfile.rawValue, forKey: Key.forceSensorProfile) }
    }

    @Published var forceUnit: MotherboardForceUnit {
        didSet { defaults.set(forceUnit.rawValue, forKey: Key.forceUnit) }
    }

    @Published var loadAdjustmentUnit: WorkoutLoadAdjustmentDisplayUnit {
        didSet { defaults.set(loadAdjustmentUnit.rawValue, forKey: Key.loadAdjustmentUnit) }
    }

    @Published var thresholdKGF: Double {
        didSet {
            let normalized = Self.normalizedThreshold(thresholdKGF)
            if thresholdKGF != normalized {
                thresholdKGF = normalized
            }
            defaults.set(normalized, forKey: Key.thresholdKGF)
        }
    }

    @Published var bodyweightCaptureDuration: TimeInterval {
        didSet {
            let normalized = Self.normalizedBodyweightCaptureDuration(bodyweightCaptureDuration)
            if bodyweightCaptureDuration != normalized {
                bodyweightCaptureDuration = normalized
            }
            defaults.set(normalized, forKey: Key.bodyweightCaptureDuration)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        if let rawValue = defaults.string(forKey: Key.forceSensorProfile),
           let storedProfile = ForceSensorProfile(rawValue: rawValue) {
            forceSensorProfile = storedProfile
        } else {
            forceSensorProfile = .automatic
        }

        if let rawValue = defaults.string(forKey: Key.forceUnit),
           let storedForceUnit = MotherboardForceUnit(rawValue: rawValue) {
            forceUnit = storedForceUnit
        } else {
            forceUnit = .kgf
        }

        if let rawValue = defaults.string(forKey: Key.loadAdjustmentUnit),
           let storedLoadAdjustmentUnit = WorkoutLoadAdjustmentDisplayUnit(rawValue: rawValue) {
            loadAdjustmentUnit = storedLoadAdjustmentUnit
        } else {
            loadAdjustmentUnit = .kilograms
        }

        let normalizedThreshold = Self.normalizedThreshold(defaults.object(forKey: Key.thresholdKGF) as? Double ?? 2.5)
        let normalizedBodyweightDuration = Self.normalizedBodyweightCaptureDuration(
            defaults.object(forKey: Key.bodyweightCaptureDuration) as? Double ?? 5
        )
        thresholdKGF = normalizedThreshold
        bodyweightCaptureDuration = normalizedBodyweightDuration
        defaults.set(normalizedThreshold, forKey: Key.thresholdKGF)
        defaults.set(normalizedBodyweightDuration, forKey: Key.bodyweightCaptureDuration)
    }

    private static func normalizedThreshold(_ value: Double) -> Double {
        guard value.isFinite, value >= 0.1 else { return 2.5 }
        return min(value, 50)
    }

    private static func normalizedBodyweightCaptureDuration(_ value: TimeInterval) -> TimeInterval {
        guard value.isFinite else { return 5 }
        return min(max(value.rounded(), 3), 10)
    }
}
