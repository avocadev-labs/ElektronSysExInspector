import Foundation

/// Minimal test harness: Command Line Tools ship neither XCTest nor a working SwiftPM manifest linker.
nonisolated(unsafe) var failures: [String] = []
nonisolated(unsafe) var checks = 0

func expect(_ condition: @autoclosure () -> Bool, _ message: String, file: String = #fileID, line: Int = #line) {
    checks += 1
    if !condition() { failures.append("\(file):\(line): \(message)") }
}

func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String, file: String = #fileID, line: Int = #line) {
    expect(actual == expected, "\(message): got \(actual), expected \(expected)", file: file, line: line)
}

func expectThrows<E: Error & Equatable, T>(_ expected: E, _ message: String, file: String = #fileID, line: Int = #line, _ body: () throws -> T) {
    do {
        _ = try body()
        expect(false, "\(message): did not throw", file: file, line: line)
    } catch let error as E {
        expectEqual(error, expected, message, file: file, line: line)
    } catch {
        expect(false, "\(message): threw \(error)", file: file, line: line)
    }
}

/// A lock-protected value for collecting results from @Sendable callbacks.
final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { lock.withLock { stored } }
    func mutate(_ change: (inout Value) -> Void) { lock.withLock { change(&stored) } }
}

// MARK: - Synthetic dumps (test-only encoder; the app never encodes or writes SysEx)

func encodeSevenBit(_ raw: [UInt8]) -> [UInt8] {
    var packed: [UInt8] = []
    for start in stride(from: 0, to: raw.count, by: 7) {
        let group = raw[start..<min(start + 7, raw.count)]
        var msbs: UInt8 = 0
        for (position, byte) in group.enumerated() where byte & 0x80 != 0 { msbs |= 0x40 >> UInt8(position) }
        packed.append(msbs)
        packed.append(contentsOf: group.map { $0 & 0x7F })
    }
    return packed
}

/// A well-formed Rytm dump with a correct checksum and length.
func makeDump(_ kind: RytmObjectKind, number: Int, raw: [UInt8], workBuffer: Bool = false) -> [UInt8] {
    let id = (workBuffer ? RytmProtocol.workBufferDumpBase : RytmProtocol.storedDumpBase) + UInt8(kind.rawValue)
    let payload = encodeSevenBit(raw)
    let checksum = payload.reduce(0) { $0 + Int($1) } & 0x3FFF
    let length = payload.count + RytmProtocol.trailerSize
    return [0xF0, 0x00, 0x20, 0x3C, 0x07, 0x00, id, 0x01, 0x01, UInt8(number)] + payload
        + [UInt8(checksum >> 7), UInt8(checksum & 0x7F), UInt8(length >> 7), UInt8(length & 0x7F), 0xF7]
}

/// A 162-byte Sound record; `name == nil` builds the empty-slot record the Rytm sends.
func soundRecord(name: String?, machine: UInt8 = 0, modwerk: Bool = false) -> [UInt8] {
    var raw = [UInt8](repeating: 0, count: RytmSound.size)
    raw.replaceSubrange(0..<8, with: [0xBE, 0xEF, 0xBA, 0xCE, 0, 0, 0, 4])
    if let name { raw.replaceSubrange(0x0C..<(0x0C + name.utf8.count), with: Array(name.utf8)) }
    raw[0x7C] = name == nil ? 0xFF : machine
    if modwerk { raw.replaceSubrange(0x73..<0x77, with: RytmProtocol.modwerkLayoutID) }
    return raw
}

func kitRecord(name: String, trackNames: [String]) -> [UInt8] {
    var raw = [UInt8](repeating: 0, count: RytmObjectKind.kit.rawSize)
    raw.replaceSubrange(0..<4, with: [0, 0, 0, 6])
    raw.replaceSubrange(4..<(4 + name.utf8.count), with: Array(name.utf8))
    for (track, trackName) in trackNames.enumerated() {
        let start = 0x2E + track * RytmSound.size
        raw.replaceSubrange(start..<(start + RytmSound.size), with: soundRecord(name: trackName, machine: UInt8(track)))
    }
    return raw
}

func blankRecord(_ kind: RytmObjectKind) -> [UInt8] {
    var raw = [UInt8](repeating: 0, count: kind.rawSize)
    if let version = kind.layoutVersion { raw.replaceSubrange(0..<4, with: [0, 0, 0, UInt8(version)]) }
    return raw
}

func analyse(_ messages: [[UInt8]], name: String = "test.syx") -> BackupAnalysis {
    BackupAnalysis(data: messages.flatMap { $0 }, metadata: FileMetadata(name: name, path: "/tmp/\(name)", size: 0, created: nil, modified: nil))
}

/// Every stored slot of a project, as WHOLE PROJECT sends it.
func wholeProject() -> [[UInt8]] {
    RytmObjectKind.allCases.flatMap { kind in
        (0..<kind.projectSlots).map { number in
            makeDump(kind, number: number, raw: kind == .sound ? soundRecord(name: nil) : blankRecord(kind))
        }
    }
}
