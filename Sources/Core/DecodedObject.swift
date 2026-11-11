import Foundation

/// The decoded content of one verified Rytm dump.
public enum ObjectContent: Sendable, Hashable {
    case sound(RytmSound)
    case kit(RytmKit)
    case pattern(RytmPattern)
    case song(RytmSong)
    case settings(RytmSettings)
    /// Global slots are counted and compared, not decoded.
    case global
}

/// A verified Rytm object dump and what it holds.
public struct DecodedObject: Sendable, Hashable, Identifiable {
    public var id: Int { messageIndex }
    public let messageIndex: Int
    public let kind: RytmObjectKind
    /// Work-buffer dump: the unsaved current object, not a stored slot.
    public let workBuffer: Bool
    /// Zero-based object number from the header (slot, or track for a work-buffer Sound).
    public let number: Int
    public let content: ObjectContent
    public let layoutVersion: UInt32?
    public let contentHash: UInt64

    /// - Parameter message: a message; nil unless it is a verified Rytm dump.
    public init?(_ message: SysExMessage) {
        guard message.isVerifiedDump, let dump = message.dump, let number = message.objectNumber else { return nil }
        messageIndex = message.index
        kind = dump.kind
        workBuffer = dump.workBuffer
        self.number = number
        let raw = message.raw
        switch dump.kind {
        case .sound:
            let sound = RytmSound(raw: raw[...])
            content = .sound(sound)
            layoutVersion = sound.layoutVersion
        case .kit:
            content = .kit(RytmKit(raw: raw))
            layoutVersion = rytmWord32(raw, at: 0)
        case .pattern:
            content = .pattern(RytmPattern(raw: raw))
            layoutVersion = rytmWord32(raw, at: 0)
        case .song:
            content = .song(RytmSong(raw: raw))
            layoutVersion = nil
        case .settings:
            content = .settings(RytmSettings(raw: raw))
            layoutVersion = rytmWord32(raw, at: 0)
        case .global:
            content = .global
            layoutVersion = rytmWord32(raw, at: 0)
        }
        contentHash = fnv1a(raw)
    }

    /// "Sound 017", "Pattern B03", "Kit (work buffer)".
    public var slotLabel: String {
        workBuffer ? "\(kind.title) (work buffer\(kind == .sound ? ", track \(number + 1)" : ""))" : "\(kind.title) \(rytmSlotLabel(kind, number))"
    }

    /// One line describing the object, e.g. a Sound or kit name.
    public var summary: String {
        switch content {
        case .sound(let sound): sound.looksEmpty ? sound.displayName : "\(sound.displayName) · \(sound.machineName)"
        case .kit(let kit): kit.name.map { $0.isEmpty ? "(no name)" : $0 } ?? "(unreadable name)"
        case .pattern(let pattern):
            "kit \(pattern.kitNumber.map { String(format: "%03d", $0 + 1) } ?? "not saved") · trig data on \(pattern.tracksWithTrigData)/13 tracks"
        case .song(let song): song.name.map { $0.isEmpty ? "(no name)" : $0 } ?? "(unreadable name)"
        case .settings(let settings): settings.projectBPM.map { String(format: "project BPM %.2f", $0) } ?? "settings"
        case .global: "global slot"
        }
    }

    public var sound: RytmSound? { if case .sound(let sound) = content { sound } else { nil } }
    public var kit: RytmKit? { if case .kit(let kit) = content { kit } else { nil } }
    public var settings: RytmSettings? { if case .settings(let settings) = content { settings } else { nil } }
    /// The slot or work buffer the dump came from.
    public var address: RytmAddress { RytmAddress(kind, number, workBuffer: workBuffer) }
    /// Sound records this object carries: the Sound itself, or a kit's 12 tracks.
    public var soundRecords: [RytmSound] {
        switch content {
        case .sound(let sound): [sound]
        case .kit(let kit): kit.tracks
        default: []
        }
    }
}

/// "1-4, 9, 12-16", 1-based as the Rytm counts slots.
/// - Parameter numbers: zero-based slot numbers.
public func numberRanges(_ numbers: [Int]) -> String {
    var runs: [(first: Int, last: Int)] = []
    for number in Set(numbers).sorted() {
        if let run = runs.last, number == run.last + 1 { runs[runs.count - 1].last = number } else { runs.append((number, number)) }
    }
    return runs.map { $0.first == $0.last ? "\($0.first + 1)" : "\($0.first + 1)–\($0.last + 1)" }.joined(separator: ", ")
}
