import Foundation

/// A routine's training goal is authored from retained source evidence, not
/// inferred from its title or the presence of a particular exercise.
enum WorkoutFocus: String, Codable, CaseIterable, Hashable, Identifiable {
    case fingerStrength, fingerEndurance, pullingStrength, mixed, warmUp

    var id: String { rawValue }
    var title: String {
        switch self {
        case .fingerStrength: "Finger strength"
        case .fingerEndurance: "Finger endurance"
        case .pullingStrength: "Pulling strength"
        case .mixed: "Mixed workouts"
        case .warmUp: "Warm-ups"
        }
    }
    var subtitle: String {
        switch self {
        case .fingerStrength: "Workouts focused on finger strength"
        case .fingerEndurance: "Workouts focused on finger endurance"
        case .pullingStrength: "Workouts focused on pulling strength"
        case .mixed: "Workouts that combine different exercises"
        case .warmUp: "Prepare for climbing or hangboard training"
        }
    }
}

private struct PlanLibraryCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int?

    init?(stringValue: String) {
        self.stringValue = stringValue
        intValue = nil
    }

    init?(intValue: Int) {
        stringValue = String(intValue)
        self.intValue = intValue
    }
}

struct PlanLibraryMetadata: Codable, Hashable {
    let id: String
    let title: String
    let generatedAt: String
    let defaultPlanID: String?
    let notes: [String]

    init(
        id: String,
        title: String,
        generatedAt: String,
        defaultPlanID: String? = nil,
        notes: [String] = []
    ) {
        self.id = id
        self.title = title
        self.generatedAt = generatedAt
        self.defaultPlanID = defaultPlanID
        self.notes = notes
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case generatedAt
        case defaultPlanID
        case notes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        generatedAt = try container.decode(String.self, forKey: .generatedAt)
        defaultPlanID = try container.decodeIfPresent(String.self, forKey: .defaultPlanID)
        notes = try container.decode([String].self, forKey: .notes)
    }
}

/// Metadata that travels with a routine. The original source fields remain
/// first-class, while tags and notes give imported routines room to describe
/// themselves without adding more UI-specific fields to `TrainingPlan`.
struct PlanMetadata: Codable, Hashable {
    let title: String
    let subtitle: String
    let level: String
    let sourceLabel: String
    let sourceURL: URL?
    let provenance: RoutineProvenance
    let category: String
    /// Curated athlete-facing labels. Unlike `tags`, these never expose
    /// library provenance or runtime requirements in the Plans filter.
    let workoutLabels: [String]
    /// Source-audited training goal; absent for unclassified and legacy routines.
    let focus: WorkoutFocus?
    let tags: [String]
    let notes: [String]
    /// Deprecated fields preserved for round-trip fidelity with old plan
    /// libraries.  Not used by the app; decoded so they survive a
    /// load→save cycle without data loss.
    let equipment: [String]?
    let disclaimer: String?
    let groupID: String?
    let groupTitle: String?
    let targetPercentOfMax: Int?

    func targetTotalLoad(from testedMaxTotal: Double) -> Double? {
        guard testedMaxTotal.isFinite, testedMaxTotal > 0,
              let percent = targetPercentOfMax, (1...100).contains(percent) else { return nil }
        let target = testedMaxTotal * Double(percent) / 100
        return target.isFinite && target > 0 ? target : nil
    }

    init(
        title: String,
        subtitle: String,
        level: String,
        sourceLabel: String,
        sourceURL: URL?,
        provenance: RoutineProvenance,
        category: String = "general",
        workoutLabels: [String] = [],
        focus: WorkoutFocus? = nil,
        tags: [String] = [],
        notes: [String] = [],
        equipment: [String]? = nil,
        disclaimer: String? = nil,
        groupID: String? = nil,
        groupTitle: String? = nil,
        targetPercentOfMax: Int? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.level = level
        self.sourceLabel = sourceLabel
        self.sourceURL = sourceURL
        self.provenance = provenance
        self.category = category
        self.workoutLabels = workoutLabels
        self.focus = focus
        self.tags = tags
        self.notes = notes
        self.equipment = equipment
        self.disclaimer = disclaimer
        self.groupID = groupID
        self.groupTitle = groupTitle
        self.targetPercentOfMax = targetPercentOfMax
    }

    var athleteFacingLabels: [String] {
        if provenance == .custom {
            return tags
        }
        return workoutLabels
    }

    private enum CodingKeys: String, CodingKey {
        case title
        case subtitle
        case level
        case sourceLabel
        case sourceURL
        case provenance
        case category
        case workoutLabels
        case focus
        case tags
        case notes
        case equipment
        case disclaimer
        case groupID
        case groupTitle
        case targetPercentOfMax
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decode(String.self, forKey: .title)
        subtitle = try container.decode(String.self, forKey: .subtitle)
        level = try container.decode(String.self, forKey: .level)
        sourceLabel = try container.decode(String.self, forKey: .sourceLabel)
        sourceURL = try container.decodeIfPresent(URL.self, forKey: .sourceURL)
        provenance = try container.decode(RoutineProvenance.self, forKey: .provenance)
        category = try container.decodeIfPresent(String.self, forKey: .category) ?? "general"
        workoutLabels = try container.decodeIfPresent([String].self, forKey: .workoutLabels) ?? []
        focus = try container.decodeIfPresent(WorkoutFocus.self, forKey: .focus)
        tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
        notes = try container.decodeIfPresent([String].self, forKey: .notes) ?? []
        equipment = try container.decodeIfPresent([String].self, forKey: .equipment)
        disclaimer = try container.decodeIfPresent(String.self, forKey: .disclaimer)
        groupID = try container.decodeIfPresent(String.self, forKey: .groupID)
        groupTitle = try container.decodeIfPresent(String.self, forKey: .groupTitle)
        if let targetPercent = try container.decodeIfPresent(Int.self, forKey: .targetPercentOfMax),
           (1...100).contains(targetPercent) {
            targetPercentOfMax = targetPercent
        } else {
            targetPercentOfMax = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(title, forKey: .title)
        try container.encode(subtitle, forKey: .subtitle)
        try container.encode(level, forKey: .level)
        try container.encode(sourceLabel, forKey: .sourceLabel)
        try container.encodeIfPresent(sourceURL, forKey: .sourceURL)
        try container.encode(provenance, forKey: .provenance)
        try container.encode(category, forKey: .category)
        if !workoutLabels.isEmpty {
            try container.encode(workoutLabels, forKey: .workoutLabels)
        }
        try container.encodeIfPresent(focus, forKey: .focus)
        try container.encode(tags, forKey: .tags)
        try container.encode(notes, forKey: .notes)
        try container.encodeIfPresent(equipment, forKey: .equipment)
        try container.encodeIfPresent(disclaimer, forKey: .disclaimer)
        try container.encodeIfPresent(groupID, forKey: .groupID)
        try container.encodeIfPresent(groupTitle, forKey: .groupTitle)
        try container.encodeIfPresent(targetPercentOfMax, forKey: .targetPercentOfMax)
    }
}

enum ContactSelectionPolicy: String, Codable, Hashable {
    case single
    case bilateralPair
}

/// Plan-only depth wire format. Board metadata continues to use HoldDepth's
/// existing category/range encoding.
enum PlanDepth: Codable, Hashable {
    case category(HoldSize)
    case measured(MillimeterRange)

    var holdDepth: HoldDepth {
        switch self {
        case .category(let size): .category(size)
        case .measured(let range): .range(range)
        }
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case category, minMM, maxMM
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.container(keyedBy: PlanLibraryCodingKey.self)
        let allowed = Set(CodingKeys.allCases.map(\.rawValue))
        if let unknown = raw.allKeys.first(where: { !allowed.contains($0.stringValue) }) {
            throw DecodingError.dataCorruptedError(
                forKey: unknown, in: raw,
                debugDescription: "Unsupported plan depth field \(unknown.stringValue)."
            )
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.category) {
            guard !container.contains(.minMM), !container.contains(.maxMM) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .category, in: container,
                    debugDescription: "A plan depth cannot mix a category and millimeters."
                )
            }
            self = .category(try container.decode(HoldSize.self, forKey: .category))
        } else {
            let minimum = try container.decode(Double.self, forKey: .minMM)
            let maximum = try container.decode(Double.self, forKey: .maxMM)
            guard minimum.isFinite, maximum.isFinite,
                  minimum >= 0, minimum <= maximum else {
                throw DecodingError.dataCorruptedError(
                    forKey: .maxMM, in: container,
                    debugDescription: "Millimeter bounds must be finite, nonnegative, and ordered."
                )
            }
            self = .measured(MillimeterRange(minimum: minimum, maximum: maximum))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .category(let size):
            try container.encode(size, forKey: .category)
        case .measured(let range):
            try container.encode(range.minimum, forKey: .minMM)
            try container.encode(range.maximum, forKey: .maxMM)
        }
    }
}

