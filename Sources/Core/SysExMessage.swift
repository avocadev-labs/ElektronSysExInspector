import Foundation

/// Classic hex dump: offset, 16 bytes, ASCII.
/// - Parameters:
///   - bytes: the bytes to show.
///   - limit: bytes shown before "… more".
public func hexDump(_ bytes: [UInt8], limit: Int = 8192) -> String {
    var lines: [String] = []
    for offset in stride(from: 0, to: min(bytes.count, limit), by: 16) {
        let row = bytes[offset..<min(offset + 16, bytes.count)]
        let hex = row.map { String(format: "%02X", $0) }.joined(separator: " ").padding(toLength: 47, withPad: " ", startingAt: 0)
        let ascii = String(row.map { (0x20...0x7E).contains($0) ? Character(UnicodeScalar($0)) : "." })
        lines.append(String(format: "%06X  ", offset) + hex + "  " + ascii)
    }
    if bytes.count > limit { lines.append("… \(bytes.count - limit) more bytes") }
    return lines.joined(separator: "\n")
}

/// The integrity check of one message.
public enum MessageCheck: Sendable, Hashable {
    /// A Rytm dump whose length field and checksum both match.
    case verified
    case badChecksum(stored: Int, computed: Int)
    case badLength(stored: Int, actual: Int)
    /// Not a Rytm object dump: the format defines no check the inspector can run.
    case notApplicable

    public var label: String {
        switch self {
        case .verified: "OK"
        case .badChecksum(let stored, let computed): String(format: "CHECKSUM %04X ≠ %04X", stored, computed)
        case .badLength(let stored, let actual): "LENGTH \(stored) ≠ \(actual)"
        case .notApplicable: "no check defined"
        }
    }
}

/// What a message is, as far as its header proves.
public enum MessageClass: Sendable, Hashable {
    case rytmDump(kind: RytmObjectKind, workBuffer: Bool)
    case rytmRequest(kind: RytmObjectKind, workBuffer: Bool)
    /// Elektron, product 0x07, but an id the documented protocol doesn't list.
    case rytmOther(id: UInt8)
    case elektronOther(product: UInt8)
    case otherManufacturer
}

/// One SysEx message with its parsed header fields. Fields that don't apply stay nil.
public struct SysExMessage: Sendable, Hashable, Identifiable {
    public var id: Int { index }
    public let index: Int
    public let offset: Int
    public let bytes: [UInt8]
    /// "Elektron (00 20 3C)" or the raw manufacturer id.
    public let manufacturer: String
    public let isElektron: Bool
    public let product: UInt8?
    public let deviceID: UInt8?
    public let messageID: UInt8?
    public let containerVersion: [UInt8]?
    public let objectNumber: Int?
    public let messageClass: MessageClass
    public let check: MessageCheck
    /// Decoded payload of a verified dump; empty otherwise.
    public let raw: [UInt8]

    /// - Parameters:
    ///   - framed: the message and its file offset.
    ///   - index: position in the file, zero-based.
    public init(_ framed: FramedMessage, index: Int) {
        let bytes = framed.bytes
        self.index = index
        self.offset = framed.offset
        self.bytes = bytes
        let elektron = bytes.count > 4 && Array(bytes[1...3]) == RytmProtocol.elektronID
        isElektron = elektron
        if elektron {
            manufacturer = "Elektron (00 20 3C)"
        } else if bytes.count > 1 {
            let idLength = bytes[1] == 0 ? min(3, bytes.count - 1) : 1
            manufacturer = bytes[1...idLength].map { String(format: "%02X", $0) }.joined(separator: " ")
        } else {
            manufacturer = "—"
        }
        product = elektron ? bytes[4] : nil
        guard elektron, bytes[4] == RytmProtocol.rytmProduct, bytes.count >= RytmProtocol.headerSize + RytmProtocol.trailerSize else {
            deviceID = nil; messageID = nil; containerVersion = nil; objectNumber = nil
            messageClass = elektron ? .elektronOther(product: bytes[4]) : .otherManufacturer
            check = .notApplicable; raw = []
            return
        }
        let id = bytes[6]
        deviceID = bytes[5]
        messageID = id
        containerVersion = [bytes[7], bytes[8]]
        objectNumber = Int(bytes[9])
        messageClass = Self.classify(id)
        guard case .rytmDump = messageClass else { check = .notApplicable; raw = []; return }
        check = Self.verify(bytes)
        raw = check == .verified ? decodeSevenBit(bytes[RytmProtocol.headerSize..<(bytes.count - RytmProtocol.trailerSize)]) : []
    }

