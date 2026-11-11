import Foundation

/// The outcome of requesting a list of objects from the Rytm.
public struct FetchResult: Sendable {
    /// Verified replies in request order.
    public let received: [(address: RytmAddress, message: SysExMessage)]
    /// Addresses with no verified reply, and why.
    public let missing: [(address: RytmAddress, reason: String)]
    public let cancelled: Bool

    /// The replies numbered 0, 1, 2… in arrival order, as they would sit in a saved file.
    public var messages: [SysExMessage] {
        received.enumerated().map { SysExMessage(FramedMessage(offset: 0, bytes: $1.message.bytes), index: $0) }
    }
    public var isComplete: Bool { missing.isEmpty && !cancelled }
    public func message(for address: RytmAddress) -> SysExMessage? { received.first { $0.address == address }?.message }
}

/// How the readback of one sent object compared.
public enum ReadbackResult: Sendable, Hashable {
    /// The Rytm returned exactly the decoded bytes that were sent.
    case identical
    case differs(bytes: Int, firstOffset: Int)
    case noReply(String)

    public var label: String {
        switch self {
        case .identical: "readback identical"
        case .differs(let bytes, let offset): String(format: "readback DIFFERS in %d byte(s), first at 0x%04X", bytes, offset)
        case .noReply(let reason): "no readback: \(reason)"
        }
    }
}

/// Whether one dump left the app. `.sent` only means the driver accepted the bytes, not that the Rytm stored them.
public enum SendStatus: Sendable, Hashable {
    case sent
    case failed(String)
    case skipped(String)
}

/// Requests, sends and reads back Rytm objects over a transport. Only builds messages through `RytmRequest` and
/// `retargetedDump`, so nothing undocumented or unverified can be sent.
public struct TransferEngine: Sendable {
    public let transport: SysExTransport
    public let pacing: TransferPacing
    public let deviceID: UInt8
    let report: TransferReporter

    /// - Parameters:
    ///   - transport: the link to the device.
    ///   - pacing: gaps, chunking and timeouts.
    ///   - deviceID: the Rytm's SysEx device id.
    ///   - report: receives log lines and progress.
    public init(transport: SysExTransport, pacing: TransferPacing, deviceID: UInt8, report: @escaping TransferReporter) {
        self.transport = transport
        self.pacing = pacing
        self.deviceID = deviceID
        self.report = report
    }

    func log(_ level: LogEntry.Level, _ text: String) { report(.log(LogEntry(level, text))) }

    /// Requests each address in turn and waits for its verified dump.
    /// - Parameters:
    ///   - addresses: what to ask for, in order.
    ///   - phase: the progress label.
    /// - Returns: what arrived and what didn't. Stops early (cancelled = true) when the task is cancelled.
    public func fetch(_ addresses: [RytmAddress], phase: String = "Requesting") async -> FetchResult {
        let inbox = MessageInbox()
        let token = transport.subscribe { inbox.push($0) }
        defer { transport.unsubscribe(token) }
        var received: [(RytmAddress, SysExMessage)] = []
        var missing: [(RytmAddress, String)] = []
        for (position, address) in addresses.enumerated() {
            if Task.isCancelled {
                log(.warning, "Cancelled after \(position) of \(addresses.count) request(s).")
                return FetchResult(received: received, missing: missing + addresses[position...].map { ($0, "cancelled") }, cancelled: true)
            }
            report(.progress(phase: phase, done: position, total: addresses.count))
            switch await request(address, inbox: inbox) {
            case .success(let message): received.append((address, message))
            case .failure(let failure): missing.append((address, failure.reason))
            }
            if pacing.requestGapMS > 0 { try? await Task.sleep(for: .milliseconds(pacing.requestGapMS)) }
        }
        report(.progress(phase: phase, done: addresses.count, total: addresses.count))
        return FetchResult(received: received, missing: missing, cancelled: false)
    }

    struct FetchFailure: Error {
        let reason: String
    }