struct PlanContactPredicate: Codable, Hashable {
    let kind: HoldKind?
    let shape: HoldShape?
    let depth: PlanDepth?
    let fingerCapacity: Int?

    init(kind: HoldKind? = nil, shape: HoldShape? = nil,
         depth: PlanDepth? = nil, fingerCapacity: Int? = nil) {
        precondition(kind != nil || shape != nil || depth != nil || fingerCapacity != nil)
        if let fingerCapacity {
            precondition(PhysicalContact.validFingerCapacityRange.contains(fingerCapacity))
        }
        self.kind = kind
        self.shape = shape
        self.depth = depth
        self.fingerCapacity = fingerCapacity
    }

    var legacyRequirement: ContactRequirement {
        ContactRequirement(
            kind: kind, shape: shape, depth: depth?.holdDepth,
            fingerCapacity: fingerCapacity
        )
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case kind, shape, depth, fingerCapacity
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.container(keyedBy: PlanLibraryCodingKey.self)
        let allowed = Set(CodingKeys.allCases.map(\.rawValue))
        if let unknown = raw.allKeys.first(where: { !allowed.contains($0.stringValue) }) {
            throw DecodingError.dataCorruptedError(
                forKey: unknown, in: raw,
                debugDescription: "Unsupported plan contact field \(unknown.stringValue)."
            )
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decodeIfPresent(HoldKind.self, forKey: .kind)
        shape = try container.decodeIfPresent(HoldShape.self, forKey: .shape)
        depth = try container.decodeIfPresent(PlanDepth.self, forKey: .depth)
        fingerCapacity = try container.decodeIfPresent(Int.self, forKey: .fingerCapacity)
        guard kind != nil || shape != nil || depth != nil || fingerCapacity != nil else {
            throw DecodingError.dataCorruptedError(
                forKey: .kind, in: container,
                debugDescription: "A plan contact needs at least one predicate."
            )
        }
        if let fingerCapacity,
           !PhysicalContact.validFingerCapacityRange.contains(fingerCapacity) {
            throw DecodingError.dataCorruptedError(
                forKey: .fingerCapacity, in: container,
                debugDescription: "Finger capacity must be 1 through 4."
            )
        }
    }
}

struct PlanHandTarget: Codable, Hashable {
    /// Nil means the source lets the athlete choose any hold for this hand.
    let target: PlanContactPredicate?
    let side: WorkoutSide?