    private static func classify(_ id: UInt8) -> MessageClass {
        // Each base is followed by the six object types, in AR_TYPE_* order.
        let bases: [(base: UInt8, request: Bool, workBuffer: Bool)] = [
            (RytmProtocol.storedDumpBase, false, false), (RytmProtocol.workBufferDumpBase, false, true),
            (RytmProtocol.requestBase, true, false), (RytmProtocol.workBufferRequestBase, true, true),
        ]
        for entry in bases where id >= entry.base {
            guard let kind = RytmObjectKind(rawValue: Int(id - entry.base)) else { continue }
            return entry.request ? .rytmRequest(kind: kind, workBuffer: entry.workBuffer) : .rytmDump(kind: kind, workBuffer: entry.workBuffer)
        }
        return .rytmOther(id: id)
    }

    private static func verify(_ bytes: [UInt8]) -> MessageCheck {
        let count = bytes.count
        let storedChecksum = word14(bytes[count - 5], bytes[count - 4])
        let storedLength = word14(bytes[count - 3], bytes[count - 2])
        let computed = bytes[RytmProtocol.headerSize..<(count - RytmProtocol.trailerSize)].reduce(0) { $0 + Int($1) } & 0x3FFF
        if storedLength != count - RytmProtocol.headerSize { return .badLength(stored: storedLength, actual: count - RytmProtocol.headerSize) }
        if storedChecksum != computed { return .badChecksum(stored: storedChecksum, computed: computed) }
        return .verified
    }

    private static func word14(_ hi: UInt8, _ lo: UInt8) -> Int { Int(hi & 0x7F) << 7 | Int(lo & 0x7F) }

    /// The dump's kind and buffer, if this is a Rytm object dump.
    public var dump: (kind: RytmObjectKind, workBuffer: Bool)? {
        if case .rytmDump(let kind, let workBuffer) = messageClass { return (kind, workBuffer) }
        return nil
    }
    public var isVerifiedDump: Bool { dump != nil && check == .verified }
    public var packedPayloadSize: Int { max(0, bytes.count - RytmProtocol.headerSize - RytmProtocol.trailerSize) }
    /// The size differs from the FW 1.70+ layout (another OS, or not what the docs describe).
    public var hasUnexpectedSize: Bool { dump.map { !$0.kind.knownMessageSizes.contains(bytes.count) } ?? false }
    public var headerHex: String { bytes.prefix(RytmProtocol.headerSize).map { String(format: "%02X", $0) }.joined(separator: " ") }

    /// "Sound dump (stored)", "Kit request (work buffer)", "Elektron product 0x0C".
    public var typeLabel: String {
        switch messageClass {
        case .rytmDump(let kind, let workBuffer): "\(kind.title) dump\(workBuffer ? " (work buffer)" : "")"
        case .rytmRequest(let kind, let workBuffer): "\(kind.title) request\(workBuffer ? " (work buffer)" : "")"
        case .rytmOther(let id): String(format: "Rytm message id %02X (undocumented)", id)
        case .elektronOther(let product): String(format: "Elektron product %02X (not decoded)", product)
        case .otherManufacturer: "Other manufacturer (not decoded)"
        }
    }
}