    private func request(_ address: RytmAddress, inbox: MessageInbox) async -> Result<SysExMessage, FetchFailure> {
        guard let request = RytmRequest.message(for: address, deviceID: deviceID) else { return .failure(FetchFailure(reason: "invalid address")) }
        var lastReason = "no reply"
        for attempt in 0...max(0, pacing.retries) {
            inbox.drain()
            do {
                try await transport.send(request, pacing: pacing)
            } catch {
                log(.error, "\(address.label): send failed: \(error)")
                return .failure(FetchFailure(reason: "send failed: \(error)"))
            }
            log(.sent, "request \(address.label)\(attempt > 0 ? " (retry \(attempt))" : "")")
            let deadline = ContinuousClock.now + .milliseconds(pacing.replyTimeoutMS)
            while ContinuousClock.now < deadline, !Task.isCancelled {
                guard let bytes = await inbox.next(timeout: deadline - ContinuousClock.now) else { break }
                let message = SysExMessage(FramedMessage(offset: 0, bytes: bytes), index: 0)
                guard RytmRequest.answers(message, address) else {
                    if message.product != RytmProtocol.transferProduct { log(.info, "ignored \(message.typeLabel) (\(bytes.count) B) while waiting") }
                    continue
                }
                guard message.check == .verified else {
                    lastReason = "reply failed its check (\(message.check.label))"
                    log(.warning, "\(address.label): \(lastReason)")
                    break
                }
                log(.received, "\(address.label) (\(bytes.count) B, checksum OK)")
                return .success(message)
            }
            if Task.isCancelled { return .failure(FetchFailure(reason: "cancelled")) }
            if lastReason == "no reply" { log(.warning, "\(address.label): no reply within \(pacing.replyTimeoutMS) ms") }
        }
        return .failure(FetchFailure(reason: lastReason))
    }

    /// Sends prepared dumps, paced. Never sends anything but the plan's outgoing bytes.
    /// - Parameter items: the plan items, in order.
    /// - Returns: per message index, whether it was handed to the driver. Stops on cancellation.
    public func send(_ items: [RestoreItem]) async -> [Int: SendStatus] {
        var outcomes: [Int: SendStatus] = [:]
        for (position, item) in items.enumerated() {
            guard !Task.isCancelled else {
                log(.warning, "Cancelled: \(items.count - position) object(s) not sent.")
                for rest in items[position...] { outcomes[rest.messageIndex] = .skipped("cancelled before sending") }
                break
            }
            report(.progress(phase: "Sending", done: position, total: items.count))
            do {
                try await transport.send(item.outgoing, pacing: pacing)
                outcomes[item.messageIndex] = .sent
                log(.sent, "\(item.source.label) → \(item.destinationLabel) (\(item.outgoing.count) B)")
            } catch {
                outcomes[item.messageIndex] = .failed("\(error)")
                log(.error, "\(item.source.label): send failed: \(error)")
            }
            if position < items.count - 1 || pacing.messageGapMS > 0 {
                try? await Task.sleep(for: .milliseconds(pacing.messageGapMS) + pacing.link.wireTime(bytes: item.outgoing.count))
            }
        }
        report(.progress(phase: "Sending", done: items.count, total: items.count))
        return outcomes
    }

    /// Requests each sent object back and compares its decoded bytes with what was sent.
    /// - Parameter items: items that were sent and have a readback address.
    public func readBack(_ items: [RestoreItem]) async -> [Int: ReadbackResult] {
        let targets = items.compactMap { item in item.readbackAddress.map { (item, $0) } }
        let fetched = await fetch(targets.map(\.1), phase: "Reading back")
        var results: [Int: ReadbackResult] = [:]
        for (item, address) in targets {
            guard let reply = fetched.message(for: address) else {
                results[item.messageIndex] = .noReply(fetched.missing.first { $0.address == address }?.reason ?? "no reply")
                continue
            }
            let sent = SysExMessage(FramedMessage(offset: 0, bytes: item.outgoing), index: 0).raw
            results[item.messageIndex] = Self.compare(sent: sent, received: reply.raw)
        }
        return results
    }

    static func compare(sent: [UInt8], received: [UInt8]) -> ReadbackResult {
        let differing = (0..<max(sent.count, received.count)).filter { index in
            index >= sent.count || index >= received.count || sent[index] != received[index]
        }
        guard let first = differing.first else { return .identical }
        return .differs(bytes: differing.count, firstOffset: first)
    }
}