    init(target: PlanContactPredicate? = nil, side: WorkoutSide? = nil) {
        precondition(side != .both)
        self.target = target
        self.side = side
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case target, side
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.container(keyedBy: PlanLibraryCodingKey.self)
        let allowed = Set(CodingKeys.allCases.map(\.rawValue))
        if let unknown = raw.allKeys.first(where: { !allowed.contains($0.stringValue) }) {
            throw DecodingError.dataCorruptedError(
                forKey: unknown, in: raw,
                debugDescription: "Unsupported hand target field \(unknown.stringValue)."
            )
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let token = try? container.decode(String.self, forKey: .target) {
            guard token == "any" else {
                throw DecodingError.dataCorruptedError(
                    forKey: .target, in: container,
                    debugDescription: "The only named hand target is 'any'."
                )
            }
            target = nil
        } else {
            target = try container.decode(PlanContactPredicate.self, forKey: .target)
        }
        side = try container.decodeIfPresent(WorkoutSide.self, forKey: .side)
        guard side != .both else {
            throw DecodingError.dataCorruptedError(
                forKey: .side, in: container,
                debugDescription: "A hand target side must be left or right."
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let target {
            try container.encode(target, forKey: .target)
        } else {
            try container.encode("any", forKey: .target)
        }
        try container.encodeIfPresent(side, forKey: .side)
    }
}

struct ContactRequirement: Codable, Hashable {
    /// An exact board contact selected by an athlete in a board-specific
    /// custom routine. Catalog requirements intentionally leave this nil so
    /// they can resolve against compatible boards.
    let contactID: String?
    let kind: HoldKind?
    let shape: HoldShape?
    let depth: HoldDepth?
    let fingerCapacity: Int?
    let handCapacity: Int?
    let selection: ContactSelectionPolicy

    init(
        contactID: String? = nil,
        kind: HoldKind? = nil,
        shape: HoldShape? = nil,
        depth: HoldDepth? = nil,
        fingerCapacity: Int? = nil,
        handCapacity: Int? = nil,
        selection: ContactSelectionPolicy = .single
    ) {
        if let fingerCapacity {
            precondition(PhysicalContact.validFingerCapacityRange.contains(fingerCapacity))
        }
        if let handCapacity {
            precondition(PhysicalContact.validHandCapacityRange.contains(handCapacity))
        }
        self.contactID = contactID
        self.kind = kind
        self.shape = shape
        self.depth = depth
        self.fingerCapacity = fingerCapacity
        self.handCapacity = handCapacity
        self.selection = selection
    }

    static func kind(
        _ kind: HoldKind,
        fingerCapacity: Int? = nil,
        selection: ContactSelectionPolicy = .single
    ) -> ContactRequirement {
        .init(kind: kind, fingerCapacity: fingerCapacity, selection: selection)
    }

    static func edge(
        depth: HoldDepth? = nil,
        selection: ContactSelectionPolicy = .single
    ) -> ContactRequirement {
        .init(kind: .edge, depth: depth, selection: selection)
    }

    func strippingExactContactID() -> ContactRequirement {
        ContactRequirement(
            kind: kind,
            shape: shape,
            depth: depth,
            fingerCapacity: fingerCapacity,
            handCapacity: handCapacity,
            selection: selection
        )
    }

    /// A copy of this requirement narrowed to a single-hand selection. A
    /// bilateral prescription resolving down to one hand must drop its
    /// `.bilateralPair` policy so `ContactResolver` accepts the requirement
    /// against the single-hand step.
    var singleHandSelection: ContactRequirement {
        guard selection != .single else { return self }
        return ContactRequirement(
            contactID: contactID,
            kind: kind,
            shape: shape,
            depth: depth,
            fingerCapacity: fingerCapacity,
            handCapacity: handCapacity,
            selection: .single
        )
    }

    /// A copy of this requirement widened to a two-hand paired selection. Used
    /// when a both-hands choice is materialized on a board that fits two hands:
    /// the step resolves to the board's paired left/right holds. An exact
    /// contact pin is instead narrowed to a single selection, because a single
    /// hold cannot form a pair; an already-paired unpinned requirement is
    /// returned unchanged.
    var bilateralSelection: ContactRequirement {
        guard contactID == nil else { return singleHandSelection }
        guard selection != .bilateralPair else { return self }
        return ContactRequirement(
            kind: kind,
            shape: shape,
            depth: depth,
            fingerCapacity: fingerCapacity,
            handCapacity: handCapacity,
            selection: .bilateralPair
        )
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case contactID, kind, shape, depth, fingerCapacity, handCapacity, selection
    }

    init(from decoder: Decoder) throws {
        let rawContainer = try decoder.container(keyedBy: PlanLibraryCodingKey.self)
        let allowedKeys = Set(CodingKeys.allCases.map(\.rawValue))
        if let unknownKey = rawContainer.allKeys.first(where: { !allowedKeys.contains($0.stringValue) }) {
            throw DecodingError.dataCorruptedError(
                forKey: unknownKey,
                in: rawContainer,
                debugDescription: "Unsupported contact requirement field \(unknownKey.stringValue)."
            )
        }

        let container = try decoder.container(keyedBy: CodingKeys.self)
        contactID = try container.decodeIfPresent(String.self, forKey: .contactID)
        kind = try container.decodeIfPresent(HoldKind.self, forKey: .kind)
        shape = try container.decodeIfPresent(HoldShape.self, forKey: .shape)
        depth = try container.decodeIfPresent(HoldDepth.self, forKey: .depth)
        fingerCapacity = try container.decodeIfPresent(Int.self, forKey: .fingerCapacity)
        handCapacity = try container.decodeIfPresent(Int.self, forKey: .handCapacity)
        selection = try container.decode(ContactSelectionPolicy.self, forKey: .selection)

        if let fingerCapacity,
           !PhysicalContact.validFingerCapacityRange.contains(fingerCapacity) {
            throw DecodingError.dataCorruptedError(
                forKey: .fingerCapacity,
                in: container,
                debugDescription: "Contact requirement fingerCapacity must be in \(PhysicalContact.validFingerCapacityRange)."
            )
        }
        if let handCapacity,
           !PhysicalContact.validHandCapacityRange.contains(handCapacity) {
            throw DecodingError.dataCorruptedError(
                forKey: .handCapacity,
                in: container,
                debugDescription: "Contact requirement handCapacity must be in \(PhysicalContact.validHandCapacityRange)."
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(contactID, forKey: .contactID)
        try container.encodeIfPresent(kind, forKey: .kind)
        try container.encodeIfPresent(shape, forKey: .shape)
        try container.encodeIfPresent(depth, forKey: .depth)
        try container.encodeIfPresent(fingerCapacity, forKey: .fingerCapacity)
        try container.encodeIfPresent(handCapacity, forKey: .handCapacity)
        try container.encode(selection, forKey: .selection)
    }
}

struct WorkoutSegmentDefinition: Codable, Hashable {
    let kind: WorkoutSegmentKind
    /// Required for work; must be nil for rest.
    let target: WorkoutSegmentTarget?
    let timing: WorkoutSegmentTiming
    let duration: TimeInterval?

    init(
        kind: WorkoutSegmentKind,
        target: WorkoutSegmentTarget?,
        timing: WorkoutSegmentTiming,
        duration: TimeInterval?
    ) {
        self.kind = kind
        self.target = target
        self.timing = timing
        self.duration = duration
    }

    var contactRequirements: [ContactRequirement] {
        target?.contactRequirements ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case target
        case targets
        case timing
        case duration
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(WorkoutSegmentKind.self, forKey: .kind)
        timing = try container.decode(WorkoutSegmentTiming.self, forKey: .timing)
        duration = try container.decodeIfPresent(TimeInterval.self, forKey: .duration)

        if container.contains(.target) {
            let decoded = try container.decode(WorkoutSegmentTarget.self, forKey: .target)
            switch kind {
            case .work:
                target = decoded
            case .rest:
                throw DecodingError.dataCorruptedError(
                    forKey: .target,
                    in: container,
                    debugDescription: "Rest segments must not define a target."
                )
            }
        } else if container.contains(.targets) {
            // Temporary legacy migration: array form → tagged target.
            let legacy = try container.decode([ContactRequirement].self, forKey: .targets)
            switch kind {
            case .work:
                target = .fromLegacyTargets(legacy)
            case .rest:
                guard legacy.isEmpty else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .targets,
                        in: container,
                        debugDescription: "Rest segments must not define a target."
                    )
                }
                target = nil
            }
        } else {
            switch kind {
            case .work:
                throw DecodingError.dataCorruptedError(
                    forKey: .target,
                    in: container,
                    debugDescription: "Work segments require a target."
                )
            case .rest:
                target = nil
            }
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        try container.encode(timing, forKey: .timing)
        try container.encodeIfPresent(duration, forKey: .duration)
        switch kind {
        case .work:
            guard let target else {
                throw EncodingError.invalidValue(
                    Optional<WorkoutSegmentTarget>.none as Any,
                    EncodingError.Context(
                        codingPath: container.codingPath + [CodingKeys.target],
                        debugDescription: "Work segments require a target."
                    )
                )
            }
            try container.encode(target, forKey: .target)
        case .rest:
            guard target == nil else {
                throw EncodingError.invalidValue(
                    target as Any,
                    EncodingError.Context(
                        codingPath: container.codingPath + [CodingKeys.target],
                        debugDescription: "Rest segments must not define a target."
                    )
                )
            }
        }
    }
}

struct WorkoutStepDefinition: Codable, Hashable {
    let id: String
    let title: String
    let instruction: String
    let accessory: String
    let duration: TimeInterval
    let phase: WorkoutPhase
    let segments: [WorkoutSegmentDefinition]
    let gripType: GripType?
    let fingerConfiguration: FingerConfiguration?
    let activeDuration: TimeInterval?
    let handUse: WorkoutHandUse
    let side: WorkoutSide
    let action: WorkoutAction
    let repetitions: Int?
    let externalLoadKGF: Double?
    let repTargets: [WorkoutRepTarget]
    let restsAfterCompletion: Bool

    init(
        id: String,
        title: String,
        instruction: String,
        accessory: String,
        duration: TimeInterval,
        phase: WorkoutPhase,
        segments: [WorkoutSegmentDefinition] = [],
        gripType: GripType? = nil,
        fingerConfiguration: FingerConfiguration? = nil,
        activeDuration: TimeInterval? = nil,
        handUse: WorkoutHandUse = .double,
        side: WorkoutSide = .both,
        action: WorkoutAction = .hang,
        repetitions: Int? = nil,
        externalLoadKGF: Double? = nil,
        repTargets: [WorkoutRepTarget] = [],
        restsAfterCompletion: Bool = false
    ) {
        self.id = id
        self.title = title
        self.instruction = instruction
        self.accessory = accessory
        self.duration = duration
        self.phase = phase
        self.segments = segments
        self.gripType = gripType
        self.fingerConfiguration = fingerConfiguration
        self.activeDuration = activeDuration
        self.handUse = handUse
        self.side = side
        self.action = action
        self.repetitions = repetitions
        self.externalLoadKGF = externalLoadKGF
        self.repTargets = repTargets
        self.restsAfterCompletion = restsAfterCompletion
    }

    /// Contact requirements prescribed by work segments.
    var workRequirements: [ContactRequirement] {
        segments.flatMap(\.contactRequirements)
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case instruction
        case accessory
        case duration
        case phase
        case targets
        case segments
        case gripType
        case fingerConfiguration
        case activeDuration
        case handUse
        case side
        case action
        case repetitions
        case externalLoadKGF
        case repTargets, restsAfterCompletion
    }

    private static func derivedHandUse(
        from segments: [WorkoutSegmentDefinition]
    ) -> (WorkoutHandUse, WorkoutSide)? {
        let tasks = segments.flatMap { $0.target?.planTasks ?? [] }
        guard !tasks.isEmpty else { return nil }
        guard tasks.allSatisfy({ $0.count == 1 }) else { return (.double, .both) }
        let sides = tasks.compactMap { $0.first?.side }
        if sides.count == tasks.count, Set(sides) == [.left] { return (.single, .left) }
        if sides.count == tasks.count, Set(sides) == [.right] { return (.single, .right) }
        return (.either, .both)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        instruction = try container.decode(String.self, forKey: .instruction)
        accessory = try container.decode(String.self, forKey: .accessory)
        duration = try container.decodeIfPresent(TimeInterval.self, forKey: .duration) ?? 0
        phase = try container.decode(WorkoutPhase.self, forKey: .phase)
        let legacyTargets = try container.decodeIfPresent(
            [ContactRequirement].self,
            forKey: .targets
        ) ?? []
        var decodedSegments = try container.decodeIfPresent(
            [WorkoutSegmentDefinition].self,
            forKey: .segments
        ) ?? []
        // Temporary migration: promote legacy step-level targets onto a work
        // segment when the definition still uses the compact (no segments) form.
        if decodedSegments.isEmpty, phase != .rest, !legacyTargets.isEmpty {
            let timing: WorkoutSegmentTiming
            let segmentDuration: TimeInterval?
            if let activeDuration = try container.decodeIfPresent(
                TimeInterval.self,
                forKey: .activeDuration
            ) {
                timing = .fixed
                segmentDuration = activeDuration
            } else {
                timing = .undefined
                segmentDuration = nil
            }
            decodedSegments = [
                WorkoutSegmentDefinition(
                    kind: .work,
                    target: .fromLegacyTargets(legacyTargets),
                    timing: timing,
                    duration: segmentDuration
                )
            ]
        }
        segments = decodedSegments
        gripType = try container.decodeIfPresent(GripType.self, forKey: .gripType)
        fingerConfiguration = try container.decodeIfPresent(
            FingerConfiguration.self,
            forKey: .fingerConfiguration
        )
        activeDuration = try container.decodeIfPresent(
            TimeInterval.self,
            forKey: .activeDuration
        )
        let derived = Self.derivedHandUse(from: decodedSegments)
        handUse = try container.decodeIfPresent(WorkoutHandUse.self, forKey: .handUse)
            ?? derived?.0 ?? .double
        side = try container.decodeIfPresent(WorkoutSide.self, forKey: .side)
            ?? derived?.1 ?? .both
        action = try container.decodeIfPresent(WorkoutAction.self, forKey: .action) ?? .hang
        repetitions = try container.decodeIfPresent(Int.self, forKey: .repetitions)
        externalLoadKGF = try container.decodeIfPresent(Double.self, forKey: .externalLoadKGF)
        repTargets = try container.decodeIfPresent([WorkoutRepTarget].self, forKey: .repTargets) ?? []
        restsAfterCompletion = try container.decodeIfPresent(Bool.self, forKey: .restsAfterCompletion) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(instruction, forKey: .instruction)
        try container.encode(accessory, forKey: .accessory)
        try container.encode(duration, forKey: .duration)
        try container.encode(phase, forKey: .phase)
        try container.encode(segments, forKey: .segments)
        try container.encodeIfPresent(gripType, forKey: .gripType)
        try container.encodeIfPresent(fingerConfiguration, forKey: .fingerConfiguration)
        try container.encodeIfPresent(activeDuration, forKey: .activeDuration)
        let workSegments = segments.filter { $0.kind == .work }
        if workSegments.isEmpty || !workSegments.allSatisfy({ $0.target?.planTasks != nil }) {
            try container.encode(handUse, forKey: .handUse)
            try container.encode(side, forKey: .side)
        }
        try container.encode(action, forKey: .action)
        try container.encodeIfPresent(repetitions, forKey: .repetitions)
        try container.encodeIfPresent(externalLoadKGF, forKey: .externalLoadKGF)
        if !repTargets.isEmpty { try container.encode(repTargets, forKey: .repTargets) }
        if restsAfterCompletion { try container.encode(true, forKey: .restsAfterCompletion) }
    }
}

extension WorkoutStepDefinition {
    /// Keeps persistence and duplication on the same conversion boundary,
    /// including explicit segment timing and one-segment rest rows.
    static func from(
        _ step: WorkoutStep,
        id: String? = nil,
        title: String? = nil
    ) -> WorkoutStepDefinition {
        WorkoutStepDefinition(
            id: id ?? step.id,
            title: title ?? step.title,
            instruction: step.instruction,
            accessory: step.accessory,
            duration: step.duration,
            phase: step.phase,
            segments: step.segments.map { segment in
                WorkoutSegmentDefinition(
                    kind: segment.kind,
                    target: segment.target,
                    timing: segment.timing,
                    duration: segment.duration
                )
            },
            gripType: step.gripType,
            fingerConfiguration: step.fingerConfiguration,
            activeDuration: step.timedWorkDuration,
            handUse: step.handUse,
            side: step.side,
            action: step.action,
            repetitions: step.repetitions,
            externalLoadKGF: step.externalLoadKGF,
            repTargets: step.repTargets, restsAfterCompletion: step.restsAfterCompletion
        )
    }

    func strippingExactContactIDs() -> WorkoutStepDefinition {
        WorkoutStepDefinition(
            id: id,
            title: title,
            instruction: instruction,
            accessory: accessory,
            duration: duration,
            phase: phase,
            segments: segments.map { segment in
                let strippedTarget: WorkoutSegmentTarget?
                switch segment.target {
                case .selfSelected:
                    strippedTarget = .selfSelected
                case .requirements(let requirements):
                    strippedTarget = .fromLegacyTargets(
                        requirements.map { $0.strippingExactContactID() }
                    )
                case .tasks(let tasks):
                    strippedTarget = .tasks(tasks)
                case nil:
                    strippedTarget = nil
                }
                return WorkoutSegmentDefinition(
                    kind: segment.kind,
                    target: strippedTarget,
                    timing: segment.timing,
                    duration: segment.duration
                )
            },
            gripType: gripType,
            fingerConfiguration: fingerConfiguration,
            activeDuration: activeDuration,
            handUse: handUse,
            side: side,
            action: action,
            repetitions: repetitions,
            externalLoadKGF: externalLoadKGF,
            repTargets: repTargets, restsAfterCompletion: restsAfterCompletion
        )
    }
}

/// A block is deliberately independent of a plan. Common warm-ups and
/// cool-downs can be referenced by many routines, while a plan-specific block
/// can still keep the exact historical step IDs and copy.
struct WorkoutBlockDefinition: Codable, Hashable {
    let id: String
    let title: String
    let steps: [WorkoutStepDefinition]

    init(id: String, title: String = "", steps: [WorkoutStepDefinition]) {
        self.id = id
        self.title = title
        self.steps = steps
    }
}

struct WorkoutBlockReference: Codable, Hashable {
    let blockID: String
    /// Optional IDs let a shared block preserve a routine's historic IDs.
    /// One pattern supplies stems; a complete expanded list supplies exact IDs.
    let stepIDs: [String]
    let repeatCount: Int
    /// Original occurrence labels can vary without duplicating the prescription.
    let stepTitles: [String]

    init(blockID: String, stepIDs: [String] = [], repeatCount: Int = 1, stepTitles: [String] = []) {
        self.blockID = blockID
        self.stepIDs = stepIDs
        self.repeatCount = repeatCount
        self.stepTitles = stepTitles
    }

    private enum CodingKeys: String, CodingKey {
        case blockID
        case stepIDs
        case repeatCount
        case stepTitles
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        blockID = try container.decode(String.self, forKey: .blockID)
        stepIDs = try container.decodeIfPresent([String].self, forKey: .stepIDs) ?? []
        repeatCount = try container.decodeIfPresent(Int.self, forKey: .repeatCount) ?? 1
        stepTitles = try container.decodeIfPresent([String].self, forKey: .stepTitles) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(blockID, forKey: .blockID)
        if !stepIDs.isEmpty {
            try container.encode(stepIDs, forKey: .stepIDs)
        }
        if repeatCount != 1 {
            try container.encode(repeatCount, forKey: .repeatCount)
        }
        if !stepTitles.isEmpty {
            try container.encode(stepTitles, forKey: .stepTitles)
        }
    }

    func resolvedStepID(for step: WorkoutStepDefinition, index: Int, repetition: Int, patternCount: Int) -> String {
        if repeatCount > 1, stepIDs.count == patternCount * repeatCount {
            return stepIDs[repetition * patternCount + index]
        }
        let stem = stepIDs.indices.contains(index) ? stepIDs[index] : step.id
        return repeatCount > 1 ? "\(stem)-\(repetition + 1)" : stem
    }

    func resolvedStepTitle(for step: WorkoutStepDefinition, index: Int, repetition: Int, patternCount: Int) -> String {
        let offset = stepTitles.count == patternCount ? index : repetition * patternCount + index
        return stepTitles.indices.contains(offset) ? stepTitles[offset] : step.title
    }
}

struct PlanDefinition: Codable, Hashable, Identifiable {
    let id: String
    let metadata: PlanMetadata
    let boardID: String?
    let blocks: [WorkoutBlockReference]

    init(
        id: String,
        metadata: PlanMetadata,
        boardID: String?,
        blocks: [WorkoutBlockReference]
    ) {
        self.id = id
        self.metadata = metadata
        self.boardID = boardID
        self.blocks = blocks
    }
}

struct PlanLibraryDefinition: Codable, Hashable {
    let metadata: PlanLibraryMetadata
    let blocks: [WorkoutBlockDefinition]
    let plans: [PlanDefinition]

    init(
        metadata: PlanLibraryMetadata,
        blocks: [WorkoutBlockDefinition],
        plans: [PlanDefinition]
    ) {
        self.metadata = metadata
        self.blocks = blocks
        self.plans = plans
    }

    private enum CodingKeys: String, CodingKey {
        case metadata
        case blocks
        case plans
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        metadata = try container.decode(PlanLibraryMetadata.self, forKey: .metadata)
        blocks = try container.decode([WorkoutBlockDefinition].self, forKey: .blocks)
        plans = try container.decode([PlanDefinition].self, forKey: .plans)
    }

    func validationIssues(availableBoards: [BoardRevision]) -> [PlanValidationIssue] {
        PlanLibraryValidator.issues(for: self, availableBoards: availableBoards)
    }
}

// MARK: - Validation

struct PlanValidationIssue: Codable, Hashable, CustomStringConvertible {
    let path: String
    let message: String

    var description: String {
        "\(path): \(message)"
    }
}

enum PlanLibraryStoreError: LocalizedError {
    case decoding(Error)
    case validationFailed([PlanValidationIssue])
    case missingPlan(String)
    case missingBlock(String)

    var errorDescription: String? {
        switch self {
        case .decoding(let error):
            return "The plan library could not be decoded: \(error.localizedDescription)"
        case .validationFailed(let issues):
            return issues.map(\.description).joined(separator: "\n")
        case .missingPlan(let id):
            return "The plan library does not contain plan \"\(id)\"."
        case .missingBlock(let id):
            return "The plan library does not contain block \"\(id)\"."
        }
    }
}

enum PlanLibraryValidator {
    static func issues(
        for library: PlanLibraryDefinition,
        availableBoards: [BoardRevision]
    ) -> [PlanValidationIssue] {
        var issues: [PlanValidationIssue] = []
        let boardByID = Dictionary(grouping: availableBoards, by: \.id)

        validateLibraryMetadata(library.metadata, issues: &issues)

        var plansReferencingBlockID: [String: [PlanDefinition]] = [:]
        for plan in library.plans {
            for reference in plan.blocks {
                plansReferencingBlockID[reference.blockID, default: []].append(plan)
            }
        }

        var blockByID: [String: WorkoutBlockDefinition] = [:]
        for (index, block) in library.blocks.enumerated() {
            let path = "blocks[\(index)]"
            if blockByID[block.id] != nil {
                issues.append(PlanValidationIssue(path: path, message: "Duplicate block ID \"\(block.id)\"."))
            }
            blockByID[block.id] = block
            validateBlock(
                block,
                path: path,
                plansReferencingBlock: plansReferencingBlockID[block.id, default: []],
                issues: &issues
            )
        }

        var planIDs = Set<String>()
        for (index, plan) in library.plans.enumerated() {
            let path = "plans[\(index)]"
            if !planIDs.insert(plan.id).inserted {
                issues.append(PlanValidationIssue(path: path, message: "Duplicate plan ID \"\(plan.id)\"."))
            }
            validatePlan(
                plan,
                path: path,
                blockByID: blockByID,
                boardByID: boardByID,
                issues: &issues
            )
        }

        if let defaultPlanID = library.metadata.defaultPlanID,
           !planIDs.contains(defaultPlanID) {
            issues.append(PlanValidationIssue(path: "metadata.defaultPlanID", message: "Unknown plan ID \"\(defaultPlanID)\"."))
        }

        return issues
    }

    private static func validateLibraryMetadata(
        _ metadata: PlanLibraryMetadata,
        issues: inout [PlanValidationIssue]
    ) {
        if metadata.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(PlanValidationIssue(path: "metadata.id", message: "Library ID cannot be empty."))
        }
        if metadata.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(PlanValidationIssue(path: "metadata.title", message: "Library title cannot be empty."))
        }
    }

    private static func validateBlock(
        _ block: WorkoutBlockDefinition,
        path: String,
        plansReferencingBlock: [PlanDefinition],
        issues: inout [PlanValidationIssue]
    ) {
        if block.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(PlanValidationIssue(path: "\(path).id", message: "Block ID cannot be empty."))
        }
        if block.steps.isEmpty {
            issues.append(PlanValidationIssue(path: path, message: "A workout block must contain at least one step."))
        }

        var stepIDs = Set<String>()
        for (index, step) in block.steps.enumerated() {
            let stepPath = "\(path).steps[\(index)]"
            if !stepIDs.insert(step.id).inserted {
                issues.append(PlanValidationIssue(path: stepPath, message: "Duplicate step ID \"\(step.id)\" in block."))
            }
            let allowsUntargetedStep = !plansReferencingBlock.isEmpty &&
                plansReferencingBlock.allSatisfy {
                    allowsExplicitSelfSelectedWork(step, in: $0)
                }
            validateStep(
                step,
                path: stepPath,
                allowsUntargetedStep: allowsUntargetedStep,
                issues: &issues
            )
        }
    }

    private static func validateStep(
        _ step: WorkoutStepDefinition,
        path: String,
        allowsUntargetedStep: Bool,
        issues: inout [PlanValidationIssue]
    ) {
        if step.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(PlanValidationIssue(path: "\(path).id", message: "Step ID cannot be empty."))
        }
        if !step.repTargets.allSatisfy(\.isValid) ||
            Set(step.repTargets.map(\.id)).count != step.repTargets.count {
            issues.append(PlanValidationIssue(path: "\(path).repTargets", message: "Repetition targets must have unique IDs and valid positive source counts."))
        }
        if step.restsAfterCompletion && (step.duration <= 0 || step.phase == .rest || step.segments.count > 1 || step.activeDuration != nil) {
            issues.append(PlanValidationIssue(path: "\(path).restsAfterCompletion", message: "Remaining-time recovery requires one source work cycle with a positive duration."))
        }
        if !step.duration.isFinite || step.duration < 0 ||
            (step.duration == 0 && !step.resolvedStep().requiresManualAdvance) {
            issues.append(PlanValidationIssue(path: "\(path).duration", message: "Duration must be finite and greater than zero."))
        }
        if !WorkoutStepSemantics.hasValidHandUseAndSide(step.handUse, step.side) ||
            !WorkoutStepSemantics.hasValidHandUse(
                step.handUse,
                phase: step.phase,
                action: step.action
            ) {
            issues.append(
                PlanValidationIssue(
                    path: "\(path).side",
                    message: "Single-hand steps require a left or right side; either-hand steps require both until session start and cannot be pull work; double-hand steps require both sides."
                )
            )
        }
        if !WorkoutStepSemantics.hasValidActionAndRepetitions(step.action, step.repetitions) {
            issues.append(
                PlanValidationIssue(
                    path: "\(path).repetitions",
                    message: "Loaded lifts require positive repetitions; hangs and isometric pulls cannot define repetitions."
                )
            )
        }
        if !WorkoutStepSemantics.hasValidExternalLoad(step.externalLoadKGF) {
            issues.append(
                PlanValidationIssue(
                    path: "\(path).externalLoadKGF",
                    message: "External load must be finite."
                )
            )
        }
        if let activeDuration = step.activeDuration {
            if !activeDuration.isFinite || activeDuration <= 0 {
                issues.append(PlanValidationIssue(path: "\(path).activeDuration", message: "Active duration must be finite and greater than zero."))
            }
            if activeDuration > step.duration {
                issues.append(PlanValidationIssue(path: "\(path).activeDuration", message: "Active duration cannot exceed total duration."))
            }
            if step.phase != .hang && step.phase != .pull {
                issues.append(PlanValidationIssue(path: "\(path).activeDuration", message: "Active duration is only valid for hang or pull steps."))
            }
        }
        if step.phase != .rest,
           step.phase != .conditioning,
           step.segments.isEmpty,
           !allowsUntargetedStep {
            issues.append(
                PlanValidationIssue(
                    path: "\(path).target",
                    message: "Non-rest steps need at least one target."
                )
            )
        }
        let isCompoundStep = step.segments.count > 1
        for (index, segment) in step.segments.enumerated() {
            let targetPath = "\(path).segments[\(index)].target"
            let timingPath = "\(path).segments[\(index)].timing"
            let durationPath = "\(path).segments[\(index)].duration"
            if segment.kind == .work {
                switch segment.target {
                case .none:
                    issues.append(
                        PlanValidationIssue(
                            path: targetPath,
                            message: "Work segments require a target."
                        )
                    )
                case .selfSelected:
                    if !allowsUntargetedStep {
                        issues.append(
                            PlanValidationIssue(
                                path: targetPath,
                                message: "Work segments require a target."
                            )
                        )
                    }
                case .requirements:
                    break
                case .tasks(let tasks):
                    if tasks.isEmpty && !allowsUntargetedStep {
                        issues.append(
                            PlanValidationIssue(
                                path: targetPath,
                                message: "Work segments require a target."
                            )
                        )
                    }
                }
            }
            if segment.kind == .rest && segment.target != nil {
                issues.append(
                    PlanValidationIssue(
                        path: targetPath,
                        message: "Rest segments must not define a target."
                    )
                )
            }
            if segment.kind == .rest && segment.timing != .fixed
                && !(step.duration == 0 && segment.timing == .undefined) {
                issues.append(
                    PlanValidationIssue(
                        path: timingPath,
                        message: "Rest segments must use fixed timing."
                    )
                )
            }
            switch segment.timing {
            case .fixed:
                if segment.duration == nil {
                    issues.append(
                        PlanValidationIssue(
                            path: durationPath,
                            message: "Fixed segments require a duration."
                        )
                    )
                }
            case .stopwatch, .undefined:
                if segment.kind == .rest && segment.duration == nil && step.duration > 0 {
                    issues.append(
                        PlanValidationIssue(
                            path: durationPath,
                            message: "Fixed and rest segments require a duration."
                        )
                    )
                } else if segment.duration != nil {
                    issues.append(
                        PlanValidationIssue(
                            path: durationPath,
                            message: "Stopwatch and undefined segments must not define a duration."
                        )
                    )
                }
            }
            if let duration = segment.duration {
                if isCompoundStep && segment.timing == .fixed {
                    if !duration.isFinite || duration <= 0 {
                        issues.append(
                            PlanValidationIssue(
                                path: durationPath,
                                message: "Segment duration must be finite and greater than zero."
                            )
                        )
                    }
                } else if !duration.isFinite || duration < 0 {
                    issues.append(
                        PlanValidationIssue(
                            path: durationPath,
                            message: "Segment duration must be finite and non-negative."
                        )
                    )
                }
                if duration > step.duration {
                    issues.append(
                        PlanValidationIssue(
                            path: durationPath,
                            message: "Segment duration cannot exceed total step duration."
                        )
                    )
                }
            }
        }

        if step.segments.count > 1 {
            for (index, segment) in step.segments.enumerated() where segment.timing != .fixed {
                issues.append(
                    PlanValidationIssue(
                        path: "\(path).segments[\(index)].timing",
                        message: "Compound segments must use fixed timing."
                    )
                )
            }
            let durations = step.segments.compactMap(\.duration)
            if durations.count == step.segments.count,
               durations.reduce(0, +) != step.duration {
                issues.append(
                    PlanValidationIssue(
                        path: "\(path).duration",
                        message: "Compound segment durations must equal the total step duration."
                    )
                )
            }
        }
    }

