import Foundation

/// Per-kind inventory of the stored (non-work-buffer) slots in a backup.
public struct KindInventory: Sendable, Hashable {
    public let kind: RytmObjectKind
    /// Verified dumps of this kind, stored slots only.
    public let messages: Int
    /// Distinct slot numbers among them.
    public let uniqueSlots: Int
    public let duplicateSlots: [Int]
    public let missingSlots: [Int]
    public let workBufferDumps: Int

    public var isComplete: Bool { uniqueSlots == kind.projectSlots && duplicateSlots.isEmpty }
    public var isPresent: Bool { messages > 0 }
}

/// Everything the inspector can say about one .syx file. Pure: built from bytes and metadata, no I/O.
public struct BackupAnalysis: Sendable {
    public let metadata: FileMetadata
    public let messages: [SysExMessage]
    public let truncated: [TruncatedMessage]
    public let strayBytes: Int
    /// Verified Rytm dumps in file order.
    public let objects: [DecodedObject]
    public let inventory: [KindInventory]
    public let sounds: SoundLibraryReport
    public let assessment: BackupAssessment

    /// - Parameters:
    ///   - data: the file's bytes (only read).
    ///   - metadata: the file's macOS metadata.
    public init(data: [UInt8], metadata: FileMetadata) {
        let file = SysExFile(data: data)
        self.metadata = metadata
        truncated = file.truncated
        strayBytes = file.strayBytes
        let parsed = file.messages.enumerated().map { SysExMessage($0.element, index: $0.offset) }
        let decoded = parsed.compactMap(DecodedObject.init)
        let kinds = RytmObjectKind.allCases.map { kind in Self.inventory(of: kind, in: decoded) }
        let soundReport = SoundLibraryReport(objects: decoded)
        messages = parsed
        objects = decoded
        inventory = kinds
        sounds = soundReport
        assessment = BackupAssessment(
            inventory: kinds, sounds: soundReport, failedDumps: Self.failed(parsed).count,
            truncated: file.truncated.count, workBufferOnly: !decoded.isEmpty && decoded.allSatisfy(\.workBuffer))
    }

    /// Reads a file read-only and analyses it.
    /// - Parameter url: a local .syx file.
    /// - Throws: the read error, if the file can't be read.
    public static func load(_ url: URL) throws -> BackupAnalysis {
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        return BackupAnalysis(data: [UInt8](data), metadata: FileMetadata(url: url))
    }

    private static func inventory(of kind: RytmObjectKind, in objects: [DecodedObject]) -> KindInventory {
        let stored = objects.filter { $0.kind == kind && !$0.workBuffer }
        var counts: [Int: Int] = [:]
        for object in stored { counts[object.number, default: 0] += 1 }
        return KindInventory(
            kind: kind, messages: stored.count, uniqueSlots: counts.count,
            duplicateSlots: counts.filter { $0.value > 1 }.keys.sorted(),
            missingSlots: stored.isEmpty ? [] : (0..<kind.projectSlots).filter { counts[$0] == nil },
            workBufferDumps: objects.filter { $0.kind == kind && $0.workBuffer }.count)
    }

    private static func failed(_ messages: [SysExMessage]) -> [SysExMessage] {
        messages.filter { $0.dump != nil && $0.check != .verified }
    }

    /// Non-object Elektron SysEx above this size is reported as a probable OS image (a Rytm OS is ~2 MB).
    static let firmwareImageBytes = 256 * 1024

    public var failedDumps: [SysExMessage] { Self.failed(messages) }
    public var rytmDumps: [SysExMessage] { messages.filter { $0.dump != nil } }
    public var otherMessages: [SysExMessage] { messages.filter { $0.dump == nil } }
    public func inventory(_ kind: RytmObjectKind) -> KindInventory { inventory[kind.rawValue] }
    public func objects(_ kind: RytmObjectKind) -> [DecodedObject] { objects.filter { $0.kind == kind } }
}

// MARK: - Identification and dates

extension BackupAnalysis {
    /// Device, firmware, format and Modwerk findings.
    public var identification: [Finding] {
        var findings: [Finding] = []
        let dumps = rytmDumps
        if dumps.isEmpty {
            findings.append(
                Finding(
                    "Device", "No Analog Rytm object dumps", .confirmed,
                    basis: "No message starts with F0 00 20 3C 07 followed by a documented dump id (0x52–0x5D)."))
        } else {
            findings.append(Finding("Manufacturer", "Elektron (00 20 3C)", .confirmed, basis: "Manufacturer id bytes 1–3 of every Rytm dump."))
            findings.append(
                Finding(
                    "Device", "Analog Rytm (MKI or MKII)", .confirmed,
                    basis: "Product byte 0x07. libanalogrytm uses it for both MKI and MKII, so the model can't be told apart from the dump."))
            let deviceIDs = Set(dumps.compactMap(\.deviceID)).sorted().map(String.init).joined(separator: ", ")
            findings.append(Finding("MIDI device ID", deviceIDs, .confirmed, basis: "Header byte 5."))
            let containers = Set(dumps.compactMap { $0.containerVersion.map { $0.map { String(format: "%02X", $0) }.joined(separator: " ") } })
            findings.append(
                Finding(
                    "Container version", containers.sorted().joined(separator: ", "),
                    containers == ["01 01"] ? .confirmed : .inferred,
                    basis: "Header bytes 7–8. 01 01 is the only value libanalogrytm documents (AR_SYSEX_DEF_VERSION)."))
        }
        findings.append(firmwareFinding)
        findings.append(modwerkFinding)
        if let other = otherProductsFinding { findings.append(other) }
        return findings
    }

