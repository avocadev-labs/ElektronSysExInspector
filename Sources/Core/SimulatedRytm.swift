import Foundation

/// An in-memory stand-in for an Analog Rytm, for tests and for trying the app without hardware. It answers documented
/// requests with the dump it holds for that address, stores dumps it receives, and in +DRIVE SOUND receive mode files
/// stored Sound dumps into a bank's free slots. It models the documented protocol only, not the real firmware.
public final class SimulatedRytm: SysExTransport, @unchecked Sendable {
    public struct Faults: Sendable, Hashable {
        /// Ignore every n-th incoming message (models dropped dumps at a too-short gap); 0 = never.
        public var dropEveryNth = 0
        /// Flip a payload bit in replies.
        public var corruptReplies = false
        /// Change one decoded byte when storing (models a device that normalises data), so readback differs.
        public var alterOnStore = false
        public var replyLatency: Duration = .milliseconds(2)

        public init() {}
    }

    public let name = "Simulated Analog Rytm (no hardware)"
    public let isHardware = false
    private let fanout = ReceiveFanout()
    private let lock = NSLock()
    private var objects: [RytmAddress: [UInt8]] = [:]
    private var drive: [String: [[UInt8]]] = [:]
    private var receiveBank: String?
    private var faults: Faults
    private var incoming = 0
    private var received: [[UInt8]] = []

    /// - Parameters:
    ///   - seed: dumps the device starts with (e.g. a WHOLE PROJECT capture); invalid messages are skipped.
    ///   - faults: injected failures.
    public init(seed: [[UInt8]] = [], faults: Faults = Faults()) {
        self.faults = faults
        for bytes in seed { store(bytes) }
    }

    /// Puts the device on SYSEX RECEIVE › +DRIVE SOUND › bank (nil = normal receive).
    public func setDriveReceive(bank: String?) { lock.withLock { receiveBank = bank } }
    public func setFaults(_ next: Faults) { lock.withLock { faults = next } }
    /// Every message the device was sent, requests included.
    public var receivedMessages: [[UInt8]] { lock.withLock { received } }
    public func stored(_ address: RytmAddress) -> [UInt8]? { lock.withLock { objects[address] } }
    public func driveBank(_ bank: String) -> [[UInt8]] { lock.withLock { drive[bank] ?? [] } }
    public var storedCount: Int { lock.withLock { objects.count } }

    public func subscribe(_ handler: @escaping @Sendable ([UInt8]) -> Void) -> UUID { fanout.subscribe(handler) }
    public func unsubscribe(_ token: UUID) { fanout.unsubscribe(token) }

    public func send(_ message: [UInt8], pacing: TransferPacing) async throws {
        let (dropped, latency, corrupt) = lock.withLock {
            incoming += 1
            received.append(message)
            return (faults.dropEveryNth > 0 && incoming % faults.dropEveryNth == 0, faults.replyLatency, faults.corruptReplies)
        }
        guard !dropped else { return }
        let parsed = SysExMessage(FramedMessage(offset: 0, bytes: message), index: 0)
        switch parsed.messageClass {
        case .rytmRequest(let kind, let workBuffer):
            guard message.count == RytmRequest.messageSize, let number = parsed.objectNumber else { return }
            let address = RytmAddress(kind, number, workBuffer: workBuffer)
            guard var reply = lock.withLock({ objects[address] }) else { return }
            if corrupt { reply[RytmProtocol.headerSize + 1] ^= 0x01 }
            reply[5] = message[5]
            let fanout = fanout
            let answer = reply
            Task {
                try? await Task.sleep(for: latency)
                fanout.dispatch(answer)
            }
        case .rytmDump:
            store(message)
        default:
            return
        }
    }

    private func store(_ message: [UInt8]) {
        let parsed = SysExMessage(FramedMessage(offset: 0, bytes: message), index: 0)
        guard parsed.isVerifiedDump, let dump = parsed.dump, let number = parsed.objectNumber else { return }
        let address = RytmAddress(dump.kind, number, workBuffer: dump.workBuffer)
        guard address.isValid else { return }
        lock.withLock {
            if let bank = receiveBank, dump.kind == .sound, !dump.workBuffer {
                if drive[bank, default: []].count < RytmProtocol.driveSoundsPerBank { drive[bank, default: []].append(message) }
                return
            }
            objects[address] = faults.alterOnStore ? Self.altered(message) : message
        }
    }

    /// The same dump with one decoded byte changed and the checksum fixed, so it still verifies.
    static func altered(_ message: [UInt8]) -> [UInt8] {
        var bytes = message
        let index = RytmProtocol.headerSize + 2
        bytes[index] ^= 0x01
        let payload = bytes[RytmProtocol.headerSize..<(bytes.count - RytmProtocol.trailerSize)]
        let checksum = payload.reduce(0) { $0 + Int($1) } & 0x3FFF
        bytes[bytes.count - 5] = UInt8(checksum >> 7)
        bytes[bytes.count - 4] = UInt8(checksum & 0x7F)
        return bytes
    }
}
