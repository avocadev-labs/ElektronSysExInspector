import Foundation

/// A two-way SysEx link to one device: CoreMIDI ports, or the simulator.
public protocol SysExTransport: Sendable {
    /// Shown in logs and manifests, e.g. "Elektron Analog Rytm MKII → / ←".
    var name: String { get }
    /// True when bytes really leave the computer (false for the simulator).
    var isHardware: Bool { get }
    /// Sends one complete F0 … F7 message, chunked as `pacing` says. Returns when the last chunk is handed to the driver.
    func send(_ message: [UInt8], pacing: TransferPacing) async throws
    /// Registers a handler for every complete SysEx message received, called in arrival order on one thread.
    func subscribe(_ handler: @escaping @Sendable ([UInt8]) -> Void) -> UUID
    func unsubscribe(_ token: UUID)
}

/// The transport when no device is chosen: every send fails. Enough for dry runs, which never send.
public struct OfflineTransport: SysExTransport {
    public struct NotConnected: Error, CustomStringConvertible {
        public var description: String { "no MIDI device selected" }
    }

    public let name = "no device"
    public let isHardware = false

    public init() {}

    public func send(_ message: [UInt8], pacing: TransferPacing) async throws { throw NotConnected() }
    public func subscribe(_ handler: @escaping @Sendable ([UInt8]) -> Void) -> UUID { UUID() }
    public func unsubscribe(_ token: UUID) {}
}

/// MIDI link speed. DIN runs at 31,250 baud: 10 bits per byte, so a byte takes 320 µs on the wire.
public enum MIDILink: String, Sendable, CaseIterable, Codable {
    case usb = "USB"
    case din = "DIN"

    /// Time the bytes need on the wire; zero for USB, whose bandwidth is far above any SysEx dump.
    public func wireTime(bytes: Int) -> Duration { self == .din ? .microseconds(bytes * 320) : .zero }
}

/// How fast messages go out and how long to wait for replies.
public struct TransferPacing: Sendable, Hashable, Codable {
    public var link: MIDILink
    /// Pause after each dump sent to the Rytm. 0.25 s dropped 16 of 128 Sounds on the user's unit; 0.75 s delivered all (2026-10-13).
    public var messageGapMS: Int
    /// Pause between request messages (the reply wait comes on top).
    public var requestGapMS: Int
    /// Bytes per driver call; 0 = whole message at once.
    public var chunkSize: Int
    /// Pause between chunks (DIN adds the wire time of the chunk).
    public var chunkGapMS: Int
    public var replyTimeoutMS: Int
    /// Extra attempts after a missing or corrupt reply.
    public var retries: Int

    /// - Parameters: see the stored properties.
    public init(link: MIDILink, messageGapMS: Int, requestGapMS: Int, chunkSize: Int, chunkGapMS: Int, replyTimeoutMS: Int, retries: Int) {
        self.link = link
        self.messageGapMS = messageGapMS
        self.requestGapMS = requestGapMS
        self.chunkSize = chunkSize
        self.chunkGapMS = chunkGapMS
        self.replyTimeoutMS = replyTimeoutMS
        self.retries = retries
    }

    /// The pacing that delivered 128/128 Sounds on the user's Rytm over USB.
    public static let safe = TransferPacing(link: .usb, messageGapMS: 750, requestGapMS: 50, chunkSize: 0, chunkGapMS: 0, replyTimeoutMS: 3000, retries: 1)
    /// For DIN MIDI interfaces with small buffers.
    public static let din = TransferPacing(link: .din, messageGapMS: 750, requestGapMS: 100, chunkSize: 256, chunkGapMS: 10, replyTimeoutMS: 6000, retries: 1)
    /// Tests and the simulator: no pauses.
    public static let immediate = TransferPacing(link: .usb, messageGapMS: 0, requestGapMS: 0, chunkSize: 0, chunkGapMS: 0, replyTimeoutMS: 500, retries: 1)

    /// Chunk boundaries for one message.
    /// - Parameter message: the message to split.
    public func chunks(_ message: [UInt8]) -> [ArraySlice<UInt8>] {
        guard chunkSize > 0, message.count > chunkSize else { return [message[...]] }
        return stride(from: 0, to: message.count, by: chunkSize).map { message[$0..<min($0 + chunkSize, message.count)] }
    }