    /// Checks plan metadata, board and block references, expanded identities, and the terminal rest policy.
    private static func validatePlan(
        _ plan: PlanDefinition,
        path: String,
        blockByID: [String: WorkoutBlockDefinition],
        boardByID: [String: [BoardRevision]],
        issues: inout [PlanValidationIssue]
    ) {
        let metadataPath = "\(path).metadata"
        if plan.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(PlanValidationIssue(path: "\(path).id", message: "Plan ID cannot be empty."))
        }
        if plan.metadata.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(PlanValidationIssue(path: "\(metadataPath).title", message: "Plan title cannot be empty."))
        }
        if plan.metadata.provenance != .custom,
           plan.metadata.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(PlanValidationIssue(path: "\(metadataPath).subtitle", message: "Plan subtitle cannot be empty."))
        }
        if plan.metadata.level.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(PlanValidationIssue(path: "\(metadataPath).level", message: "Plan level cannot be empty."))
        }
        if plan.metadata.sourceLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(PlanValidationIssue(path: "\(metadataPath).sourceLabel", message: "Source label cannot be empty."))
        }
        let sourceScheme = plan.metadata.sourceURL?.scheme?.lowercased()
        if plan.metadata.provenance != .custom && sourceScheme != "http" && sourceScheme != "https" {
            issues.append(PlanValidationIssue(path: "\(metadataPath).sourceURL", message: "Source URL must use HTTP or HTTPS."))
        } else if let sourceScheme, sourceScheme != "http" && sourceScheme != "https" {
            issues.append(PlanValidationIssue(path: "\(metadataPath).sourceURL", message: "Source URL must use HTTP or HTTPS."))
        }
        if let boardID = plan.boardID, boardByID[boardID] == nil {
            issues.append(PlanValidationIssue(path: "\(path).boardID", message: "Unknown board ID \"\(boardID)\"."))
        }
        if plan.blocks.isEmpty {
            issues.append(PlanValidationIssue(path: "\(path).blocks", message: "A plan must reference at least one workout block."))
        }

        var expandedStepIDs = Set<String>()
        for (index, reference) in plan.blocks.enumerated() {
            let referencePath = "\(path).blocks[\(index)]"
            guard let block = blockByID[reference.blockID] else {
                issues.append(PlanValidationIssue(path: referencePath, message: "Unknown block ID \"\(reference.blockID)\"."))
                continue
            }
            if reference.repeatCount < 1 {
                issues.append(PlanValidationIssue(path: "\(referencePath).repeatCount", message: "Repeat count must be at least one."))
            }
            let expandedCount = block.steps.count * max(0, reference.repeatCount)
            if !reference.stepIDs.isEmpty && reference.stepIDs.count != block.steps.count && reference.stepIDs.count != expandedCount {
                issues.append(PlanValidationIssue(path: "\(referencePath).stepIDs", message: "Step ID overrides must match one pattern or the complete expanded block."))
            }
            if !reference.stepTitles.isEmpty && reference.stepTitles.count != block.steps.count && reference.stepTitles.count != expandedCount {
                issues.append(PlanValidationIssue(path: "\(referencePath).stepTitles", message: "Step title overrides must match one pattern or the complete expanded block."))
            }
            if Set(reference.stepIDs).count != reference.stepIDs.count {
                issues.append(PlanValidationIssue(path: "\(referencePath).stepIDs", message: "Step ID overrides must be unique."))
            }

            let repetitions = max(0, reference.repeatCount)
            for repetition in 0..<repetitions {
                for (stepIndex, step) in block.steps.enumerated() {
                    let resolvedID = reference.resolvedStepID(
                        for: step, index: stepIndex, repetition: repetition, patternCount: block.steps.count
                    )
                    for expandedID in expandedIDsEmittedByNormalizer(
                        for: step,
                        resolvedID: resolvedID
                    ) {
                        if !expandedStepIDs.insert(expandedID).inserted {
                            issues.append(PlanValidationIssue(path: referencePath, message: "Expanded step ID \"\(expandedID)\" is repeated in the plan."))
                        }
                    }
                    for (segmentIndex, segment) in step.segments.enumerated() {
                        if case .tasks(let tasks) = segment.target {
                            validateTasks(
                                tasks,
                                planBoardID: plan.boardID,
                                stepPath: "\(referencePath).steps[\(stepIndex)].segments[\(segmentIndex)]",
                                boardByID: boardByID,
                                gripType: step.gripType,
                                issues: &issues
                            )
                            continue
                        }
                        let requirements = segment.contactRequirements
                        guard !requirements.isEmpty else { continue }
                        validateTargets(
                            requirements,
                            planBoardID: plan.boardID,
                            stepPath: "\(referencePath).steps[\(stepIndex)].segments[\(segmentIndex)]",
                            boardByID: boardByID,
                            handUse: step.handUse,
                            side: step.side,
                            gripType: step.gripType,
                            issues: &issues
                        )
                    }
                }
            }
        }

        if let index = plan.blocks.indices.last {
            let reference = plan.blocks[index]
            if plan.metadata.provenance != .official,
               reference.repeatCount > 0,
               let block = blockByID[reference.blockID],
               let terminalStep = block.steps.last,
               stepEndsInRestAfterNormalization(terminalStep),
               !(plan.metadata.provenance == .custom && block.steps.count > 1 &&
                 block.steps.contains(where: { $0.phase != .rest })),
               !allowsSourceRequiredTerminalRest(
                    in: plan, terminalStep: terminalStep,
                    resolvedID: reference.resolvedStepID(
                        for: terminalStep, index: block.steps.count - 1,
                        repetition: reference.repeatCount - 1, patternCount: block.steps.count
                    )
               ) {
                issues.append(
                    PlanValidationIssue(
                        path: "\(path).blocks[\(index)].steps[\(block.steps.count - 1)]",
                        message: "A plan cannot end in a rest step."
                    )
                )
            }
        }
    }

    /// Plan IDs whose linked source tells the athlete to choose holds (or
    /// establishes no hold prescription, so inventing one would be unfaithful).
    /// Custom athlete-authored plans may also use `.selfSelected`.
    private static let plansAllowingExplicitSelfSelectedWork: Set<String> = [
        "rptc.seven-three-repeaters",
        "coach.bechtel-three-six-nine",
        "device.zlagboard-sixty-sixty",
        "beastmaker-max-hangs",
        "beastmaker-repeaters",
        "rei-hangboard-training-101",
        "rock-prodigy.original-beginner",
        "rock-prodigy.original-advanced",
        "rock-prodigy.rptc-intermediate",
        "rock-prodigy.pivot-introductory",
        "rock-prodigy.pivot-intermediate"
    ]

    /// Whether catalog validation may accept `.selfSelected` work (or compact
    /// hang rows that materialize as self-selected). Board-agnostic
    /// source-linked plans are no longer exempt merely because `boardID` is nil.
    private static func allowsExplicitSelfSelectedWork(
        _ step: WorkoutStepDefinition,
        in plan: PlanDefinition
    ) -> Bool {
        guard step.phase != .rest, step.phase != .conditioning else { return false }
        if plan.metadata.provenance == .custom {
            return true
        }
        return plansAllowingExplicitSelfSelectedWork.contains(plan.id)
    }

    private static func stepEndsInRestAfterNormalization(_ step: WorkoutStepDefinition) -> Bool {
        if step.segments.count > 1 {
            return step.segments.last?.kind == .rest
        }
        if step.segments.isEmpty,
           let activeDuration = step.activeDuration,
           activeDuration < step.duration {
            return true
        }
        return step.phase == .rest
    }

    /// Megos retains 3 seconds of recovery after every 7-second effort;
    /// Abrahangs retains 50 seconds after every 10-second effort. Preserve
    /// both source-required final rests rather than dropping them to satisfy
    /// the usual end-on-work-step convention.
    private static func allowsSourceRequiredTerminalRest(
        in plan: PlanDefinition,
        terminalStep: WorkoutStepDefinition,
        resolvedID: String
    ) -> Bool {
        // These source tables explicitly retain recovery on their final cycle.
        // Limit the exception to the audited terminal identity and duration.
        let publishedTerminalRests: [String: (id: String, duration: TimeInterval)] = [
            "beastmaker-repeaters": ("beastmaker-repeaters.grip-rest", 180),
            "tension-6-and-10": ("tension-6-and-10.set-4.rest-5", 10),
            "rock-prodigy.pivot-introductory": ("rp-pivot-intro-6-3", 10),
            "rock-prodigy.pivot-intermediate": ("rp-pivot-intermediate-10-5", 5)
        ]
        if let expected = publishedTerminalRests[plan.id],
           plan.metadata.provenance == .adapted,
           resolvedID == expected.id,
           let rest = terminalStep.segments.last,
           rest.kind == .rest, rest.timing == .fixed,
           rest.duration == expected.duration {
            return true
        }
        if plan.id == "research.abrahangs",
           plan.metadata.provenance == .adapted,
           plan.metadata.sourceURL == URL(string: "https://www.youtube.com/watch?v=sBTI9qiH4UE"),
           resolvedID == "abrahangs-grip-6-rep-1",
           terminalStep.duration == 60,
           terminalStep.activeDuration == 10,
           terminalStep.segments.count == 2,
           terminalStep.segments[0].kind == .work,
           terminalStep.segments[0].timing == .fixed,
           terminalStep.segments[0].duration == 10,
           terminalStep.segments[1].kind == .rest,
           terminalStep.segments[1].timing == .fixed,
           terminalStep.segments[1].duration == 50 {
            return true
        }
        guard plan.id == "research.megos-one-arm-7-3",
              plan.metadata.provenance == .adapted,
              plan.metadata.sourceURL == URL(string: "https://www.youtube.com/watch?v=urTeUObQlsg"),
              resolvedID == "megos-7-3-set-6-right-rep-4",
              terminalStep.duration == 10,
              terminalStep.activeDuration == 7,
              terminalStep.segments.count == 2,
              terminalStep.segments[0].kind == .work,
              terminalStep.segments[0].timing == .fixed,
              terminalStep.segments[0].duration == 7,
              terminalStep.segments[1].kind == .rest,
              terminalStep.segments[1].timing == .fixed,
              terminalStep.segments[1].duration == 3 else {
            return false
        }
        return true
    }

    private static func expandedIDsEmittedByNormalizer(
        for step: WorkoutStepDefinition,
        resolvedID: String
    ) -> [String] {
        if step.segments.count > 1 {
            let durations = step.segments.compactMap(\.duration)
            guard step.segments.allSatisfy({ $0.timing == .fixed }),
                  durations.count == step.segments.count,
                  durations.allSatisfy({ $0.isFinite && $0 > 0 }),
                  step.duration.isFinite,
                  step.duration > 0,
                  durations.reduce(0, +) == step.duration else {
                return []
            }
            return step.segments.indices.map { "\(resolvedID).segment-\($0 + 1)" }
        }
        if step.segments.isEmpty,
           let activeDuration = step.activeDuration,
           activeDuration.isFinite,
           step.duration.isFinite,
           activeDuration > 0,
           activeDuration < step.duration {
            return ["\(resolvedID).segment-1", "\(resolvedID).segment-2"]
        }
        return [resolvedID]
    }

    private static func validateTargets(
        _ targets: [ContactRequirement],
        planBoardID: String?,
        stepPath: String,
        boardByID: [String: [BoardRevision]],
        handUse: WorkoutHandUse,
        side: WorkoutSide,
        gripType: GripType?,
        issues: inout [PlanValidationIssue]
    ) {
        guard let planBoardID else { return }
        let boards = boardByID[planBoardID] ?? []

        for (index, target) in targets.enumerated() {
            let targetPath = "\(stepPath).targets[\(index)]"
            let resolvedHandAssignments: [(WorkoutHandUse, WorkoutSide)] = handUse == .either
                ? [(.single, .left), (.single, .right)]
                : [(handUse, side)]
            let resolvableBoards = boards.filter { board in
                resolvedHandAssignments.allSatisfy { assignment in
                    let (assignmentHandUse, assignmentSide) = assignment
                    let step = WorkoutStep(
                        id: "validation", number: 0, title: "Validation",
                        instruction: "", accessory: "", duration: 1, phase: .hang,
                        segments: [
                            WorkoutSegment(
                                kind: .work,
                                target: .fromLegacyTargets([target]),
                                timing: .undefined,
                                duration: nil
                            )
                        ],
                        gripType: gripType,
                        handUse: assignmentHandUse, side: assignmentSide
                    )
                    let resolved = assignmentHandUse == .double && board.isOneHanded
                        ? WorkoutSessionHandResolver.materialized(step, preference: .both, boardIsOneHanded: true)
                        : step
                    return (try? ContactResolver.resolve(resolved.workRequirements, step: resolved, board: board)) != nil
                }
            }
            let isValid = !boards.isEmpty && resolvableBoards.count == boards.count
            if !isValid {
                issues.append(
                    PlanValidationIssue(
                        path: targetPath,
                        message: "The contact requirement cannot resolve on declared board \"\(planBoardID)\"."
                    )
                )
            }
        }
    }

    private static func validateTasks(
        _ tasks: [[PlanHandTarget]],
        planBoardID: String?,
        stepPath: String,
        boardByID: [String: [BoardRevision]],
        gripType: GripType?,
        issues: inout [PlanValidationIssue]
    ) {
        guard let planBoardID, !tasks.isEmpty else { return }
        let boards = boardByID[planBoardID] ?? []
        let step = WorkoutStep(
            id: "validation", number: 0, title: "Validation",
            instruction: "", accessory: "", duration: 1, phase: .hang,
            gripType: gripType
        )
        for (index, task) in tasks.enumerated() {
            if boards.isEmpty || boards.contains(where: {
                (try? ContactResolver.resolve(task, step: step, board: $0)) == nil
            }) {
                issues.append(PlanValidationIssue(
                    path: "\(stepPath).target.tasks[\(index)]",
                    message: "The hand targets cannot resolve together on declared board \"\(planBoardID)\"."
                ))
            }
        }
    }
}

