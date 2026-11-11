import Foundation

/// One F0…F7 message as it sits in the file.
public struct FramedMessage: Sendable, Hashable {
    /// Position of the F0 byte in the file.
    public let offset: Int
    public let bytes: [UInt8]
}

/// A message that started with F0 but never reached its F7.
public struct TruncatedMessage: Sendable, Hashable {
    public let offset: Int
    public let length: Int
    public let reason: String
}

/// A .syx file split into messages. The input bytes are only read.
public struct SysExFile: Sendable {
    public let messages: [FramedMessage]
    public let truncated: [TruncatedMessage]
    /// Bytes outside any F0…F7 (padding, junk, real-time bytes): counted, never interpreted.
    public let strayBytes: Int

    /// Splits `data` into SysEx messages following MIDI 1.0 framing.
    /// - Parameter data: the whole file.
    public init(data: [UInt8]) {
        var messages: [FramedMessage] = []
        var truncated: [TruncatedMessage] = []
        var stray = 0
        var start: Int?
        for (index, byte) in data.enumerated() {
            switch byte {
            case 0xF0:
                if let open = start {
                    truncated.append(TruncatedMessage(offset: open, length: index - open, reason: "a new F0 started before F7"))
                }
                start = index
            case 0xF7:
                if let open = start {
                    messages.append(FramedMessage(offset: open, bytes: Array(data[open...index])))
                    start = nil
                } else {
                    stray += 1
                }
            case 0xF8...0xFF:
                // Real-time bytes may be interleaved with SysEx on the wire; they are not part of the message.
                stray += 1
            case 0x80...0xEF:
                if let open = start {
                    truncated.append(TruncatedMessage(offset: open, length: index - open, reason: String(format: "status byte %02X before F7", byte)))
                    start = nil
                }
                stray += 1
            default:
                if start == nil { stray += 1 }
            }
        }
        if let open = start {
            truncated.append(TruncatedMessage(offset: open, length: data.count - open, reason: "the file ends before F7"))
        }
        self.messages = messages
        self.truncated = truncated
        self.strayBytes = stray
    }
}

/// Decodes Elektron's 7-bit packing: each group is one MSB byte followed by up to 7 data bytes,
/// where bit 6 of the MSB byte belongs to the first data byte (libanalogrytm `ar_sysex_to_raw`).
/// - Parameter packed: the packed payload (no header, no trailer).
/// - Returns: the raw 8-bit bytes.
public func decodeSevenBit<C: Collection>(_ packed: C) -> [UInt8] where C.Element == UInt8 {
    var raw: [UInt8] = []
    raw.reserveCapacity(packed.count * 7 / 8)
    var msbs: UInt8 = 0
    for (position, byte) in packed.enumerated() {
        let slot = position % 8
        if slot == 0 {
            msbs = byte
        } else {
            raw.append((byte & 0x7F) | ((msbs << slot) & 0x80))
        }
    }
    return raw
}
