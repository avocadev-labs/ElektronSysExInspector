import Foundation

/// Where a Rytm object lives: a stored project slot, or the work buffer (the unsaved current object).
public struct RytmAddress: Sendable, Hashable, Codable, Comparable {
    public let kind: RytmObjectKind
    /// Zero-based slot, or the track 0–11 of a work-buffer Sound.
    public let number: Int
    public let workBuffer: Bool

    /// - Parameters:
    ///   - kind: the object type.
    ///   - number: zero-based slot or work-buffer track.
    ///   - workBuffer: true for the unsaved current object.
    public init(_ kind: RytmObjectKind, _ number: Int, workBuffer: Bool = false) {
        self.kind = kind
        self.number = number
        self.workBuffer = workBuffer
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.workBuffer ? 1 : 0, lhs.kind, lhs.number) < (rhs.workBuffer ? 1 : 0, rhs.kind, rhs.number)
    }

    /// The number is inside the documented range for this kind and buffer.
    public var isValid: Bool { (workBuffer ? kind.workBufferNumbers : kind.storedNumbers).contains(number) }

    /// The dump id a message for this address carries (0x52+type stored, 0x58+type work buffer).
    public var dumpID: UInt8 { (workBuffer ? RytmProtocol.workBufferDumpBase : RytmProtocol.storedDumpBase) + UInt8(kind.rawValue) }
    /// The request id that asks the Rytm for this address (0x62+type stored, 0x68+type work buffer).
    public var requestID: UInt8 { (workBuffer ? RytmProtocol.workBufferRequestBase : RytmProtocol.requestBase) + UInt8(kind.rawValue) }

    /// "Sound 017", "Pattern B03", "Kit (work buffer)", "Sound (work buffer, track 3)".
    public var label: String {
        guard workBuffer else { return kind == .settings ? "Settings" : "\(kind.title) \(rytmSlotLabel(kind, number))" }
        return kind == .sound ? "Sound (work buffer, track \(number + 1))" : "\(kind.title) (work buffer)"
    }

    /// Every stored slot of a kind, in slot order.
    public static func allStored(_ kind: RytmObjectKind) -> [RytmAddress] { kind.storedNumbers.map { RytmAddress(kind, $0) } }

    /// The 405 stored slots WHOLE PROJECT sends, in the order the Rytm sent them in the user's capture
    /// (Untitled-4.syx: kits, sounds, patterns, songs, globals, settings).
    public static var wholeProject: [RytmAddress] {
        [RytmObjectKind.kit, .sound, .pattern, .song, .global, .settings].flatMap(allStored)
    }
}

/// Builds the documented request messages. Requests only ask the Rytm to send data; they don't change it.
public enum RytmRequest {
    /// AR_SYSEX_REQUEST_MSG_SZ.
    public static let messageSize = 15

    /// `F0 00 20 3C 07 <dev> <id> 01 01 <nr> 00 00 00 05 F7` (libanalogrytm sysex.h, `ar_sysex_request`).
    /// - Parameters:
    ///   - address: the object to ask for; must be valid.
    ///   - deviceID: the Rytm's SysEx device id 0–15.
    /// - Returns: the 15-byte request, or nil for an invalid address or device id.
    public static func message(for address: RytmAddress, deviceID: UInt8) -> [UInt8]? {
        guard address.isValid, deviceID < 16 else { return nil }
        return [0xF0] + RytmProtocol.elektronID + [RytmProtocol.rytmProduct, deviceID, address.requestID]
            + RytmProtocol.containerVersion + [UInt8(address.number), 0x00, 0x00, 0x00, 0x05, 0xF7]
    }

    /// True when `message` is a verified dump that answers a request for `address`.
    /// - Parameters:
    ///   - message: a received message.
    ///   - address: the requested object.
    public static func answers(_ message: SysExMessage, _ address: RytmAddress) -> Bool {
        guard let dump = message.dump else { return false }
        return dump.kind == address.kind && dump.workBuffer == address.workBuffer && message.objectNumber == address.number
    }
}

public enum RetargetError: Error, Equatable, CustomStringConvertible {
    case notAVerifiedDump
    case unknownLayout(size: Int)
    case kindMismatch(source: RytmObjectKind, target: RytmObjectKind)
    case invalidAddress(RytmAddress)
    case invalidDeviceID(UInt8)

    public var description: String {
        switch self {
        case .notAVerifiedDump: "only Rytm object dumps that pass checksum and length can be sent"
        case .unknownLayout(let size): "message size \(size) doesn't match a known OS layout"
        case .kindMismatch(let source, let target): "a \(source.title) can't be stored as a \(target.title)"
        case .invalidAddress(let address): "\(address.label) is outside the documented range"
        case .invalidDeviceID(let id): "device id \(id) is outside 0–15"
        }
    }
}

/// The same dump addressed to another slot or the work buffer.
///
/// Only header bytes 5 (device id), 6 (dump id) and 9 (object number) change. The checksum covers the packed payload
/// alone, so the payload and trailer stay byte-identical; the result is re-parsed to prove it still verifies.
/// - Parameters:
///   - message: a verified Rytm dump with a known layout.
///   - address: the destination, of the same kind.
///   - deviceID: the device id to send with.
/// - Returns: the outgoing message bytes.
/// - Throws: `RetargetError` when the dump or the destination isn't sendable.
public func retargetedDump(_ message: SysExMessage, to address: RytmAddress, deviceID: UInt8) throws -> [UInt8] {
    guard message.isVerifiedDump, let dump = message.dump else { throw RetargetError.notAVerifiedDump }
    guard !message.hasUnexpectedSize else { throw RetargetError.unknownLayout(size: message.bytes.count) }
    guard dump.kind == address.kind else { throw RetargetError.kindMismatch(source: dump.kind, target: address.kind) }
    guard address.isValid else { throw RetargetError.invalidAddress(address) }
    guard deviceID < 16 else { throw RetargetError.invalidDeviceID(deviceID) }
    var bytes = message.bytes
    bytes[5] = deviceID
    bytes[6] = address.dumpID
    bytes[9] = UInt8(address.number)
    let check = SysExMessage(FramedMessage(offset: 0, bytes: bytes), index: 0)
    guard check.isVerifiedDump, check.raw == message.raw else { throw RetargetError.notAVerifiedDump }
    return bytes
}
