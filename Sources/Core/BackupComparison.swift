import Foundation

/// The differences between two backups, by stored slot and by Sound name.
public struct BackupComparison: Sendable {
    public enum Change: String, Sendable {
        case onlyLeft = "only in A"
        case onlyRight = "only in B"
        case changed = "changed"
    }

    public struct SlotDifference: Sendable, Hashable, Identifiable {
        public var id: String { "\(kind.rawValue)-\(number)" }
        public let kind: RytmObjectKind
        public let number: Int
        public let change: Change
        public let left: String?
        public let right: String?
        public var slotLabel: String { "\(kind.title) \(rytmSlotLabel(kind, number))" }
    }

    public struct KindRow: Sendable, Hashable, Identifiable {
        public var id: Int { kind.rawValue }
        public let kind: RytmObjectKind
        public let left: Int
        public let right: Int
        public let identical: Int
    }

    public let rows: [KindRow]
    public let differences: [SlotDifference]
    /// Named, non-empty Sounds (stored + kit tracks) found in only one of the two files.
    public let soundNamesOnlyLeft: [String]
    public let soundNamesOnlyRight: [String]

    /// - Parameters:
    ///   - left: backup A.
    ///   - right: backup B.
    public init(_ left: BackupAnalysis, _ right: BackupAnalysis) {
        let leftSlots = Self.slots(left), rightSlots = Self.slots(right)
        var differences: [SlotDifference] = []
        var rows: [KindRow] = []
        for kind in RytmObjectKind.allCases {
            let leftKind = leftSlots.filter { $0.key.kind == kind }, rightKind = rightSlots.filter { $0.key.kind == kind }
            var identical = 0
            for number in Set(leftKind.keys.map(\.number)).union(rightKind.keys.map(\.number)).sorted() {
                let key = SlotKey(kind: kind, number: number)
                switch (leftKind[key], rightKind[key]) {
                case (let a?, let b?) where a.contentHash == b.contentHash: identical += 1
                case (let a?, let b?): differences.append(SlotDifference(kind: kind, number: number, change: .changed, left: a.summary, right: b.summary))
                case (let a?, nil): differences.append(SlotDifference(kind: kind, number: number, change: .onlyLeft, left: a.summary, right: nil))
                case (nil, let b?): differences.append(SlotDifference(kind: kind, number: number, change: .onlyRight, left: nil, right: b.summary))
                case (nil, nil): break
                }
            }
            rows.append(KindRow(kind: kind, left: leftKind.count, right: rightKind.count, identical: identical))
        }
        self.rows = rows
        self.differences = differences
        let leftNames = Self.soundNames(left), rightNames = Self.soundNames(right)
        soundNamesOnlyLeft = leftNames.subtracting(rightNames).sorted()
        soundNamesOnlyRight = rightNames.subtracting(leftNames).sorted()
    }

    private struct SlotKey: Hashable {
        let kind: RytmObjectKind
        let number: Int
    }

    /// Stored slots; when a slot was sent twice, the later message wins (as the Rytm would apply them).
    private static func slots(_ analysis: BackupAnalysis) -> [SlotKey: DecodedObject] {
        var slots: [SlotKey: DecodedObject] = [:]
        for object in analysis.objects where !object.workBuffer { slots[SlotKey(kind: object.kind, number: object.number)] = object }
        return slots
    }

    private static func soundNames(_ analysis: BackupAnalysis) -> Set<String> {
        let stored = analysis.objects.compactMap(\.sound)
        let tracks = analysis.objects.compactMap(\.kit).flatMap(\.tracks)
        return Set((stored + tracks).filter { !$0.looksEmpty }.compactMap(\.name).filter { !$0.isEmpty })
    }

    public var isIdentical: Bool { differences.isEmpty && rows.allSatisfy { $0.left == $0.right } }
}
