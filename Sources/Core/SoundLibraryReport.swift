import Foundation

/// What the file's Sound dumps and kit tracks say about the Sound Pool and the +Drive Sound library.
///
/// Facts this rests on:
/// - A Sound dump's only position field is the 7-bit object number (0–127). No bank letter or +Drive slot is
///   documented in the 162-byte record (sound.h), so a .syx cannot prove which +Drive bank a Sound came from.
/// - SYSEX SEND › ALL SOUNDS / WHOLE PROJECT send the active project's 128-slot Sound Pool (manual §13.5.1, §10.1).
/// - SOUND MANAGER › SEND SYSEX can send selected Sounds from the pool or the +Drive (manual §10.5.2).
public struct SoundLibraryReport: Sendable {
    /// How the stored Sound dumps are laid out.
    public enum Shape: Sendable, Hashable {
        case none
        case single
        /// Distinct numbers 0–127: the layout of a project Sound Pool, `slots` of 128.
        case poolShaped(slots: Int)
        /// Repeated object numbers: several sends concatenated, or a Sound Manager send.
        case repeatedNumbers(total: Int, distinct: Int)
    }

    public let storedSounds: [DecodedObject]
    public let workBufferSounds: [DecodedObject]
    public let kits: [DecodedObject]
    public let shape: Shape

    public var usedSounds: [DecodedObject] { storedSounds.filter { $0.sound?.looksEmpty == false } }
    public var emptySlots: Int { storedSounds.count - usedSounds.count }
    /// Track Sounds embedded in kits (12 per kit), with names.
    public var kitTrackSounds: Int { kits.reduce(0) { $0 + ($1.kit?.tracks.count ?? 0) } }

    /// - Parameter objects: every verified dump in the file.
    public init(objects: [DecodedObject]) {
        storedSounds = objects.filter { $0.kind == .sound && !$0.workBuffer }
        workBufferSounds = objects.filter { $0.kind == .sound && $0.workBuffer }
        kits = objects.filter { $0.kind == .kit }
        let distinct = Set(storedSounds.map(\.number)).count
        switch storedSounds.count {
        case 0: shape = .none
        case 1: shape = .single
        case distinct: shape = .poolShaped(slots: distinct)
        default: shape = .repeatedNumbers(total: storedSounds.count, distinct: distinct)
        }
    }

    /// The answers to "what Sound data is in this file", one finding per question.
    public var answers: [Finding] {
        [allBanks, oneBank, projectSounds, soundPool, kitSounds]
    }

    private static let bankBasis = "A Sound dump stores no +Drive bank letter or slot: its only position is the object number 0–127."

    private var allBanks: Finding {
        switch shape {
        case .none:
            return Finding("All 16 Sound Banks (A–P)", "No", .confirmed, basis: "The file holds no stored Sound dumps.")
        case .single, .poolShaped:
            return Finding(
                "All 16 Sound Banks (A–P)", "No evidence", .inferred,
                basis:
                    "\(storedSounds.count) Sound(s) laid out as a 128-slot pool. \(Self.bankBasis) Proving all 16 banks (up to 4,096 Sounds) from SysEx is not possible."
            )
        case .repeatedNumbers(let total, _):
            return Finding(
                "All 16 Sound Banks (A–P)", "Cannot be determined", .unknown,
                basis: "\(total) Sounds with repeated object numbers. \(Self.bankBasis)")
        }
    }

    private var oneBank: Finding {
        switch shape {
        case .none: Finding("Only one Sound Bank", "No", .confirmed, basis: "No stored Sound dumps.")
        default: Finding("Only one Sound Bank", "Cannot be determined", .unknown, basis: Self.bankBasis)
        }
    }

    private var projectSounds: Finding {
        guard !kits.isEmpty else {
            return Finding(
                "Sounds used by a project's kits", "No kits in file", .confirmed,
                basis: "Which Sounds a project uses lives in its kits; this file has no kit dumps.")
        }
        return Finding(
            "Sounds used by a project's kits", "\(kitTrackSounds) track Sounds in \(kits.count) kit(s)", .confirmed,
            basis: "Each kit dump embeds its 12 track Sounds in full (kit.h tracks[12]).")
    }

    private var soundPool: Finding {
        switch shape {
        case .none:
            return Finding("A project's Sound Pool", "No", .confirmed, basis: "No stored Sound dumps.")
        case .single:
            return Finding(
                "A project's Sound Pool", "One Sound (slot \(rytmSlotLabel(.sound, storedSounds[0].number)))", .unknown,
                basis: "A single Sound dump may come from the pool or from the Sound Manager; the dump doesn't say which.")
        case .poolShaped(let slots):
            let complete = slots == RytmObjectKind.sound.projectSlots
            return Finding(
                "A project's Sound Pool", complete ? "Complete: 128/128 slots" : "Partial: \(slots)/128 slots", .inferred,
                basis:
                    "Distinct object numbers 0–127, as SYSEX SEND › ALL SOUNDS / WHOLE PROJECT sends the pool. \(usedSounds.count) slots hold a Sound, \(emptySlots) are empty (still backed up). A Sound Manager send could look the same."
            )
        case .repeatedNumbers(let total, let distinct):
            return Finding(
                "A project's Sound Pool", "Not a single pool", .inferred,
                basis: "\(total) Sounds share \(distinct) object numbers: several pool dumps concatenated, or Sounds sent from the Sound Manager.")
        }
    }

    private var kitSounds: Finding {
        kits.isEmpty
            ? Finding("Kits with Sound parameter data", "No", .confirmed, basis: "No kit dumps in the file.")
            : Finding(
                "Kits with Sound parameter data", "Yes: \(kits.count) kit(s) × 12 tracks", .confirmed,
                basis: "Kit dumps carry each track's full 162-byte Sound record (name, machine, all parameters).")
    }
}
