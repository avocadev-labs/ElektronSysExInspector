import AppKit
import SwiftUI

/// Everything about one backup, top to bottom: verdict, dates, identification, contents, Sounds, technical panel.
struct BackupDetailView: View {
    let backup: LoadedBackup
    @State private var showTechnical = false

    private var analysis: BackupAnalysis { backup.analysis }

    var body: some View {
        List {
            VerdictCard(analysis: analysis).listRowSeparator(.hidden)
            FileSection(metadata: analysis.metadata, messages: analysis.messages.count)
            FindingsSection(title: "Dates", findings: analysis.dates)
            FindingsSection(title: "Identification", findings: analysis.identification)
            ContentsSection(analysis: analysis)
            FindingsSection(title: "Sound Library", findings: analysis.sounds.answers)
            ObjectSections(analysis: analysis)
            Section {
                DisclosureGroup("Technical inspector: \(analysis.messages.count) messages", isExpanded: $showTechnical) {
                    if showTechnical { TechnicalPanel(analysis: analysis) }
                }
            }
        }
        .navigationTitle(analysis.metadata.name)
        .toolbar {
            ToolbarItem {
                Button("Copy report", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(TextReport.render(analysis, listSlots: true), forType: .string)
                }
            }
        }
    }
}

private struct VerdictCard: View {
    let analysis: BackupAnalysis

    var body: some View {
        let assessment = analysis.assessment
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(assessment.verdict.rawValue).font(.title2.weight(.semibold))
                CertaintyBadge(certainty: assessment.certainty)
            }
            Text(assessment.scope).font(.title3)
            ForEach(assessment.reasons, id: \.self) { Text("• \($0)").foregroundStyle(.secondary) }
            HStack(spacing: 14) {
                ForEach(BackupVerdict.allCases, id: \.self) { verdict in
                    Label(verdict.rawValue, systemImage: verdict == assessment.verdict ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(verdict == assessment.verdict ? Color.primary : Color.secondary)
                        .font(.caption)
                }
            }
            .padding(.top, 4)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct FileSection: View {
    let metadata: FileMetadata
    let messages: Int

    var body: some View {
        Section {
            LabeledContent("Filename", value: metadata.name)
            LabeledContent("Location", value: metadata.path).textSelection(.enabled)
            LabeledContent("File size", value: "\(metadata.size.formatted()) bytes")
            LabeledContent("SysEx messages", value: messages.formatted())
        } header: {
            SectionTitle("File")
        }
    }
}

private struct ContentsSection: View {
    let analysis: BackupAnalysis

    var body: some View {
        Section {
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 4) {
                GridRow {
                    Text("Object").bold(); Text("Stored slots").bold(); Text("Status").bold(); Text("Work buffer").bold()
                }
                ForEach(analysis.inventory, id: \.kind) { row in
                    GridRow {
                        Text(row.kind.plural)
                        Text("\(row.uniqueSlots) / \(row.kind.projectSlots)").monospacedDigit()
                        Text(status(row)).foregroundStyle(row.isPresent ? .primary : .secondary)
                        Text(row.workBufferDumps > 0 ? "\(row.workBufferDumps)" : "—").foregroundStyle(.secondary)
                    }
                }
            }
            LabeledContent("Projects", value: projectText)
            LabeledContent("Sounds with data / empty slots", value: "\(analysis.sounds.usedSounds.count) / \(analysis.sounds.emptySlots)")
            LabeledContent("Track Sounds inside kits", value: "\(analysis.sounds.kitTrackSounds)")
            LabeledContent("Other SysEx messages", value: "\(analysis.otherMessages.count)")
        } header: {
            SectionTitle("Contents")
        }
    }

    private var projectText: String {
        if analysis.assessment.completeProject { return "1 complete project (name not stored in SysEx)" }
        return analysis.inventory.contains(where: \.isPresent) ? "Project data, project identity not stored in SysEx" : "None"
    }

    private func status(_ row: KindInventory) -> String {
        guard row.isPresent else { return "not included" }
        if row.isComplete { return "all slots" }
        var parts = ["\(row.missingSlots.count) missing"]
        if !row.duplicateSlots.isEmpty { parts.append("\(row.duplicateSlots.count) sent twice") }
        return parts.joined(separator: ", ")
    }
}
