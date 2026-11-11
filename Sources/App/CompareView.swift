import SwiftUI

/// Side-by-side comparison of the two selected backups.
struct CompareView: View {
    let left: LoadedBackup
    let right: LoadedBackup
    private let comparison: BackupComparison

    init(left: LoadedBackup, right: LoadedBackup) {
        self.left = left
        self.right = right
        comparison = BackupComparison(left.analysis, right.analysis)
    }

    var body: some View {
        List {
            Section {
                LabeledContent("A", value: "\(left.analysis.metadata.name) · \(left.analysis.assessment.scope)")
                LabeledContent("B", value: "\(right.analysis.metadata.name) · \(right.analysis.assessment.scope)")
                Text(comparison.isIdentical ? "Both backups hold identical objects." : "\(comparison.differences.count) slot difference(s).")
                    .font(.title3)
            } header: {
                SectionTitle("Compare")
            }
            Section {
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 4) {
                    GridRow {
                        Text("Object").bold(); Text("A").bold(); Text("B").bold(); Text("Identical").bold()
                    }
                    ForEach(comparison.rows) { row in
                        GridRow {
                            Text(row.kind.plural)
                            Text("\(row.left)").monospacedDigit()
                            Text("\(row.right)").monospacedDigit()
                            Text("\(row.identical)").monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                SectionTitle("Included objects (stored slots)")
            }
            if !comparison.soundNamesOnlyLeft.isEmpty || !comparison.soundNamesOnlyRight.isEmpty {
                Section {
                    LabeledContent("Missing in B (only in A)", value: comparison.soundNamesOnlyLeft.joined(separator: ", "))
                    LabeledContent("Added in B (only in B)", value: comparison.soundNamesOnlyRight.joined(separator: ", "))
                } header: {
                    SectionTitle("Sound names (pool + kit tracks)")
                }
            }
            if !comparison.differences.isEmpty {
                Section {
                    Table(comparison.differences) {
                        TableColumn("Slot", value: \.slotLabel).width(110)
                        TableColumn("Change") { Text($0.change.rawValue) }.width(80)
                        TableColumn("A") { Text($0.left ?? "—") }
                        TableColumn("B") { Text($0.right ?? "—") }
                    }
                    .frame(height: 360)
                } header: {
                    SectionTitle("Slot differences")
                }
            }
        }
        .navigationTitle("Compare")
    }
}