// MARK: - Resolving definitions into the UI model

struct PlanDefinitionResolver {
    let library: PlanLibraryDefinition

    init(
        library: PlanLibraryDefinition,
        availableBoards: [BoardRevision] = BoardCatalog.all
    ) throws {
        let issues = library.validationIssues(availableBoards: availableBoards)
        guard issues.isEmpty else {
            throw PlanLibraryStoreError.validationFailed(issues)
        }
        self.library = library
    }

    func resolveAll() throws -> [TrainingPlan] {
        try library.plans.map(resolve)
    }

    func resolve(_ definition: PlanDefinition) throws -> TrainingPlan {
        guard library.plans.contains(where: { $0.id == definition.id }) else {
            throw PlanLibraryStoreError.missingPlan(definition.id)
        }

        let blocks = Dictionary(uniqueKeysWithValues: library.blocks.map { ($0.id, $0) })
        var steps: [WorkoutStep] = []
        var stepRepeats: [WorkoutStepRepeat] = []
        steps.reserveCapacity(definition.blocks.reduce(0) { count, reference in
            count + (blocks[reference.blockID]?.steps.count ?? 0) * max(0, reference.repeatCount)
        })

        for reference in definition.blocks {
            guard let block = blocks[reference.blockID] else {
                throw PlanLibraryStoreError.missingBlock(reference.blockID)
            }
            let start = steps.count
            var patternTitles: [String] = []
            for repetition in 0..<reference.repeatCount {
                for (stepIndex, stepDefinition) in block.steps.enumerated() {
                    let resolvedID = reference.resolvedStepID(
                        for: stepDefinition, index: stepIndex, repetition: repetition, patternCount: block.steps.count
                    )
                    let title = reference.resolvedStepTitle(
                        for: stepDefinition, index: stepIndex, repetition: repetition, patternCount: block.steps.count
                    )
                    let resolvedStep = stepDefinition.resolvedStep(id: resolvedID, number: steps.count + 1, title: title)
                    let canonicalStep = WorkoutStepNormalizer.materializingImplicitSegments(resolvedStep)
                    for normalizedStep in try WorkoutStepNormalizer.expand(canonicalStep) {
                        steps.append(normalizedStep.withNumber(steps.count + 1))
                    }
                    if repetition == 0 && reference.repeatCount > 1 {
                        // Preview labels come from the authored template. stepTitles
                        // preserves numbered occurrence labels for playback/history.
                        let template = WorkoutStepNormalizer.materializingImplicitSegments(stepDefinition.resolvedStep())
                        patternTitles += try WorkoutStepNormalizer.expand(template).map(\.title)
                    }
                }
            }
            if reference.repeatCount > 1 {
                stepRepeats.append(WorkoutStepRepeat(
                    stepRange: start..<steps.count, repeatCount: reference.repeatCount, patternTitles: patternTitles
                ))
            }
        }

        return TrainingPlan(
            id: definition.id,
            title: definition.metadata.title,
            subtitle: definition.metadata.subtitle,
            level: definition.metadata.level,
            sourceLabel: definition.metadata.sourceLabel,
            sourceURL: definition.metadata.sourceURL,
            provenance: definition.metadata.provenance,
            boardID: definition.boardID,
            steps: steps,
            stepRepeats: stepRepeats
        )
    }

}

