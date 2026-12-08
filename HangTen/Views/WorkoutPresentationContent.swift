import SwiftUI

struct InstructionAccessoryCardRow: Equatable {
    enum Kind: Equatable {
        case instruction
        case accessory
    }

    let kind: Kind
    let text: String
}

enum InstructionAccessoryCardContent {
    static func rows(instruction: String, accessory: String) -> [InstructionAccessoryCardRow] {
        [
            row(kind: .instruction, text: instruction),
            row(kind: .accessory, text: accessory)
        ].compactMap { $0 }
    }

    private static func row(
        kind: InstructionAccessoryCardRow.Kind,
        text: String
    ) -> InstructionAccessoryCardRow? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }
        return InstructionAccessoryCardRow(kind: kind, text: trimmed)
    }
}

struct WorkoutCueCardContent: Equatable {
    let rows: [InstructionAccessoryCardRow]
    let title: String
}

enum WorkoutPresentationContent {
    static let portraitTimerLineLimit = 1

    static func title(step: WorkoutStep, isComplete: Bool) -> String {
        isComplete ? "Session complete" : step.title
    }

    /// During rest the card previews the work step from the board cue.
    /// If it has no visible rows, keep the current recovery cue.
    static func cueCardContent(
        step: WorkoutStep,
        upcomingStep: WorkoutStep?,
        countdown: Int,
        isResting: Bool,
        isComplete: Bool
    ) -> WorkoutCueCardContent? {
        guard !isComplete else { return nil }
        func rows(for source: WorkoutStep) -> [InstructionAccessoryCardRow] {
            InstructionAccessoryCardContent.rows(
                instruction: source.instruction,
                accessory: countdown > 0 ? "" : source.accessory
            )
        }

        if isResting, let upcomingStep {
            let previewRows = rows(for: upcomingStep)
            if !previewRows.isEmpty {
                return WorkoutCueCardContent(rows: previewRows, title: "Next")
            }
        }

        let rows = rows(for: step)
        guard !rows.isEmpty else { return nil }
        let title = countdown > 0 ? "Next" : isResting ? "Recovery" : "Instructions"
        return WorkoutCueCardContent(rows: rows, title: title)
    }
}

enum PlanSourcePresentationContent {
    static func label(for plan: TrainingPlan) -> String {
        "Source: \(plan.sourceLabel)"
    }
}

enum WorkoutLabelPresentationContent {
    static func displayLabels(for labels: [String]) -> [String] {
        labels.map { $0 == "warm-up" ? "Warm-up" : $0.replacingOccurrences(of: "-", with: " ").capitalized }
    }
}

enum WorkoutLandscapeControlLayoutPolicy {
    static func usesCompactControls(
        isFirstStart: Bool,
        countdown: Int,
        isComplete: Bool
    ) -> Bool {
        isFirstStart && countdown == 0 && !isComplete
    }
}

struct WorkoutLandscapePreStartPresentation: Equatable {
    let cueCardContent: WorkoutCueCardContent?
    let stopwatchKey: WorkoutActivitySegmentKey?

    static func content(
        for step: WorkoutStep,
        upcomingStep: WorkoutStep? = nil,
        countdown: Int,
        isResting: Bool,
        isComplete: Bool,
        currentStopwatchKey: WorkoutActivitySegmentKey?
    ) -> Self {
        Self(
            cueCardContent: WorkoutPresentationContent.cueCardContent(
                step: step,
                upcomingStep: upcomingStep,
                countdown: countdown,
                isResting: isResting,
                isComplete: isComplete
            ),
            stopwatchKey: countdown == 0 && !isResting && !isComplete
                ? currentStopwatchKey
                : nil
        )
    }
}