    private var firmwareFinding: Finding {
        guard !objects.isEmpty else {
            return Finding("Firmware", "Not identifiable", .unknown, basis: "No verified Rytm dump to read a layout from.")
        }
        let layoutMatches = objects.allSatisfy { object in
            guard object.kind.layoutVersion != nil else { return true }
            return object.layoutVersion.map(object.kind.knownLayoutVersions.contains) ?? false
        }
        let sizeMatches = !rytmDumps.contains(where: \.hasUnexpectedSize)
        if layoutMatches && sizeMatches {
            return Finding(
                "Firmware", "Data layout of OS 1.70 or later; exact OS not stored", .inferred,
                basis:
                    "Every message size and object version word matches the FW 1.70+ layout (libanalogrytm V5, plus the 2748 B / v4 settings of OS 1.73). Object dumps carry no OS version string, so 1.73 cannot be verified."
            )
        }
        return Finding(
            "Firmware", "Layout differs from OS 1.70+", .unknown,
            basis: "At least one size or object version word differs from the FW 1.70+ layout; the data may come from another OS.")
    }

    private var modwerkFinding: Finding {
        let marked = objects.filter { object in object.sound?.hasModwerkMarker == true || object.kit?.hasModwerkMarker == true }
        if !marked.isEmpty {
            return Finding(
                "Modwerk", "Layout marker in \(marked.count) object(s)", .inferred,
                basis:
                    "Bytes 19 2F 03 85 (core-ar2 layout id) found in sound spare bytes 0x6F–0x7B. Taken from Modwerk source notes, not verified on hardware. Sizes and checksums are unchanged by Modwerk."
            )
        }
        return Finding(
            "Modwerk", "No Modwerk marker found", objects.isEmpty ? .unknown : .inferred,
            basis:
                "Modwerk keeps sizes and checksums, so parsing is unaffected. It may write a layout id into sound spare bytes; none was found here (empty slots wouldn't carry one)."
        )
    }

    private var otherProductsFinding: Finding? {
        let other = otherMessages
        guard !other.isEmpty else { return nil }
        let elektronBytes = other.filter { $0.isElektron && $0.product != RytmProtocol.rytmProduct }.reduce(0) { $0 + $1.bytes.count }
        let products = Set(other.compactMap(\.product)).sorted().map { String(format: "%02X", $0) }.joined(separator: ", ")
        let value = "\(other.count) message(s) not decoded" + (products.isEmpty ? "" : " (Elektron product \(products))")
        guard elektronBytes >= Self.firmwareImageBytes else {
            return Finding("Other SysEx", value, .confirmed, basis: "Only Rytm object dumps (product 0x07, ids 0x52–0x5D) are decoded.")
        }
        return Finding(
            "Other SysEx", value + ": most likely an OS/firmware image", .inferred,
            basis:
                "\(elektronBytes / 1024) KB of non-object Elektron SysEx; object dumps never use another product byte. Not decoded. This app never sends anything to a device."
        )
    }

    /// File dates and what they do and don't prove.
    public var dates: [Finding] {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        func text(_ date: Date?) -> String { date.map(formatter.string(from:)) ?? "not available" }
        var findings = [
            Finding(
                "File created (macOS)", text(metadata.created), .confirmed,
                basis: "When this file was created on this file system. Copying or re-saving the file creates a new date."),
            Finding("File modified (macOS)", text(metadata.modified), .confirmed, basis: "Last write to the file's contents."),
            Finding(
                "Embedded timestamp", "None", objects.isEmpty ? .unknown : .confirmed,
                basis: "No Rytm object type has a date field (libanalogrytm, rytm-rs), and the header holds none."),
            Finding(
                "Backup performed", "Not recorded in the file", .unknown,
                basis:
                    "The Rytm doesn't timestamp SysEx. The file creation date is usually when the receiving app (e.g. SysEx Librarian) saved the capture, not proof of when the Rytm sent it."
            ),
        ]
        if !metadata.whereFrom.isEmpty {
            findings.append(Finding("Where from", metadata.whereFrom.joined(separator: " · "), .confirmed, basis: "Spotlight kMDItemWhereFroms."))
        }
        return findings
    }
}