extension WorkoutStepDefinition {
    func resolvedStep(id: String? = nil, number: Int = 0, title: String? = nil) -> WorkoutStep {
        WorkoutStep(
            id: id ?? self.id,
            number: number,
            title: title ?? self.title,
            instruction: instruction,
            accessory: accessory,
            duration: duration,
            phase: phase,
            segments: segments.map {
                WorkoutSegment(kind: $0.kind, target: $0.target, timing: $0.timing, duration: $0.duration)
            },
            gripType: gripType,
            fingerConfiguration: fingerConfiguration,
            handUse: handUse,
            side: side,
            action: action,
            repetitions: repetitions,
            externalLoadKGF: externalLoadKGF,
            timedWorkDuration: activeDuration,
            repTargets: repTargets, restsAfterCompletion: restsAfterCompletion
        )
    }
}

struct PlanLibraryStore {
    let definition: PlanLibraryDefinition
    let plans: [TrainingPlan]

    init(
        definition: PlanLibraryDefinition,
        availableBoards: [BoardRevision] = BoardCatalog.all
    ) throws {
        let issues = definition.validationIssues(availableBoards: availableBoards)
        guard issues.isEmpty else {
            throw PlanLibraryStoreError.validationFailed(issues)
        }
        let resolver = try PlanDefinitionResolver(library: definition, availableBoards: availableBoards)
        self.definition = definition
        self.plans = try resolver.resolveAll()
    }

