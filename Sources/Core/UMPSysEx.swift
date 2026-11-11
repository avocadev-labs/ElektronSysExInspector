import Foundation

// CoreMIDI's current API (MIDIEventList) carries MIDI 1.0 SysEx as Universal MIDI Packets of message type 3
// ("SysEx7", M2-104-UM §4.4): two 32-bit words, up to 6 data bytes each, with a status nibble that marks
// complete / start / continue / end. F0 and F7 themselves are not transmitted.

/// Splits SysEx messages into SysEx7 UMP words. Pure: no CoreMIDI.
public enum UMPSysExEncoder {
    static let messageType: UInt32 = 0x3

    /// - Parameters:
    ///   - message: a complete F0 … F7 message.
    ///   - group: UMP group 0–15.
    /// - Returns: the UMP words, two per packet.
    public static func words(for message: [UInt8], group: UInt8 = 0) -> [UInt32] {
        let start = message.first == 0xF0 ? 1 : 0
        let end = message.last == 0xF7 ? message.count - 1 : message.count
        let data = start < end ? Array(message[start..<end]) : []
        let chunks = stride(from: 0, to: max(data.count, 1), by: 6).map { Array(data[$0..<min($0 + 6, data.count)]) }
        var words: [UInt32] = []
        words.reserveCapacity(chunks.count * 2)
        for (position, chunk) in chunks.enumerated() {
            let status: UInt32 =
                switch (chunks.count == 1, position) {
                case (true, _): 0x0
                case (false, 0): 0x1
                case (false, chunks.count - 1): 0x3
                default: 0x2
                }
            var bytes = [UInt8](repeating: 0, count: 6)
            for (index, byte) in chunk.enumerated() { bytes[index] = byte & 0x7F }
            words.append(messageType << 28 | UInt32(group & 0x0F) << 24 | status << 20 | UInt32(chunk.count) << 16 | UInt32(bytes[0]) << 8 | UInt32(bytes[1]))
            words.append(UInt32(bytes[2]) << 24 | UInt32(bytes[3]) << 16 | UInt32(bytes[4]) << 8 | UInt32(bytes[5]))
        }
        return words
    }
}

/// Reassembles SysEx7 UMPs into F0 … F7 messages. Other UMP types (clock, notes, MIDI 2.0) are skipped.
public struct UMPSysExAssembler: Sendable {
    public enum Event: Sendable, Equatable {
        case message([UInt8])
        /// A start or continue packet arrived while another message was open, or a continue/end came without a start.
        case broken(reason: String)
    }

    private var open: [UInt8]?

    public init() {}

    /// Feeds UMP words in order.
    /// - Parameter words: the words of one or more packets.
    /// - Returns: completed messages and framing problems, in order.
    public mutating func receive(_ words: [UInt32]) -> [Event] {
        var events: [Event] = []
        var index = 0
        while index < words.count {
            let word = words[index]
            let size = Self.packetSize(messageType: word >> 28)
            defer { index += size }
            guard word >> 28 == UMPSysExEncoder.messageType, index + 1 < words.count else { continue }
            let second = words[index + 1]
            let count = min(Int(word >> 16 & 0x0F), 6)
            let all: [UInt8] = [UInt8(word >> 8 & 0x7F), UInt8(word & 0x7F)] + (0..<4).map { UInt8(second >> (24 - 8 * UInt32($0)) & 0x7F) }
            let data = Array(all.prefix(count))
            switch word >> 20 & 0x0F {
            case 0x0:
                if open != nil { events.append(.broken(reason: "complete packet inside an open message")) }
                open = nil
                events.append(.message([0xF0] + data + [0xF7]))
            case 0x1:
                if open != nil { events.append(.broken(reason: "new message started before the previous one ended")) }
                open = [0xF0] + data
            case 0x2:
                if open == nil { events.append(.broken(reason: "continue packet without a start")) } else { open?.append(contentsOf: data) }
            case 0x3:
                if var message = open {
                    message += data + [0xF7]
                    events.append(.message(message))
                } else {
                    events.append(.broken(reason: "end packet without a start"))
                }
                open = nil
            default:
                continue
            }
        }
        return events
    }

    /// Words per packet by message type (M2-104-UM table 4).
    static func packetSize(messageType: UInt32) -> Int {
        switch messageType {
        case 0x0, 0x1, 0x2, 0x6, 0x7: 1
        case 0x3, 0x4, 0x8, 0x9, 0xA: 2
        case 0xB, 0xC: 3
        default: 4
        }
    }
}
