import Foundation

// Field offsets in the decoded (8-bit) object, FW 1.70+ layout, from libanalogrytm sound.h / kit.h / pattern.h and
// rytm-rs song.rs. Only documented fields are read; everything else is left untouched and uninterpreted.

/// A 15-byte ASCIIZ name; nil when the bytes are not printable ASCII.
func rytmName(_ raw: [UInt8], at offset: Int) -> String? {
    guard raw.count >= offset + 15 else { return nil }
    let field = raw[offset..<(offset + 15)].prefix { $0 != 0 }
    guard field.allSatisfy({ (0x20...0x7E).contains($0) }) else { return nil }
    return String(decoding: field, as: UTF8.self).trimmingCharacters(in: .whitespaces)
}

/// Big-endian 32-bit word at `offset`.
func rytmWord32(_ raw: [UInt8], at offset: Int) -> UInt32? {
    guard raw.count >= offset + 4 else { return nil }
    return raw[offset..<(offset + 4)].reduce(0) { $0 << 8 | UInt32($1) }
}

func containsSequence(_ haystack: ArraySlice<UInt8>, _ needle: [UInt8]) -> Bool {
    guard haystack.count >= needle.count else { return false }
    let base = haystack.startIndex
    return (0...(haystack.count - needle.count)).contains { start in
        needle.indices.allSatisfy { haystack[base + start + $0] == needle[$0] }
    }
}

/// A Sound record (162 bytes): a pool/+Drive Sound dump, or one track of a kit.
public struct RytmSound: Sendable, Hashable {
    public static let size = 162
    static let magic: [UInt8] = [0xBE, 0xEF, 0xBA, 0xCE]
    static let nameOffset = 0x0C
    static let machineOffset = 0x7C
    static let sampleOffset = 0x30
    static let spareBytes = 0x6F..<0x7C

    /// The record starts with BE EF BA CE (sound.h `__unknown_arr1`).
    public let hasMagic: Bool
    public let layoutVersion: UInt32?
    public let name: String?
    public let machineID: UInt8?
    /// Project sample slot 1–127 the SMP page plays (sound.h `sample_nr`); nil when off (0). The sample audio itself
    /// is never part of the Sound: the slot points into the project's sample list, which points to a +Drive file.
    public let sampleNumber: Int?
    /// Modwerk core-ar2 layout id found in the sound's spare bytes.
    public let hasModwerkMarker: Bool
    /// FNV-1a of the whole record, for comparing backups.
    public let contentHash: UInt64

    /// - Parameter raw: the 162 decoded bytes.
    public init(raw: ArraySlice<UInt8>) {
        let bytes = Array(raw)
        hasMagic = Array(bytes.prefix(4)) == Self.magic
        layoutVersion = rytmWord32(bytes, at: 4)
        name = rytmName(bytes, at: Self.nameOffset)
        machineID = bytes.count > Self.machineOffset ? bytes[Self.machineOffset] : nil
        let sample = bytes.count > Self.sampleOffset ? Int(bytes[Self.sampleOffset]) : 0
        sampleNumber = (1...127).contains(sample) ? sample : nil
        hasModwerkMarker = bytes.count >= Self.spareBytes.upperBound && containsSequence(bytes[Self.spareBytes], RytmProtocol.modwerkLayoutID)
        contentHash = fnv1a(bytes)
    }

    public var machineName: String {
        guard let machineID else { return "—" }
        return Int(machineID) < rytmMachineNames.count ? rytmMachineNames[Int(machineID)] : String(format: "none (%02X)", machineID)
    }
    /// A blank name and no valid machine id. The Rytm sends unused pool slots this way (observed on the user's
    /// OS 1.73 unit); it is an inference, since no "slot used" flag is documented.
    public var looksEmpty: Bool {
        (name ?? "").isEmpty && (machineID.map { Int($0) >= rytmMachineNames.count } ?? true)
    }
    public var displayName: String {
        if looksEmpty { return "(empty slot)" }
        guard let name, !name.isEmpty else { return "(no name)" }
        return name
    }
}

public struct RytmKit: Sendable, Hashable {
    public static let trackCount = 12
    static let tracksOffset = 0x2E