    init(
        data: Data,
        decoder: JSONDecoder = JSONDecoder(),
        availableBoards: [BoardRevision] = BoardCatalog.all
    ) throws {
        let definition: PlanLibraryDefinition
        do {
            definition = try decoder.decode(PlanLibraryDefinition.self, from: data)
        } catch {
            throw PlanLibraryStoreError.decoding(error)
        }
        try self.init(definition: definition, availableBoards: availableBoards)
    }

    init(
        builtInData data: Data,
        decoder: JSONDecoder = JSONDecoder(),
        packageStore: BoardPackageStore = BoardCatalog.packageStore
    ) throws {
        let definition: PlanLibraryDefinition
        do {
            definition = try decoder.decode(PlanLibraryDefinition.self, from: data)
        } catch {
            throw PlanLibraryStoreError.decoding(error)
        }
        try self.init(
            definition: definition,
            availableBoards: packageStore.boards
        )
    }

    func encodedData(prettyPrinted: Bool = false) throws -> Data {
        let encoder = JSONEncoder()
        if prettyPrinted {
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        }
        return try encoder.encode(definition)
    }

    func plan(id: String) -> TrainingPlan? {
        plans.first { $0.id == id }
    }

    static func metadataByPlanID(_ plans: [PlanDefinition]) -> [String: PlanMetadata] {
        plans.reduce(into: [String: PlanMetadata]()) { metadataByID, plan in
            if metadataByID[plan.id] == nil {
                metadataByID[plan.id] = plan.metadata
            }
        }
    }

