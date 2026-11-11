import Foundation

/// The four answers the inspector can give about a backup's scope.
public enum BackupVerdict: String, Sendable, CaseIterable {
    case completeSoundLibrary = "Complete Sound Library backup"
    case partialSoundLibrary = "Partial Sound Library backup"
    case projectSpecific = "Project-specific backup"
    case unknown = "Unknown / insufficient evidence"
}

/// The verdict, a one-line description of what the file is, and the reasons.
///
/// "Complete" is only ever said when every documented slot is present exactly once in verified messages.
/// A Complete Sound Library is never claimed: Sound dumps carry no +Drive bank/slot, so no .syx can prove it.
public struct BackupAssessment: Sendable {
    public let verdict: BackupVerdict
    /// What the file is, e.g. "Sound Pool of one project: 128/128 slots".
    public let scope: String
    public let certainty: Certainty
    public let completeProject: Bool
    public let reasons: [String]

    /// - Parameters:
    ///   - inventory: stored-slot inventory per kind.
    ///   - sounds: the Sound report.
    ///   - failedDumps: dumps whose checksum or length failed.
    ///   - truncated: messages cut off before F7.
    ///   - workBufferOnly: every verified dump is a work-buffer dump.
    public init(inventory: [KindInventory], sounds: SoundLibraryReport, failedDumps: Int, truncated: Int, workBufferOnly: Bool) {
        var reasons: [String] = []
        let damaged = failedDumps > 0 || truncated > 0
        if failedDumps > 0 { reasons.append("\(failedDumps) dump(s) failed the checksum or length check and are not counted.") }
        if truncated > 0 { reasons.append("\(truncated) message(s) were cut off before F7.") }
        let present = inventory.filter(\.isPresent)
        let projectKinds = present.filter { $0.kind != .sound }
        let allComplete = inventory.allSatisfy(\.isComplete)
        completeProject = allComplete && !damaged
        if present.contains(where: { $0.kind == .sound }) {
            reasons.append("Sound dumps carry no +Drive bank or slot, so a complete Sound Library can't be proven from SysEx.")
        }
        let total = inventory.reduce(0) { $0 + $1.kind.projectSlots }

        if present.isEmpty {
            verdict = .unknown
            certainty = .unknown
            scope = workBufferOnly && !damaged ? "Work-buffer dumps only, no stored slots" : "No verified stored Rytm objects"
            if workBufferOnly { reasons.append("Work-buffer dumps hold the current, possibly unsaved objects, not project slots.") }
        } else if completeProject {
            verdict = .projectSpecific
            certainty = .confirmed
            scope = "Complete project: all \(total) slots present once"
            reasons.append(
                "128 kits, 128 Sounds, 128 patterns, 16 songs, 1 settings and 4 globals, as WHOLE PROJECT sends them (manual §13.5.1, sysex.h AR_NUM_*).")
            reasons.append("The project's name isn't stored in SysEx.")
        } else if present.count == 1, let only = present.first, only.messages == 1, only.kind != .sound {
            verdict = .projectSpecific
            certainty = .confirmed
            scope = "A single \(only.kind.title.lowercased()) dump"
            reasons.append("One stored \(only.kind.title.lowercased()) (SYSEX SEND › \(only.kind.title.uppercased())), not a full project.")
        } else if !projectKinds.isEmpty {
            verdict = .projectSpecific
            certainty = .confirmed
            scope = "Partial project: " + present.map { "\($0.kind.plural.lowercased()) \($0.uniqueSlots)/\($0.kind.projectSlots)" }.joined(separator: ", ")
            for kind in present where !kind.missingSlots.isEmpty {
                reasons.append("\(kind.kind.plural) missing: \(numberRanges(kind.missingSlots)).")
            }
            for kind in present where !kind.duplicateSlots.isEmpty {
                reasons.append("\(kind.kind.plural) sent more than once: \(numberRanges(kind.duplicateSlots)).")
            }
        } else {
            switch sounds.shape {
            case .poolShaped(let slots) where slots > 1:
                verdict = .projectSpecific
                certainty = .inferred
                scope = slots == 128 ? "Sound Pool of one project: 128/128 slots" : "Part of one project's Sound Pool: \(slots)/128 slots"
                reasons.append("Sounds only, with distinct numbers 0–127: the layout of SYSEX SEND › ALL SOUNDS (the active project's pool).")
                reasons.append(
                    "\(sounds.usedSounds.count) slots hold a Sound, \(sounds.emptySlots) are empty. Empty slots are part of the backup, not missing data.")
            case .repeatedNumbers(let count, let distinct):
                verdict = .partialSoundLibrary
                certainty = .inferred
                scope = "\(count) Sounds with repeated numbers (\(distinct) distinct)"
                reasons.append(
                    "More Sounds than one pool can hold at distinct numbers: consistent with a Sound Manager send from the +Drive, or several pool dumps in one file."
                )
            default:
                verdict = .unknown
                certainty = .unknown
                scope = "A single Sound"
                reasons.append("One Sound dump can't show whether it came from the pool or the +Drive library.")
            }
        }
        if damaged && verdict != .unknown { reasons.insert("The file is damaged; the verdict covers only the verified messages.", at: 0) }
        self.reasons = reasons
    }
}