    public let layoutVersion: UInt32?
    public let name: String?
    /// The 12 track Sounds embedded in the kit, complete with their parameters.
    public let tracks: [RytmSound]

    /// - Parameter raw: the decoded kit.
    public init(raw: [UInt8]) {
        layoutVersion = rytmWord32(raw, at: 0)
        name = rytmName(raw, at: 4)
        tracks = (0..<Self.trackCount).compactMap { track in
            let start = Self.tracksOffset + track * RytmSound.size
            return raw.count >= start + RytmSound.size ? RytmSound(raw: raw[start..<(start + RytmSound.size)]) : nil
        }
    }
    public var hasModwerkMarker: Bool { tracks.contains(where: \.hasModwerkMarker) }
}

public struct RytmPattern: Sendable, Hashable {
    static let tracksOffset = 0x0004
    static let trackSize = 641
    static let trigBitsSize = 112
    static let kitNumberOffset = 0x3325

    public let layoutVersion: UInt32?
    /// Linked kit 0–127; nil when the pattern's kit is not saved (0xFF).
    public let kitNumber: Int?
    /// Tracks (of 13) whose trig bitstream is not all zero.
    public let tracksWithTrigData: Int

    /// - Parameter raw: the decoded pattern.
    public init(raw: [UInt8]) {
        layoutVersion = rytmWord32(raw, at: 0)
        let kit = raw.count > Self.kitNumberOffset ? raw[Self.kitNumberOffset] : 0xFF
        kitNumber = kit < 128 ? Int(kit) : nil
        tracksWithTrigData =
            (0..<13).filter { track in
                let start = Self.tracksOffset + track * Self.trackSize
                guard raw.count >= start + Self.trigBitsSize else { return false }
                return raw[start..<(start + Self.trigBitsSize)].contains { $0 != 0 }
            }.count
    }
}

public struct RytmSong: Sendable, Hashable {
    public let name: String?
    /// - Parameter raw: the decoded song.
    public init(raw: [UInt8]) { name = rytmName(raw, at: 4) }
}

/// One entry of the project's sample list: which +Drive file a sample slot points to.
public struct RytmSampleSlot: Sendable, Hashable {
    /// Slot 1–127, the value a Sound's `sample_nr` holds.
    public let number: Int
    /// +Drive file hash (entry bytes 4–7), the key the Elektron transfer protocol lists files by.
    public let fileHash: UInt32
    /// +Drive file size in bytes (entry bytes 8–11 minus the 16 the slot adds).
    public let fileSize: Int
}

public struct RytmSettings: Sendable, Hashable {
    static let sampleSlotsOffset = 0x1F
    static let sampleSlotSize = 16

    public let layoutVersion: UInt32?
    /// Project tempo (settings.h: value × 120).
    public let projectBPM: Double?
    /// Sample slots that hold a file, by number. settings.h marks unused slots with a first dword of FFFFFFFF; the
    /// hash/size meaning was measured against the +Drive listing (38/38 slots, 2026-10-31).
    public let sampleSlots: [Int: RytmSampleSlot]

    /// - Parameter raw: the decoded settings.
    public init(raw: [UInt8]) {
        layoutVersion = rytmWord32(raw, at: 0)
        projectBPM = raw.count > 5 ? Double(Int(raw[4]) << 8 | Int(raw[5])) / 120 : nil
        var slots: [Int: RytmSampleSlot] = [:]
        for number in 1...127 {
            let start = Self.sampleSlotsOffset + number * Self.sampleSlotSize
            guard let marker = rytmWord32(raw, at: start), marker != 0xFFFF_FFFF,
                let hash = rytmWord32(raw, at: start + 4), let size = rytmWord32(raw, at: start + 8)
            else { continue }
            slots[number] = RytmSampleSlot(number: number, fileHash: hash, fileSize: max(0, Int(size) - 16))
        }
        sampleSlots = slots
    }
}

/// FNV-1a 64-bit.
func fnv1a<S: Sequence>(_ bytes: S) -> UInt64 where S.Element == UInt8 {
    bytes.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01B3 }
}