    static let builtIn: PlanLibraryStore = loadBuiltIn()

    private static func loadBuiltIn() -> PlanLibraryStore {
        let bundles = [Bundle.main, Bundle(for: PlanLibraryBundleToken.self)]
        guard let url = bundles.compactMap({ $0.url(forResource: "PlanLibrary", withExtension: "json") }).first else {
            fatalError("Bundled PlanLibrary.json is missing")
        }
        do {
            return try PlanLibraryStore(builtInData: Data(contentsOf: url))
        } catch {
            fatalError("Bundled plan library failed validation: \(error.localizedDescription)")
        }
    }
}

private final class PlanLibraryBundleToken {}

// MARK: - Plan catalog

/// Runtime callers keep the small `PlanCatalog` API they already use, while
/// the data comes from the checked-in canonical JSON and one validated store.
enum PlanCatalog {
    private static let store = PlanLibraryStore.builtIn

    private static let metadataByID = PlanLibraryStore.metadataByPlanID(store.definition.plans)

    static let all: [TrainingPlan] = store.plans

    static let metoliusEntry = required("metolius.generic-ten-minute.entry")
    static let metoliusIntermediate = required("metolius.generic-ten-minute.intermediate")
    static let metoliusAdvanced = required("metolius.generic-ten-minute.advanced")
    static let metoliusTenMinute = metoliusEntry
    static let maxHangs = required("research.max-hangs")
    static let abrahangs = required("research.abrahangs")

    static func plan(id: String) -> TrainingPlan? {
        store.plan(id: id)
    }

    static func metadata(for id: String) -> PlanMetadata? {
        metadataByID[id]
    }

    private static func required(_ id: String) -> TrainingPlan {
        guard let plan = store.plan(id: id) else {
            fatalError("Built-in plan \(id) is missing")
        }
        return plan
    }
}
