import Foundation

/// Plain-text rendering of an analysis, shared by the CLI and the app's "Copy report".
public enum TextReport {
    /// - Parameters:
    ///   - analysis: the backup to describe.
    ///   - listSlots: also list every stored object, one per line.
    /// - Returns: the report text.
    public static func render(_ analysis: BackupAnalysis, listSlots: Bool = false) -> String {
        var lines: [String] = []
        let meta = analysis.metadata
        lines.append("== \(meta.name)")
        lines.append("path: \(meta.path)")
        lines.append(
            "size: \(meta.size) bytes · \(analysis.messages.count) SysEx messages · \(analysis.truncated.count) cut off · \(analysis.strayBytes) stray bytes")
        lines.append("")
        lines.append("VERDICT: \(analysis.assessment.verdict.rawValue) [\(analysis.assessment.certainty.label)]")
        lines.append("  \(analysis.assessment.scope)")
        analysis.assessment.reasons.forEach { lines.append("  - \($0)") }
        section("Dates", analysis.dates, into: &lines)
        section("Identification", analysis.identification, into: &lines)
        lines.append("")
        lines.append("-- Contents (stored slots)")
        for kind in analysis.inventory {
            let note = kind.duplicateSlots.isEmpty ? "" : " · \(kind.duplicateSlots.count) sent twice"
            let work = kind.workBufferDumps > 0 ? " · +\(kind.workBufferDumps) work buffer" : ""
            lines.append("  \(kind.kind.plural.padding(toLength: 9, withPad: " ", startingAt: 0)) \(kind.uniqueSlots)/\(kind.kind.projectSlots)\(note)\(work)")
        }
        let sounds = analysis.sounds
        lines.append("  Sounds holding data: \(sounds.usedSounds.count) · empty slots: \(sounds.emptySlots) · kit track Sounds: \(sounds.kitTrackSounds)")
        section("Sound Library questions", sounds.answers, into: &lines)
        let failed = analysis.failedDumps
        lines.append("")
        lines.append("-- Validation: \(analysis.rytmDumps.count - failed.count)/\(analysis.rytmDumps.count) Rytm dumps pass checksum + length")
        failed.forEach { lines.append("  message \($0.index + 1) @\($0.offset): \($0.typeLabel) \($0.check.label)") }
        analysis.truncated.forEach { lines.append("  cut off @\($0.offset), \($0.length) bytes: \($0.reason)") }
        if listSlots {
            lines.append("")
            lines.append("-- Objects")
            for object in analysis.objects {
                lines.append("  #\(String(format: "%03d", object.messageIndex + 1)) \(object.slotLabel): \(object.summary)")
                for (track, sound) in (object.kit?.tracks ?? []).enumerated() {
                    lines.append("        track \(track + 1): \(sound.displayName) · \(sound.machineName)")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    /// - Parameter comparison: the comparison of backups A and B.
    /// - Returns: the report text.
    public static func render(_ comparison: BackupComparison, left: String, right: String) -> String {
        var lines = ["== Compare A: \(left)  ↔  B: \(right)"]
        for row in comparison.rows where row.left + row.right > 0 {
            lines.append("  \(row.kind.plural.padding(toLength: 9, withPad: " ", startingAt: 0)) A \(row.left) · B \(row.right) · identical \(row.identical)")
        }
        lines.append(comparison.isIdentical ? "  Identical contents." : "  \(comparison.differences.count) slot difference(s)")
        comparison.differences.prefix(200).forEach { lines.append("  \($0.slotLabel) \($0.change.rawValue): \($0.left ?? "—") → \($0.right ?? "—")") }
        if !comparison.soundNamesOnlyLeft.isEmpty { lines.append("  Sound names only in A: \(comparison.soundNamesOnlyLeft.joined(separator: ", "))") }
        if !comparison.soundNamesOnlyRight.isEmpty { lines.append("  Sound names only in B: \(comparison.soundNamesOnlyRight.joined(separator: ", "))") }
        return lines.joined(separator: "\n")
    }

    private static func section(_ title: String, _ findings: [Finding], into lines: inout [String]) {
        lines.append("")
        lines.append("-- \(title)")
        for finding in findings {
            lines.append("  \(finding.title): \(finding.value) [\(finding.certainty.label)]")
            lines.append("      \(finding.basis)")
        }
    }
}
