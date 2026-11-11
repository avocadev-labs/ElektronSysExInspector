import Foundation

/// One Sound record that plays a project sample slot.
public struct SampleReference: Sendable, Hashable, Identifiable {
    public var id: String { "\(messageIndex)-\(track ?? -1)" }
    public let messageIndex: Int
    /// "Sound 017", "Kit 003 track 5".
    public let owner: String
    /// The kit track 0–11, nil for a Sound dump.
    public let track: Int?
    public let soundName: String
    /// The sample slot 1–127 (sound.h `sample_nr`).
    public let sampleNumber: Int
    public let status: SampleStatus
}

public enum SampleStatus: Sendable, Hashable {
    /// The same file's Settings list this slot with a +Drive file.
    case inProjectList(RytmSampleSlot)
    /// The same file's Settings mark this slot as unused: the Sound points at nothing in that project.
    case emptyInProjectList
    /// No Settings dump in the file, so the slot's file can't be looked up.
    case projectListNotIncluded

    public var label: String {
        switch self {
        case .inProjectList(let slot): String(format: "slot listed: +Drive file %08X, %@ bytes", slot.fileHash, slot.fileSize.formatted())
        case .emptyInProjectList: "slot EMPTY in this project's sample list"
        case .projectListNotIncluded: "sample list not in this file"
        }
    }
}

/// Which samples the Sounds and kits in a backup depend on. SysEx object dumps never carry sample audio: a Sound only
/// stores a project sample slot number, and the project's sample list (in Settings) maps it to a +Drive file.
public struct SampleDependencyReport: Sendable {
    public let references: [SampleReference]
    /// The project sample list, when the file has a stored Settings dump.
    public let projectSlots: [Int: RytmSampleSlot]?

    /// - Parameter objects: the verified objects of one file.
    public init(objects: [DecodedObject]) {
        let slots = objects.first { $0.kind == .settings && !$0.workBuffer }?.settings?.sampleSlots
        projectSlots = slots
        references = objects.flatMap { object in Self.references(in: object, slots: slots) }
    }

    private static func references(in object: DecodedObject, slots: [Int: RytmSampleSlot]?) -> [SampleReference] {
        let records = object.soundRecords
        return records.enumerated().compactMap { track, sound in
            guard let number = sound.sampleNumber, !sound.looksEmpty else { return nil }
            let status: SampleStatus =
                if let slots { slots[number].map(SampleStatus.inProjectList) ?? .emptyInProjectList } else { .projectListNotIncluded }
            let isKit = object.kind == .kit
            return SampleReference(
                messageIndex: object.messageIndex, owner: isKit ? "\(object.slotLabel) track \(track + 1)" : object.slotLabel,
                track: isKit ? track : nil, soundName: sound.displayName, sampleNumber: number, status: status)
        }
    }

    /// Distinct sample slots referenced.
    public var sampleNumbers: [Int] { Set(references.map(\.sampleNumber)).sorted() }

    /// References limited to a set of messages (e.g. the objects selected for a restore).
    /// - Parameter messageIndices: the messages to keep.
    public func limited(to messageIndices: Set<Int>) -> [SampleReference] { references.filter { messageIndices.contains($0.messageIndex) } }

    /// What the whole file says about samples, for the inspector.
    public var findings: [Finding] {
        let list = Finding(
            "Project sample list", projectSlots.map { "\($0.count) slot(s) point to a +Drive file" } ?? "Not in this file",
            projectSlots == nil ? .unknown : .confirmed,
            basis:
                "Settings @0x1F, 16 bytes per slot: FFFFFFFF = unused, then +Drive file hash and size + 16 (measured against the +Drive listing). Only file identity, never audio."
        )
        let references =
            references.isEmpty
            ? [Finding("Sample references", "No Sound plays a sample", .confirmed, basis: "Every Sound record has sample_nr 0 (off) or is an empty slot.")]
            : Self.warnings(for: references)
        return [list] + references
    }

    /// The warnings to show before sending the given references to a device.
    /// - Parameter references: the references of the objects about to be sent.
    public static func warnings(for references: [SampleReference]) -> [Finding] {
        guard !references.isEmpty else { return [] }
        let numbers = numberRanges(Set(references.map(\.sampleNumber)).map { $0 - 1 })
        var findings = [
            Finding(
                "Samples", "\(references.count) Sound(s) play sample slot(s) \(numbers)", .confirmed,
                basis:
                    "Read from sound.h `sample_nr` @0x30. The dump holds only the slot number, not the audio. On the Rytm the slot resolves through the destination project's sample list, so the Sound plays whatever that project has in the slot, or nothing."
            )
        ]
        let empty = references.filter { $0.status == .emptyInProjectList }
        if !empty.isEmpty {
            findings.append(
                Finding(
                    "Missing samples", "\(empty.count) reference(s) to slots that are empty in the backup's own project", .confirmed,
                    basis: "The Settings dump in the same file marks these slots unused (first dword FFFFFFFF)."))
        }
        if references.contains(where: { $0.status == .projectListNotIncluded }) {
            findings.append(
                Finding(
                    "Sample check", "Can't confirm the samples exist on the device", .unknown,
                    basis:
                        "The file has no Settings dump, so the sample list (+Drive file per slot) isn't known. Load the samples into the same slots of the destination project (Elektron Transfer) before relying on these Sounds."
                ))
        }
        return findings
    }
}