    /// The pause after a chunk of `bytes` bytes.
    public func chunkGap(bytes: Int) -> Duration { .milliseconds(chunkGapMS) + link.wireTime(bytes: bytes) }

    /// Rough duration of sending `messages` dumps of `bytes` total, for the preview.
    public func estimatedSendTime(messages: Int, bytes: Int) -> Duration {
        .milliseconds(messageGapMS * messages) + link.wireTime(bytes: bytes)
    }
}

/// Fans received messages out to subscribers. Lock-protected because CoreMIDI calls in on its own thread.
public final class ReceiveFanout: @unchecked Sendable {
    private let lock = NSLock()
    private var handlers: [UUID: @Sendable ([UInt8]) -> Void] = [:]

    public init() {}

    public func subscribe(_ handler: @escaping @Sendable ([UInt8]) -> Void) -> UUID {
        let token = UUID()
        lock.withLock { handlers[token] = handler }
        return token
    }

    public func unsubscribe(_ token: UUID) { _ = lock.withLock { handlers.removeValue(forKey: token) } }

    /// Calls every handler, synchronously, so arrival order is kept.
    public func dispatch(_ message: [UInt8]) {
        let current = lock.withLock { Array(handlers.values) }
        for handler in current { handler(message) }
    }
}

/// Received messages in arrival order, with an async wait for the next one. Lock-based (not an actor) so pushes from
/// the CoreMIDI thread can't be reordered by task scheduling.
public final class MessageInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [[UInt8]] = []
    private var waiter: (id: UInt64, continuation: CheckedContinuation<[UInt8]?, Never>)?
    private var nextID: UInt64 = 0

    public init() {}

    public func push(_ message: [UInt8]) {
        let resume: CheckedContinuation<[UInt8]?, Never>? = lock.withLock {
            guard let waiting = waiter else {
                queue.append(message)
                return nil
            }
            waiter = nil
            return waiting.continuation
        }
        resume?.resume(returning: message)
    }

    /// Removes and returns everything queued.
    @discardableResult public func drain() -> [[UInt8]] {
        lock.withLock {
            defer { queue = [] }
            return queue
        }
    }

    /// The next message, or nil after `timeout` or on cancellation.
    /// - Parameter timeout: how long to wait.
    public func next(timeout: Duration) async -> [UInt8]? {
        let id: UInt64? = lock.withLock {
            guard queue.isEmpty else { return nil }
            nextID += 1
            return nextID
        }
        guard let id else { return lock.withLock { queue.removeFirst() } }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let queued: [UInt8]? = lock.withLock {
                    if !queue.isEmpty { return queue.removeFirst() }
                    waiter = (id, continuation)
                    return nil
                }
                if let queued { continuation.resume(returning: queued); return }
                if Task.isCancelled { expire(id); return }
                Task {
                    try? await Task.sleep(for: timeout)
                    self.expire(id)
                }
            }
        } onCancel: {
            expire(id)
        }
    }

    private func expire(_ id: UInt64) {
        let resume: CheckedContinuation<[UInt8]?, Never>? = lock.withLock {
            guard let waiting = waiter, waiting.id == id else { return nil }
            waiter = nil
            return waiting.continuation
        }
        resume?.resume(returning: nil)
    }
}

/// One line of the transfer log.
public struct LogEntry: Sendable, Hashable, Identifiable {
    public enum Level: String, Sendable {
        case info, sent, received, warning, error
    }

    public let id = UUID()
    public let date: Date
    public let level: Level
    public let text: String

    public init(_ level: Level, _ text: String, date: Date = Date()) {
        self.level = level
        self.text = text
        self.date = date
    }

    /// "15:31:28.412 SENT  Sound 017 (201 B)".
    public var line: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return "\(formatter.string(from: date)) \(level.rawValue.uppercased().padding(toLength: 8, withPad: " ", startingAt: 0)) \(text)"
    }
}

/// Progress and log output of a running transfer.
public enum TransferEvent: Sendable {
    case log(LogEntry)
    case progress(phase: String, done: Int, total: Int)
}

public typealias TransferReporter = @Sendable (TransferEvent) -> Void
