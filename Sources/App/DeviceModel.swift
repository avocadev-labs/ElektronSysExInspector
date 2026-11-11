import Foundation
import Observation

/// What the app may send. Always `.off` at launch: inspection is read-only until the user opts in.
enum OutputPolicy: String, CaseIterable, Identifiable {
    case off = "Off"
    case requests = "Requests only"
    case full = "Requests + Restore"

    var id: Self { self }
    var allowsRequests: Bool { self != .off }
    var allowsRestore: Bool { self == .full }
    var help: String {
        switch self {
        case .off: "Nothing is sent. Listening for SysEx the Rytm sends still works."
        case .requests: "Only documented dump requests, which ask the Rytm for data and change nothing."
        case .full: "Requests plus restores, which write to the Rytm. Each restore still asks for confirmation."
        }
    }
}

/// The chosen device: CoreMIDI ports or the simulator, plus pacing and the send policy.
@MainActor @Observable
final class DeviceModel {
    private(set) var sources: [MIDIEndpointInfo] = []
    private(set) var destinations: [MIDIEndpointInfo] = []
    var sourceID: Int32? { didSet { if oldValue != sourceID { openTransport = nil } } }
    var destinationID: Int32? { didSet { if oldValue != destinationID { openTransport = nil } } }
    var useSimulator = false { didSet { openTransport = nil } }
    var policy: OutputPolicy = .off
    var pacing: TransferPacing = .safe
    var deviceID = 0
    /// Simulator only: models the Rytm sitting on SYSEX RECEIVE › +DRIVE SOUND › this bank.
    var simulatorDriveBank = "" { didSet { simulator.setDriveReceive(bank: simulatorDriveBank.isEmpty ? nil : simulatorDriveBank) } }
    private(set) var simulator = SimulatedRytm()
    private(set) var simulatorSource = "empty"
    private(set) var lastReply: Date?
    private(set) var inputProblems = 0
    private(set) var midiError: String?
    private var hub: MIDIClientHub?
    private var openTransport: SysExTransport?

    init() {
        do {
            hub = try MIDIClientHub { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
        } catch {
            midiError = "CoreMIDI unavailable: \(error)"
        }
        refresh()
    }

    /// Re-lists endpoints and picks the Rytm's ports when nothing valid is selected.
    func refresh() {
        guard let hub else { return }
        sources = hub.sources
        destinations = hub.destinations
        if !sources.contains(where: { $0.uniqueID == sourceID }) { sourceID = sources.first(where: \.looksLikeRytm)?.uniqueID }
        if !destinations.contains(where: { $0.uniqueID == destinationID }) { destinationID = destinations.first(where: \.looksLikeRytm)?.uniqueID }
    }

    var source: MIDIEndpointInfo? { sources.first { $0.uniqueID == sourceID } }
    var destination: MIDIEndpointInfo? { destinations.first { $0.uniqueID == destinationID } }
    var isConnected: Bool {
        guard !useSimulator else { return true }
        guard let source, let destination else { return false }
        return !source.offline && !destination.offline
    }

    var statusText: String {
        if useSimulator { return "Simulator (\(simulatorSource)), no hardware" }
        if let midiError { return midiError }
        guard let source, let destination else { return "No MIDI ports selected" }
        if source.offline || destination.offline { return "Port offline" }
        let reply = lastReply.map { " · last reply \($0.formatted(date: .omitted, time: .standard))" } ?? " · not yet answered"
        return "\(destination.name)\(reply)"
    }

    /// The open link, created on first use.
    /// - Throws: when no usable ports are selected.
    func transport() throws -> SysExTransport {
        if useSimulator { return simulator }
        if let openTransport { return openTransport }
        guard let hub, let source, let destination else { throw OfflineTransport.NotConnected() }
        let opened = try CoreMIDITransport(hub: hub, source: source, destination: destination) { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.inputProblems += 1 } }
        }
        openTransport = opened
        return opened
    }

    /// An engine on the current link, or on `OfflineTransport` when none is usable (fine for dry runs).
    /// - Parameter reporter: receives log and progress.
    func engine(_ reporter: @escaping TransferReporter) -> TransferEngine {
        let link = (try? transport()) ?? OfflineTransport()
        return TransferEngine(transport: link, pacing: pacing, deviceID: UInt8(deviceID), report: reporter)
    }

    func noteReply() { lastReply = Date() }

    /// Replaces the simulator's contents with the dumps of a file (e.g. a WHOLE PROJECT capture).
    /// - Parameter analysis: the file to load.
    func seedSimulator(_ analysis: BackupAnalysis) {
        simulator = SimulatedRytm(seed: analysis.messages.filter(\.isVerifiedDump).map(\.bytes))
        simulator.setDriveReceive(bank: simulatorDriveBank.isEmpty ? nil : simulatorDriveBank)
        simulatorSource = "\(analysis.metadata.name), \(simulator.storedCount) objects"
        openTransport = nil
    }
}

/// Progress, cancellation and the log of one running transfer.
@MainActor @Observable
final class TransferSession {
    private(set) var log: [LogEntry] = []
    private(set) var phase = ""
    private(set) var done = 0
    private(set) var total = 0
    private(set) var isRunning = false
    private var task: Task<Void, Never>?

    /// Hands engine events to the main thread in order.
    var reporter: TransferReporter {
        { event in DispatchQueue.main.async { MainActor.assumeIsolated { self.apply(event) } } }
    }

    /// Runs `work` unless something is already running.
    /// - Parameter work: the transfer; runs on the main actor, awaiting the engine off it.
    func start(_ work: @escaping @MainActor () async -> Void) {
        guard !isRunning else { return }
        isRunning = true
        done = 0
        total = 0
        task = Task {
            await work()
            isRunning = false
            phase = ""
        }
    }

    func cancel() {
        guard isRunning else { return }
        task?.cancel()
        note(.warning, "Cancel requested.")
    }

    func note(_ level: LogEntry.Level, _ text: String) { log.append(LogEntry(level, text)) }
    func clearLog() { log = [] }
    var logText: String { log.map(\.line).joined(separator: "\n") }

    private func apply(_ event: TransferEvent) {
        switch event {
        case .log(let entry): log.append(entry)
        case .progress(let phase, let done, let total):
            self.phase = phase
            self.done = done
            self.total = total
        }
    }
}
