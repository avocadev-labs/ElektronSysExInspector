import CoreMIDI
import Foundation

/// A SysEx link over one CoreMIDI source/destination pair (USB, or DIN through an interface). Uses the MIDI 1.0
/// event-list API, so SysEx travels as UMP SysEx7 packets built by `UMPSysExEncoder`.
public final class CoreMIDITransport: SysExTransport, @unchecked Sendable {
    public let name: String
    public let isHardware = true
    private let fanout = ReceiveFanout()
    private let assembler = LockedAssembler()
    private let input: MIDIPortRef
    private let output: MIDIPortRef
    private let source: MIDIEndpointRef
    private let destinationID: Int32
    private let destinationName: String

    /// Opens ports on `hub`'s client and starts listening to `source`.
    /// - Parameters:
    ///   - hub: the app's MIDI client.
    ///   - source: where the Rytm's replies come from.
    ///   - destination: where messages go.
    ///   - onBroken: called for SysEx framing problems on input (cut-off messages), on the CoreMIDI thread.
    public init(hub: MIDIClientHub, source: MIDIEndpointInfo, destination: MIDIEndpointInfo, onBroken: @escaping @Sendable (String) -> Void) throws {
        guard let sourceRef = MIDIClientHub.endpoint(source.uniqueID) else { throw MIDIError.endpointMissing(source.name) }
        guard MIDIClientHub.endpoint(destination.uniqueID) != nil else { throw MIDIError.endpointMissing(destination.name) }
        name = "\(destination.name) → / ← \(source.name)"
        destinationID = destination.uniqueID
        destinationName = destination.name
        self.source = sourceRef
        let fanout = fanout
        let assembler = assembler
        var input = MIDIPortRef()
        try check(
            MIDIInputPortCreateWithProtocol(hub.client, "SysEx in" as CFString, ._1_0, &input) { list, _ in
                for event in assembler.receive(Self.words(list)) {
                    switch event {
                    case .message(let message): fanout.dispatch(message)
                    case .broken(let reason): onBroken(reason)
                    }
                }
            }, "MIDIInputPortCreate")
        var output = MIDIPortRef()
        do {
            try check(MIDIOutputPortCreate(hub.client, "SysEx out" as CFString, &output), "MIDIOutputPortCreate")
            try check(MIDIPortConnectSource(input, sourceRef, nil), "MIDIPortConnectSource")
        } catch {
            MIDIPortDispose(input)
            throw error
        }
        self.input = input
        self.output = output
    }

    deinit {
        MIDIPortDisconnectSource(input, source)
        MIDIPortDispose(input)
        MIDIPortDispose(output)
    }

    public func subscribe(_ handler: @escaping @Sendable ([UInt8]) -> Void) -> UUID { fanout.subscribe(handler) }
    public func unsubscribe(_ token: UUID) { fanout.unsubscribe(token) }

    public func send(_ message: [UInt8], pacing: TransferPacing) async throws {
        guard let destination = MIDIClientHub.endpoint(destinationID) else { throw MIDIError.endpointMissing(destinationName) }
        let words = UMPSysExEncoder.words(for: message)
        // Two words carry 6 data bytes; keep chunks on packet boundaries.
        let wordsPerChunk = pacing.chunkSize > 0 ? max(2, pacing.chunkSize / 6 * 2) : words.count
        let groups = stride(from: 0, to: words.count, by: wordsPerChunk).map { Array(words[$0..<min($0 + wordsPerChunk, words.count)]) }
        for (position, group) in groups.enumerated() {
            try Task.checkCancellation()
            try sendEventList(group, to: destination)
            if position < groups.count - 1 { try await Task.sleep(for: pacing.chunkGap(bytes: group.count * 3)) }
        }
    }

    private func sendEventList(_ words: [UInt32], to destination: MIDIEndpointRef) throws {
        try Self.withEventList(words) { MIDISendEventList(output, destination, $0) }
    }

    /// Builds a MIDI 1.0 event list of two-word SysEx7 UMPs and hands it to `body`.
    /// - Parameters:
    ///   - words: UMP words, two per packet.
    ///   - body: sends the list; its status is checked.
    static func withEventList(_ words: [UInt32], _ body: (UnsafePointer<MIDIEventList>) -> OSStatus) throws {
        // Worst case one packet header (timestamp + count) per two-word UMP.
        let size = MemoryLayout<MIDIEventList>.size + words.count * 4 + (words.count / 2 + 1) * 16
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        defer { buffer.deallocate() }
        let list = buffer.bindMemory(to: MIDIEventList.self, capacity: 1)
        var packet: UnsafeMutablePointer<MIDIEventPacket>? = MIDIEventListInit(list, ._1_0)
        for start in stride(from: 0, to: words.count, by: 2) {
            guard let current = packet else { throw MIDIError.eventListFull }
            let pair = Array(words[start..<min(start + 2, words.count)])
            packet = pair.withUnsafeBufferPointer { words in
                words.baseAddress.flatMap { MIDIEventListAdd(list, size, current, 0, words.count, $0) }
            }
        }
        guard packet != nil else { throw MIDIError.eventListFull }
        try check(body(list), "MIDISendEventList")
    }

    /// The UMP words of an event list, packet by packet.
    static func words(_ list: UnsafePointer<MIDIEventList>) -> [UInt32] {
        // Read in place: CoreMIDI packs more than the 64 words the `words` tuple declares (84 seen in the loopback
        // test), so copying `pointee.words` would cut long packets short.
        guard let wordsOffset = MemoryLayout<MIDIEventPacket>.offset(of: \.words) else { return [] }
        var words: [UInt32] = []
        for packet in list.unsafeSequence() {
            let count = Int(packet.pointee.wordCount)
            let start = UnsafeRawPointer(packet).advanced(by: wordsOffset).assumingMemoryBound(to: UInt32.self)
            words += UnsafeBufferPointer(start: start, count: count)
        }
        return words
    }
}

/// The UMP assembler behind a lock: CoreMIDI calls the input block on its own thread.
final class LockedAssembler: @unchecked Sendable {
    private let lock = NSLock()
    private var assembler = UMPSysExAssembler()

    func receive(_ words: [UInt32]) -> [UMPSysExAssembler.Event] { lock.withLock { assembler.receive(words) } }
}
