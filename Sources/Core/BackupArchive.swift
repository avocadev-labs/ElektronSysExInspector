import Foundation

/// How the messages of a saved backup were obtained.
public enum BackupOrigin: String, Sendable, Codable {
    /// The app requested each object from the Rytm.
    case deviceRequest = "device request"
    /// The app listened while the Rytm sent SysEx (SYSEX SEND / SOUND MANAGER › SEND SYSEX).
    case deviceReceive = "device receive"
    /// Objects copied out of a .syx file that was already on disk; nothing came from a device.
    case fileExport = "file export"
}

/// One message of a saved backup, with the slot it came from.
public struct ManifestEntry: Sendable, Codable, Hashable {
    public let index: Int
    public let kind: String
    public let slot: String
    public let objectNumber: Int
    public let workBuffer: Bool
    public let name: String
    public let bytes: Int
    public let checksumOK: Bool
    /// +Drive bank and position as the user stated them for a receive; nil when not applicable. Never read from SysEx.
    public let driveBank: String?
    public let drivePosition: Int?
}

/// The JSON sidecar written next to every saved .syx: what was asked for, what came back, from where.
public struct BackupManifest: Sendable, Codable {
    public var app = "Elektron SysEx Inspector"
    public var format = 1
    public let created: Date
    public let origin: BackupOrigin
    /// MIDI port names, or the source file path for a file export.
    public let source: String
    public let deviceID: Int?
    public let note: String
    public let requested: [String]
    public let missing: [String]
    public let entries: [ManifestEntry]

    /// - Parameters:
    ///   - origin: device request, device receive, or file export.
    ///   - source: port names or source path.
    ///   - deviceID: the device id used, if any.
    ///   - note: user text (e.g. "+Drive bank C, Sound Manager send").
    ///   - requested: labels of the requested addresses (empty for a receive).
    ///   - missing: labels of requested addresses that never arrived.
    ///   - messages: the saved messages in file order.
    ///   - driveBank: for a +Drive receive, the bank the user said was sent; positions follow arrival order.
    public init(
        origin: BackupOrigin, source: String, deviceID: Int?, note: String, requested: [String], missing: [String],
        messages: [SysExMessage], driveBank: String? = nil, created: Date = Date()
    ) {
        self.created = created
        self.origin = origin
        self.source = source
        self.deviceID = deviceID
        self.note = note
        self.requested = requested
        self.missing = missing
        var soundPosition = 0
        entries = messages.enumerated().map { position, message in
            let object = DecodedObject(message)
            let isSound = message.dump?.kind == .sound
            if isSound { soundPosition += 1 }
            return ManifestEntry(
                index: position, kind: message.dump?.kind.title ?? message.typeLabel, slot: object?.slotLabel ?? "—",
                objectNumber: message.objectNumber ?? -1, workBuffer: message.dump?.workBuffer ?? false,
                name: object.map(\.summary) ?? "", bytes: message.bytes.count, checksumOK: message.check == .verified,
                driveBank: isSound ? driveBank : nil, drivePosition: isSound && driveBank != nil ? soundPosition : nil)
        }
    }
}

/// The result of re-reading a just-written backup from disk.
public struct BackupVerification: Sendable {
    public let syxURL: URL
    public let manifestURL: URL
    public let bytesMatch: Bool
    public let messages: Int
    public let verifiedDumps: Int
    public let expectedDumps: Int

    public var passed: Bool { bytesMatch && verifiedDumps == expectedDumps }
    public var summary: String {
        passed
            ? "Verified on disk: \(messages) message(s), \(verifiedDumps) dump(s) pass checksum + length, bytes identical."
            : "VERIFICATION FAILED: bytes \(bytesMatch ? "match" : "differ"), \(verifiedDumps)/\(expectedDumps) dumps verified."
    }
}

public enum BackupWriter {
    /// Writes `messages` unchanged to a new .syx plus a .json manifest, then re-reads and re-parses the .syx.
    /// Never replaces an existing file: a name clash gets " 2", " 3", … appended.
    /// - Parameters:
    ///   - messages: complete F0…F7 messages, written in order and byte for byte.
    ///   - manifest: the sidecar to write.
    ///   - directory: the folder (created if missing).
    ///   - baseName: the file name without extension.
    /// - Returns: the read-back verification.
    /// - Throws: file system errors.
    public static func write(_ messages: [[UInt8]], manifest: BackupManifest, to directory: URL, baseName: String) throws -> BackupVerification {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let syxURL = uniqueURL(in: directory, baseName: safeFileName(baseName), extension: "syx")
        let manifestURL = syxURL.appendingPathExtension("json")
        let bytes = messages.flatMap { $0 }
        try Data(bytes).write(to: syxURL, options: [.withoutOverwriting])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(manifest).write(to: manifestURL, options: [.withoutOverwriting])
        let readBack = [UInt8](try Data(contentsOf: syxURL))
        let analysis = BackupAnalysis(data: readBack, metadata: FileMetadata(url: syxURL))
        let expected = messages.filter { SysExMessage(FramedMessage(offset: 0, bytes: $0), index: 0).isVerifiedDump }.count
        return BackupVerification(
            syxURL: syxURL, manifestURL: manifestURL, bytesMatch: readBack == bytes, messages: analysis.messages.count,
            verifiedDumps: analysis.messages.filter(\.isVerifiedDump).count, expectedDumps: expected)
    }

    /// "Rytm Whole Project 2026-11-11 1531".
    /// - Parameters:
    ///   - label: what was saved.
    ///   - date: when.
    public static func defaultName(_ label: String, date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HHmmss"
        return "Rytm \(label) \(formatter.string(from: date))"
    }

    static func safeFileName(_ name: String) -> String {
        let cleaned = name.map { "/:\\".contains($0) ? "-" : $0 }
        let trimmed = String(cleaned).trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Rytm backup" : trimmed
    }

    static func uniqueURL(in directory: URL, baseName: String, extension pathExtension: String) -> URL {
        var candidate = directory.appendingPathComponent(baseName).appendingPathExtension(pathExtension)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(baseName) \(counter)").appendingPathExtension(pathExtension)
            counter += 1
        }
        return candidate
    }
}
