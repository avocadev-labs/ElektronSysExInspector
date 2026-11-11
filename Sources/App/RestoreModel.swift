import Foundation
import Observation

/// The destination picker state for one object kind.
struct DestinationChoice: Hashable {
    enum Mode: String, CaseIterable, Identifiable {
        case original = "Original slots"
        case slots = "Slots from…"
        case workBuffer = "Work buffer"
        case drive = "+Drive bank (receive mode)"
        var id: Self { self }
    }

    var mode: Mode = .original
    /// One-based start slot or track.
    var start = 1
    var bank = "A"

    var destination: RestoreDestination {
        switch mode {
        case .original: .originalSlots
        case .slots: .slots(startingAt: start - 1)
        case .workBuffer: .workBuffer(startingAt: start - 1)
        case .drive: .driveBank(bank)
        }
    }

    static func modes(for kind: RytmObjectKind) -> [Mode] { kind == .sound ? Mode.allCases : [.original, .slots, .workBuffer] }
}

/// The Restore tab: pick objects of a file, preview exactly what happens, then (dry-)run it.
@MainActor @Observable
final class RestoreModel {
    let session = TransferSession()
    private(set) var analysis: BackupAnalysis?
    private(set) var loadError: String?
    var selected: Set<Int> = []
    var choices: [RytmObjectKind: DestinationChoice] = [:]
    var options = RestoreOptions()
    var acknowledgedOverwrites = false
    /// What the destination slots held when last checked on the device, by address.
    private(set) var currentContents: [RytmAddress: String] = [:]
    private(set) var checkedAt: Date?
    private(set) var report: RestoreReport?

    /// Reads a file (never modified) and resets the selection.
    /// - Parameter url: a local .syx file.
    func load(_ url: URL) {
        do {
            analysis = try BackupAnalysis.load(url)
            loadError = nil
        } catch {
            analysis = nil
            loadError = "\(url.lastPathComponent): \(error.localizedDescription)"
        }
        selected = []
        choices = [:]
        currentContents = [:]
        report = nil
        acknowledgedOverwrites = false
    }

    var sendable: [DecodedObject] { analysis.map(RestorePlan.sendableObjects) ?? [] }
    /// Kinds that have at least one selected object.
    var selectedKinds: [RytmObjectKind] { Set(sendable.filter { selected.contains($0.messageIndex) }.map(\.kind)).sorted() }

    func choice(_ kind: RytmObjectKind) -> DestinationChoice { choices[kind] ?? DestinationChoice() }
    func setChoice(_ choice: DestinationChoice, for kind: RytmObjectKind) {
        choices[kind] = choice
        selectionChanged()
    }

    func selectionChanged() {
        acknowledgedOverwrites = false
        report = nil
    }

    /// The plan for the current selection, or why there is none.
    func plan(deviceID: Int) -> Result<RestorePlan, RestorePlanError>? {
        guard let analysis, !selected.isEmpty else { return nil }
        let destinations = Dictionary(uniqueKeysWithValues: selectedKinds.map { ($0, choice($0).destination) })
        do {
            return .success(try RestorePlan(analysis: analysis, selected: selected, destinations: destinations, deviceID: UInt8(deviceID)))
        } catch let error as RestorePlanError {
            return .failure(error)
        } catch {
            return .failure(.nothingSelected)
        }
    }

    /// Requests every destination of the plan to show what would be replaced. Writes nothing.
    /// - Parameters:
    ///   - plan: the current plan.
    ///   - device: the link.
    func checkDestinations(_ plan: RestorePlan, on device: DeviceModel) {
        let addresses = plan.items.compactMap(\.destination)
        session.start { [self] in
            let result = await device.engine(session.reporter).fetch(addresses, phase: "Checking destinations")
            if !result.received.isEmpty { device.noteReply() }
            var contents: [RytmAddress: String] = [:]
            for (address, message) in result.received { contents[address] = DecodedObject(message)?.summary ?? "?" }
            for (address, reason) in result.missing { contents[address] = "unknown (\(reason))" }
            currentContents = contents
            checkedAt = Date()
        }
    }

    /// Runs the plan: a dry run, or backup → send → readback.
    /// - Parameters:
    ///   - plan: what to send.
    ///   - device: the link and pacing.
    func run(_ plan: RestorePlan, on device: DeviceModel) {
        let options = options
        report = nil
        session.start { [self] in
            let engine = device.engine(session.reporter)
            let runner = RestoreRunner(engine: engine, options: options) { current in
                let manifest = BackupManifest(
                    origin: .deviceRequest, source: engine.transport.name, deviceID: Int(engine.deviceID),
                    note: "Automatic backup of the destination slots before restoring \(plan.sourceName)",
                    requested: current.received.map(\.address.label), missing: [], messages: current.messages)
                let saved = try BackupWriter.write(
                    current.messages.map(\.bytes), manifest: manifest, to: BackupFolders.preRestore,
                    baseName: BackupWriter.defaultName("pre-restore"))
                guard saved.passed else { throw BackupVerificationFailed(summary: saved.summary) }
                return saved.syxURL.path
            }
            let result = await runner.run(plan)
            if result.outcomes.values.contains(where: \.isVerified) { device.noteReply() }
            report = result
        }
    }
}

struct BackupVerificationFailed: Error, CustomStringConvertible {
    let summary: String
    var description: String { summary }
}
