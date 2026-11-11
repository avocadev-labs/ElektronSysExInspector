import Foundation

/// The final state of one plan item. Only `.verified` means the Rytm holds the data; sending alone proves nothing.
public enum RestoreOutcome: Sendable, Hashable {
    /// Readback returned the exact bytes that were sent.
    case verified
    /// Sent, but the readback differs or is missing.
    case unconfirmed(String)
    /// Sent to a +Drive bank: the request protocol can't address +Drive slots, so check on the device.
    case notVerifiable
    /// Sent with readback turned off.
    case sentWithoutReadback
    case notSent(String)
    case failed(String)

    public var label: String {
        switch self {
        case .verified: "VERIFIED by readback"
        case .unconfirmed(let reason): "sent, NOT confirmed: \(reason)"
        case .notVerifiable: "sent, can't be verified over SysEx (check the +Drive bank on the Rytm)"
        case .sentWithoutReadback: "sent, not verified (readback off)"
        case .notSent(let reason): "not sent: \(reason)"
        case .failed(let reason): "FAILED: \(reason)"
        }
    }
    public var isVerified: Bool { self == .verified }
}

public struct RestoreOptions: Sendable, Hashable {
    /// Build and log everything, send nothing (not even requests).
    public var dryRun = true
    /// Request every stored destination slot and save it before overwriting anything. A failed backup aborts.
    public var backupDestinationsFirst = true
    /// Request each sent object back and compare.
    public var verifyReadback = true
    /// Wait between the last send and the readback, so the Rytm can finish storing.
    public var settleMS = 1000

    public init() {}
}

public struct RestoreReport: Sendable {
    public let outcomes: [Int: RestoreOutcome]
    public let preRestoreBackup: String?
    public let aborted: String?
    public let cancelled: Bool
    public let dryRun: Bool

    /// One honest line: counts by outcome; never "restored" unless every item was verified.
    public var summary: String {
        if dryRun { return "Dry run: nothing was sent. \(outcomes.count) object(s) would be sent." }
        if let aborted { return "Aborted before sending: \(aborted)" }
        let verified = outcomes.values.filter(\.isVerified).count
        let failed = outcomes.values.filter { if case .failed = $0 { true } else { false } }.count
        var parts = ["\(verified)/\(outcomes.count) verified by readback"]
        let unverified = outcomes.count - verified - failed
        if unverified > 0 { parts.append("\(unverified) sent but not confirmed") }
        if failed > 0 { parts.append("\(failed) failed") }
        if cancelled { parts.append("cancelled") }
        return (verified == outcomes.count && !cancelled ? "Restore verified: " : "Restore NOT fully confirmed: ") + parts.joined(separator: ", ")
    }
}

/// Runs a plan: optional pre-restore backup, send, readback.
public struct RestoreRunner: Sendable {
    public let engine: TransferEngine
    public let options: RestoreOptions
    /// Saves the pre-restore backup; returns where it went. Throwing aborts the restore before anything is written.
    public let saveBackup: @Sendable (FetchResult) async throws -> String

    /// - Parameters:
    ///   - engine: the transfer engine.
    ///   - options: dry run, backup, readback.
    ///   - saveBackup: writes the destination slots' current contents.
    public init(engine: TransferEngine, options: RestoreOptions, saveBackup: @escaping @Sendable (FetchResult) async throws -> String) {
        self.engine = engine
        self.options = options
        self.saveBackup = saveBackup
    }

    /// - Parameter plan: what to send.
    /// - Returns: the per-item outcome.
    public func run(_ plan: RestorePlan) async -> RestoreReport {
        if options.dryRun { return dryRun(plan) }
        var backupPath: String?
        let stored = plan.items.compactMap(\.destination).filter { !$0.workBuffer }
        if options.backupDestinationsFirst && !stored.isEmpty {
            engine.log(.info, "Backing up \(stored.count) destination slot(s) before writing.")
            let current = await engine.fetch(stored, phase: "Backing up destinations")
            if current.cancelled { return abort(plan, "cancelled during the pre-restore backup", cancelled: true) }
            guard current.isComplete else {
                let missing = current.missing.map(\.address.label).prefix(5).joined(separator: ", ")
                return abort(plan, "the pre-restore backup is incomplete (\(current.missing.count) slot(s) didn't reply: \(missing)). Nothing was sent.")
            }
            do {
                backupPath = try await saveBackup(current)
                engine.log(.info, "Pre-restore backup saved: \(backupPath ?? "")")
            } catch {
                return abort(plan, "the pre-restore backup couldn't be saved (\(error)). Nothing was sent.")
            }
        }
        let sent = await engine.send(plan.items)
        let cancelled = Task.isCancelled
        var outcomes: [Int: RestoreOutcome] = [:]
        var readbackItems: [RestoreItem] = []
        for item in plan.items {
            switch sent[item.messageIndex] ?? .skipped("not reached") {
            case .failed(let reason): outcomes[item.messageIndex] = .failed(reason)
            case .skipped(let reason): outcomes[item.messageIndex] = .notSent(reason)
            case .sent:
                if item.readbackAddress == nil {
                    outcomes[item.messageIndex] = .notVerifiable
                } else if options.verifyReadback && !cancelled {
                    readbackItems.append(item)
                } else {
                    outcomes[item.messageIndex] = .sentWithoutReadback
                }
            }
        }
        if !readbackItems.isEmpty {
            try? await Task.sleep(for: .milliseconds(options.settleMS))
            let results = await engine.readBack(readbackItems)
            for item in readbackItems {
                let result = results[item.messageIndex] ?? .noReply("not read back")
                outcomes[item.messageIndex] = result == .identical ? .verified : .unconfirmed(result.label)
                engine.log(result == .identical ? .info : .warning, "\(item.destinationLabel): \(result.label)")
            }
        }
        let report = RestoreReport(outcomes: outcomes, preRestoreBackup: backupPath, aborted: nil, cancelled: cancelled || Task.isCancelled, dryRun: false)
        engine.log(report.outcomes.values.allSatisfy(\.isVerified) ? .info : .warning, report.summary)
        return report
    }

    private func dryRun(_ plan: RestorePlan) -> RestoreReport {
        engine.log(.info, "DRY RUN on \(engine.transport.name): nothing will be sent.")
        for item in plan.items {
            let header = item.outgoing.prefix(RytmProtocol.headerSize).map { String(format: "%02X", $0) }.joined(separator: " ")
            engine.log(.info, "would send \(item.source.label) → \(item.destinationLabel), \(item.outgoing.count) B, header \(header)")
        }
        let duration = engine.pacing.estimatedSendTime(messages: plan.items.count, bytes: plan.totalBytes)
        engine.log(.info, "would take about \(duration.components.seconds) s at the current pacing")
        let outcomes = Dictionary(uniqueKeysWithValues: plan.items.map { ($0.messageIndex, RestoreOutcome.notSent("dry run")) })
        return RestoreReport(outcomes: outcomes, preRestoreBackup: nil, aborted: nil, cancelled: false, dryRun: true)
    }

    private func abort(_ plan: RestorePlan, _ reason: String, cancelled: Bool = false) -> RestoreReport {
        engine.log(.error, "Restore aborted: \(reason)")
        let outcomes = Dictionary(uniqueKeysWithValues: plan.items.map { ($0.messageIndex, RestoreOutcome.notSent("aborted")) })
        return RestoreReport(outcomes: outcomes, preRestoreBackup: nil, aborted: reason, cancelled: cancelled, dryRun: false)
    }
}
