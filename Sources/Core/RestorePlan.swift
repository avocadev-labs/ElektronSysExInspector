import Foundation

/// Where the selected objects of one kind go.
public enum RestoreDestination: Sendable, Hashable {
    /// The slot each dump came from (header object number).
    case originalSlots
    /// Consecutive slots from this zero-based slot, in file order.
    case slots(startingAt: Int)
    /// The unsaved current object (Sounds: consecutive tracks from this zero-based track).
    case workBuffer(startingAt: Int)
    /// Sounds only: the Rytm is in SYSEX RECEIVE › +DRIVE SOUND and files them into the chosen bank's free slots.
    case driveBank(String)

    public var label: String {
        switch self {
        case .originalSlots: "Original slots"
        case .slots(let start): "Slots from \(start + 1)"
        case .workBuffer: "Work buffer"
        case .driveBank(let bank): "+Drive bank \(bank)"
        }
    }
}

/// What sending one item does to the device.
public enum RestoreRisk: Sendable, Hashable {
    /// Replaces a stored project slot. Its current contents are lost unless backed up first.
    case overwritesStoredSlot
    /// Replaces the current unsaved object; the stored slot is untouched until saved on the Rytm.
    case replacesWorkBuffer
    /// The Rytm files the Sound into a free +Drive slot of the chosen bank (manual §14.5.2, confirmed 2026-10-13).
    case addsToDriveBank

    public var label: String {
        switch self {
        case .overwritesStoredSlot: "overwrites stored slot"
        case .replacesWorkBuffer: "replaces unsaved work buffer"
        case .addsToDriveBank: "added to a free +Drive slot"
        }
    }
}

/// One object to send.
public struct RestoreItem: Sendable, Hashable, Identifiable {
    public var id: Int { messageIndex }
    public let messageIndex: Int
    public let source: RytmAddress
    public let summary: String
    /// nil for a +Drive bank receive, where the Rytm chooses the slot.
    public let destination: RytmAddress?
    public let driveBank: String?
    public let risk: RestoreRisk
    /// The exact bytes that go out.
    public let outgoing: [UInt8]

    /// "Pool 017", "+Drive bank C (next free slot)".
    public var destinationLabel: String { destination?.label ?? "+Drive bank \(driveBank ?? "?") (next free slot)" }
    /// Readback is possible only for addresses the request protocol can reach; +Drive slots aren't among them.
    public var readbackAddress: RytmAddress? { destination }
}

/// A message of the file that will not be sent, and why.
public struct ExcludedMessage: Sendable, Hashable, Identifiable {
    public var id: Int { messageIndex }
    public let messageIndex: Int
    public let label: String
    public let reason: String
}

public enum RestorePlanError: Error, Equatable, CustomStringConvertible {
    case nothingSelected
    case destinationNotAllowed(RytmObjectKind, String)
    case outOfRange(RytmObjectKind, needed: Int, available: Int)
    case collision(RytmAddress)
    case invalidBank(String)

    public var description: String {
        switch self {
        case .nothingSelected: "Select at least one object."
        case .destinationNotAllowed(let kind, let reason): "\(kind.plural): \(reason)"
        case .outOfRange(let kind, let needed, let available): "\(kind.plural): \(needed) selected but only \(available) slot(s) from the start slot"
        case .collision(let address): "Two selected objects would both go to \(address.label)."
        case .invalidBank(let bank): "\"\(bank)\" is not a +Drive bank (A–P)."
        }
    }
}

/// Everything that would be sent, and everything that won't, before anything is sent.
public struct RestorePlan: Sendable {
    public let sourceName: String
    public let deviceID: UInt8
    public let items: [RestoreItem]
    public let excluded: [ExcludedMessage]
    public let compatibility: [Finding]
    public let sampleWarnings: [Finding]

    public var overwriteCount: Int { items.filter { $0.risk == .overwritesStoredSlot }.count }
    public var driveItems: [RestoreItem] { items.filter { $0.risk == .addsToDriveBank } }
    public var totalBytes: Int { items.reduce(0) { $0 + $1.outgoing.count } }

    /// Messages a file contains that can be offered for sending: verified dumps with a known OS layout.
    /// - Parameter analysis: the opened file.
    public static func sendableObjects(_ analysis: BackupAnalysis) -> [DecodedObject] {
        analysis.objects.filter { !analysis.messages[$0.messageIndex].hasUnexpectedSize }
    }

