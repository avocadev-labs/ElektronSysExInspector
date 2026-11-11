import Foundation
import Observation

/// What to ask the Rytm for.
enum BackupTarget: String, CaseIterable, Identifiable {
    case wholeProject = "Whole project (405 objects)"
    case soundPool = "Sound Pool (128 Sounds)"
    case sounds = "Sounds (pool slots)"
    case kits = "Kits"
    case patterns = "Patterns"
    case songs = "Songs"
    case settings = "Project settings"
    case globals = "Globals"
    case workBuffer = "Work buffer (unsaved current objects)"

    var id: Self { self }

    /// The kind a slot range applies to, for the range-based targets.
    var rangeKind: RytmObjectKind? {
        switch self {
        case .sounds: .sound
        case .kits: .kit
        case .patterns: .pattern
        case .songs: .song
        case .globals: .global
        default: nil
        }
    }
}

/// Default folders under ~/Documents. Backups never replace an existing file.
enum BackupFolders {
    static let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Elektron SysEx Inspector")
    static let backups = root.appendingPathComponent("Backups")
    static let preRestore = root.appendingPathComponent("Pre-restore backups")
    static let exports = root.appendingPathComponent("Exports")
}

/// The Backup tab: request objects from the Rytm, or listen while it sends; then save with a manifest.
@MainActor @Observable
final class BackupModel {
    let session = TransferSession()
    var target: BackupTarget = .wholeProject
    /// One-based, inclusive, as the Rytm labels slots.
    var rangeFirst = 1
    var rangeLast = 1
    var workBufferKinds: Set<RytmObjectKind> = [.kit, .pattern]
    var workBufferTracks = true
    /// For a receive: the +Drive bank the user is sending from, "" when it isn't a +Drive send.
    var receiveBank = ""
    var note = ""
    private(set) var received: [SysExMessage] = []
    private(set) var missing: [String] = []
    private(set) var requested: [String] = []
    private(set) var origin: BackupOrigin = .deviceRequest
    private(set) var sourceName = ""
    private(set) var deviceIDUsed: Int?
    private(set) var listening = false
    private(set) var ignoredWhileListening = 0
    private(set) var lastSave: BackupVerification?
    private(set) var saveError: String?
    private var listenToken: UUID?
    private var listenTransport: SysExTransport?

    /// The addresses the current choice requests.
    var addresses: [RytmAddress] {
        switch target {
        case .wholeProject: return RytmAddress.wholeProject
        case .soundPool: return RytmAddress.allStored(.sound)
        case .settings: return [RytmAddress(.settings, 0)]
        case .workBuffer:
            let kinds = workBufferKinds.sorted().filter { $0 != .sound }.map { RytmAddress($0, 0, workBuffer: true) }
            return kinds + (workBufferTracks ? (0..<12).map { RytmAddress(.sound, $0, workBuffer: true) } : [])
        case .sounds, .kits, .patterns, .songs, .globals:
            guard let kind = target.rangeKind else { return [] }
            let first = max(1, min(rangeFirst, kind.projectSlots))
            let last = max(first, min(rangeLast, kind.projectSlots))
            return (first...last).map { RytmAddress(kind, $0 - 1) }
        }
    }

    var verifiedCount: Int { received.filter(\.isVerifiedDump).count }

    /// Requests `addresses` from the device.
    /// - Parameter device: the link and pacing.
    func request(on device: DeviceModel) {
        let addresses = addresses
        let label = target.rawValue
        session.start { [self] in
            let engine = device.engine(session.reporter)
            session.note(.info, "Requesting \(addresses.count) object(s) (\(label)) from \(engine.transport.name).")
            let result = await engine.fetch(addresses)
            if !result.received.isEmpty { device.noteReply() }
            origin = .deviceRequest
            sourceName = engine.transport.name
            requested = addresses.map(\.label)
            deviceIDUsed = Int(engine.deviceID)
            received = result.messages
            missing = result.missing.map { "\($0.address.label): \($0.reason)" }
            lastSave = nil
            let summary = "\(result.received.count)/\(addresses.count) received and verified\(result.cancelled ? ", cancelled" : "")"
            session.note(result.isComplete ? .info : .warning, summary)
        }
    }

    /// Starts collecting every SysEx message the Rytm sends (SYSEX SEND, SOUND MANAGER › SEND SYSEX). Sends nothing.
    /// - Parameter device: the link.
    func startListening(on device: DeviceModel) {
        guard !listening else { return }
        do {
            let link = try device.transport()
            received = []
            missing = []
            requested = []
            ignoredWhileListening = 0
            lastSave = nil
            origin = .deviceReceive
            sourceName = link.name
            listenTransport = link
            listenToken = link.subscribe { [weak self] bytes in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.capture(bytes) } }
            }
            listening = true
            session.note(.info, "Listening on \(link.name). Start the send on the Rytm.")
        } catch {
            session.note(.error, "Can't listen: \(error)")
        }
    }

    func stopListening() {
        if let listenToken { listenTransport?.unsubscribe(listenToken) }
        listenToken = nil
        listenTransport = nil
        guard listening else { return }
        listening = false
        session.note(
            .info, "Stopped: \(received.count) message(s) kept, \(verifiedCount) verified, \(ignoredWhileListening) transfer-protocol message(s) ignored.")
    }

    private func capture(_ bytes: [UInt8]) {
        let message = SysExMessage(FramedMessage(offset: 0, bytes: bytes), index: received.count)
        // Elektron Transfer / Overbridge talk to the Rytm with product 0x10 while it runs; that chatter isn't data.
        if message.product == RytmProtocol.transferProduct {
            ignoredWhileListening += 1
            return
        }
        received.append(message)
        session.note(.received, "\(message.typeLabel) #\(message.objectNumber ?? -1), \(bytes.count) B, \(message.check.label)")
    }

    /// Writes the received messages unchanged to a new .syx with a manifest, then reads it back.
    func save() {
        guard !received.isEmpty else { return }
        let bank = origin == .deviceReceive && !receiveBank.isEmpty ? receiveBank : nil
        let label = origin == .deviceReceive ? (bank.map { "+Drive bank \($0) receive" } ?? "receive") : target.rawValue.components(separatedBy: " (")[0]
        let manifest = BackupManifest(
            origin: origin, source: sourceName, deviceID: origin == .deviceRequest ? deviceIDUsed : nil, note: note, requested: requested, missing: missing,
            messages: received,
            driveBank: bank)
        do {
            lastSave = try BackupWriter.write(
                received.map(\.bytes), manifest: manifest, to: BackupFolders.backups, baseName: BackupWriter.defaultName(label))
            saveError = nil
            session.note(lastSave?.passed == true ? .info : .error, lastSave?.summary ?? "")
        } catch {
            saveError = "\(error.localizedDescription)"
            session.note(.error, "Save failed: \(error.localizedDescription)")
        }
    }
}
