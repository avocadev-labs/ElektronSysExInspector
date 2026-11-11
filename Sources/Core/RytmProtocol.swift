import Foundation

// Analog Rytm object SysEx, as libanalogrytm (sysex.h) and rytm-rs define it:
//   F0 00 20 3C 07 <dev> <dump id> <ver hi> <ver lo> <obj nr> <7-bit packed payload> <chk hi> <chk lo> <len hi> <len lo> F7
// chk = sum of the packed payload bytes & 0x3FFF; len = message size − 10. Both are two 7-bit bytes.

/// Protocol constants. Sizes and counts are the documented FW 1.70+ values; nothing here is tunable at runtime.
public enum RytmProtocol {
    public static let elektronID: [UInt8] = [0x00, 0x20, 0x3C]
    /// Product byte of object dumps. libanalogrytm uses it for both MKI and MKII, so it cannot tell them apart.
    public static let rytmProduct: UInt8 = 0x07
    /// Elektron transfer/RPC protocol (+Drive file system), not object data.
    public static let transferProduct: UInt8 = 0x10
    public static let headerSize = 10
    /// Checksum (2) + length (2) + F7.
    public static let trailerSize = 5
    public static let storedDumpBase: UInt8 = 0x52
    public static let workBufferDumpBase: UInt8 = 0x58
    public static let requestBase: UInt8 = 0x62
    public static let workBufferRequestBase: UInt8 = 0x68
    /// AR_SYSEX_DEF_VERSION: the container version every documented dump carries.
    public static let containerVersion: [UInt8] = [0x01, 0x01]
    /// Modwerk core-ar2 layout id in sound/kit spare bytes (research notes, unverified on hardware).
    public static let modwerkLayoutID: [UInt8] = [0x19, 0x2F, 0x03, 0x85]
    /// The +Drive Sound library: 16 banks × 256 Sounds (Elektron manual §10.1, §10.5.2).
    public static let driveBanks = 16
    public static let driveSoundsPerBank = 256
}

/// Object types in AR_TYPE_* order: dump id = 0x52 + type (stored slot) or 0x58 + type (work buffer).
public enum RytmObjectKind: Int, CaseIterable, Sendable, Comparable, Codable {
    case kit, sound, pattern, song, settings, global

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    public var title: String { ["Kit", "Sound", "Pattern", "Song", "Settings", "Global"][rawValue] }
    public var plural: String { ["Kits", "Sounds", "Patterns", "Songs", "Settings", "Globals"][rawValue] }
    /// Stored slots per project (sysex.h AR_NUM_*).
    public var projectSlots: Int { [128, 128, 128, 16, 1, 4][rawValue] }
    /// Whole message size on FW 1.70+ (kit.h/sound.h/… *_SYX_V5_SZ).
    public var messageSize: Int { [2998, 201, 14988, 1506, 2401, 107][rawValue] }
    /// Decoded size on FW 1.70+.
    public var rawSize: Int { [2610, 162, 13101, 1304, 2087, 80][rawValue] }
    /// The 32-bit version word at the start of the decoded object on FW 1.70+ (sound: after the BEEFBACE magic).
    /// Songs have none documented.
    public var layoutVersion: UInt32? { [6, 4, 5, nil, 3, 2][rawValue] }
    /// Every message size seen from a known OS. OS 1.73 settings are 2748 B (layout 4), measured on the user's
    /// WHOLE PROJECT capture; libanalogrytm only documents the 1.70 size.
    public var knownMessageSizes: Set<Int> { self == .settings ? [messageSize, 2748] : [messageSize] }
    public var knownLayoutVersions: Set<UInt32> {
        guard let layoutVersion else { return [] }
        return self == .settings ? [layoutVersion, 4] : [layoutVersion]
    }
    /// Valid object numbers of a stored dump.
    public var storedNumbers: Range<Int> { 0..<projectSlots }
    /// Valid object numbers of a work-buffer dump: a track 0–11 for a Sound, 0 for everything else.
    public var workBufferNumbers: Range<Int> { self == .sound ? 0..<12 : 0..<1 }
}

/// The Rytm's own slot label: kits/sounds 001–128, patterns A01–H16, songs 01–16, globals 1–4.
/// - Parameters:
///   - kind: the object type.
///   - number: zero-based object number from the header.
public func rytmSlotLabel(_ kind: RytmObjectKind, _ number: Int) -> String {
    switch kind {
    case .pattern:
        let bank = Character(UnicodeScalar(UInt8(65 + (number / 16) % 26)))
        return String(format: "%@%02d", String(bank), number % 16 + 1)
    case .song: return String(format: "%02d", number + 1)
    case .global: return "\(number + 1)"
    case .settings: return "—"
    case .kit, .sound: return String(format: "%03d", number + 1)
    }
}

/// Machine names in machine_type order (sound.h AR_SOUND_MACHINE_*).
public let rytmMachineNames = [
    "BD HARD", "BD CLASSIC", "SD HARD", "SD CLASSIC", "RS HARD", "RS CLASSIC", "CP CLASSIC", "BT CLASSIC",
    "XT CLASSIC", "CH CLASSIC", "OH CLASSIC", "CY CLASSIC", "CB CLASSIC", "BD FM", "SD FM", "UT NOISE",
    "UT IMPULSE", "CH METALLIC", "OH METALLIC", "CY METALLIC", "CB METALLIC", "BD PLASTIC", "BD SILKY", "SD NATURAL",
    "HH BASIC", "CY RIDE", "BD SHARP", "DISABLE", "SY DUAL VCO", "SY CHIP", "BD ACOUSTIC", "SD ACOUSTIC",
    "SY RAW", "HH LAB",
]