    /// Builds the plan. Pure: nothing is sent.
    /// - Parameters:
    ///   - analysis: the opened file.
    ///   - selected: message indices of the objects to send.
    ///   - destinations: per kind; kinds missing here use `.originalSlots`.
    ///   - deviceID: the Rytm's device id.
    /// - Throws: `RestorePlanError` when the selection can't be mapped safely.
    public init(analysis: BackupAnalysis, selected: Set<Int>, destinations: [RytmObjectKind: RestoreDestination], deviceID: UInt8) throws {
        let sendable = Self.sendableObjects(analysis)
        let chosen = sendable.filter { selected.contains($0.messageIndex) }
        guard !chosen.isEmpty else { throw RestorePlanError.nothingSelected }
        var items: [RestoreItem] = []
        for kind in RytmObjectKind.allCases {
            let ofKind = chosen.filter { $0.kind == kind }
            guard !ofKind.isEmpty else { continue }
            items += try Self.items(ofKind, kind: kind, destination: destinations[kind] ?? .originalSlots, analysis: analysis, deviceID: deviceID)
        }
        var seen = Set<RytmAddress>()
        for address in items.compactMap(\.destination) where !seen.insert(address).inserted { throw RestorePlanError.collision(address) }
        sourceName = analysis.metadata.name
        self.deviceID = deviceID
        self.items = items.sorted { $0.messageIndex < $1.messageIndex }
        excluded = Self.excluded(analysis, sendable: Set(sendable.map(\.messageIndex)))
        compatibility = Self.compatibility(analysis)
        let references = SampleDependencyReport(objects: analysis.objects).limited(to: Set(chosen.map(\.messageIndex)))
        sampleWarnings = SampleDependencyReport.warnings(for: references)
    }

    private static func items(
        _ objects: [DecodedObject], kind: RytmObjectKind, destination: RestoreDestination, analysis: BackupAnalysis, deviceID: UInt8
    ) throws -> [RestoreItem] {
        let targets: [(RytmAddress?, String?, RestoreRisk)]
        switch destination {
        case .originalSlots:
            guard objects.allSatisfy({ !$0.workBuffer }) else {
                throw RestorePlanError.destinationNotAllowed(kind, "work-buffer dumps have no original slot; choose slots or the work buffer")
            }
            targets = objects.map { (RytmAddress(kind, $0.number), nil, .overwritesStoredSlot) }
        case .slots(let start):
            let available = kind.projectSlots - start
            guard start >= 0, objects.count <= available else { throw RestorePlanError.outOfRange(kind, needed: objects.count, available: max(0, available)) }
            targets = objects.indices.map { (RytmAddress(kind, start + $0), nil, .overwritesStoredSlot) }
        case .workBuffer(let start):
            let available = kind.workBufferNumbers.count - start
            guard start >= 0, objects.count <= available else { throw RestorePlanError.outOfRange(kind, needed: objects.count, available: max(0, available)) }
            targets = objects.indices.map { (RytmAddress(kind, start + $0, workBuffer: true), nil, .replacesWorkBuffer) }
        case .driveBank(let bank):
            guard kind == .sound else { throw RestorePlanError.destinationNotAllowed(kind, "only Sounds can go to a +Drive bank") }
            guard bank.count == 1, let letter = bank.unicodeScalars.first, ("A"..."P").contains(letter) else { throw RestorePlanError.invalidBank(bank) }
            // The Rytm files received Sounds into free slots whatever the object number says; send them as stored Sounds.
            targets = objects.map { _ in (nil, bank, .addsToDriveBank) }
        }
        return try zip(objects, targets).map { object, target in
            let message = analysis.messages[object.messageIndex]
            let wireAddress = target.0 ?? RytmAddress(.sound, object.workBuffer ? 0 : object.number)
            return RestoreItem(
                messageIndex: object.messageIndex, source: object.address, summary: object.summary, destination: target.0, driveBank: target.1,
                risk: target.2, outgoing: try retargetedDump(message, to: wireAddress, deviceID: deviceID))
        }
    }

    private static func excluded(_ analysis: BackupAnalysis, sendable: Set<Int>) -> [ExcludedMessage] {
        analysis.messages.compactMap { message in
            guard !sendable.contains(message.index) else { return nil }
            let reason: String
            if message.dump == nil {
                reason = "not a Rytm object dump (\(message.typeLabel)); never sent"
            } else if message.check != .verified {
                reason = "fails its check (\(message.check.label)); never sent"
            } else {
                reason = "size \(message.bytes.count) doesn't match a known OS layout; never sent"
            }
            return ExcludedMessage(messageIndex: message.index, label: "#\(message.index + 1) \(message.typeLabel)", reason: reason)
        }
            + analysis.truncated.map { cut in
                ExcludedMessage(messageIndex: -1 - cut.offset, label: "cut-off message at offset \(cut.offset)", reason: "\(cut.reason); never sent")
            }
    }

    private static func compatibility(_ analysis: BackupAnalysis) -> [Finding] {
        analysis.identification.filter { ["Device", "Firmware", "Modwerk", "Other SysEx"].contains($0.title) }
    }
}
