import AppKit
import SwiftUI

/// Inspect › Export: copy chosen objects out of a file already on disk into a new .syx, bytes unchanged, with a
/// manifest of their original slots. Nothing comes from or goes to a device.
struct ExportSheet: View {
    let backup: LoadedBackup
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<Int> = []
    @State private var result: BackupVerification?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Export objects from \(backup.analysis.metadata.name)").font(.headline)
            Text(
                "Copies the selected dumps byte for byte into a new file. The source file is not changed. This exports a file you already have; to retrieve data from the Rytm use the Backup tab."
            )
            .font(.caption).foregroundStyle(.secondary)
            ObjectPicker(objects: backup.analysis.objects, selected: $selected).frame(minHeight: 320)
            if let result {
                Label(result.summary, systemImage: result.passed ? "checkmark.seal" : "exclamationmark.triangle")
                    .foregroundStyle(result.passed ? .green : .red).font(.caption)
            }
            if let error { Text(error).foregroundStyle(.red).font(.caption) }
            HStack {
                if let result { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([result.syxURL]) } }
                Spacer()
                Button("Close") { dismiss() }
                Button("Export \(selected.count)…") { export() }.buttonStyle(.borderedProminent).disabled(selected.isEmpty)
            }
        }
        .padding(16)
        .frame(width: 760, height: 560)
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = BackupWriter.defaultName("export") + ".syx"
        panel.directoryURL = BackupFolders.exports
        try? FileManager.default.createDirectory(at: BackupFolders.exports, withIntermediateDirectories: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let messages = backup.analysis.messages.filter { selected.contains($0.index) }
        let manifest = BackupManifest(
            origin: .fileExport, source: backup.url.path, deviceID: messages.first?.deviceID.map(Int.init), note: "", requested: [], missing: [],
            messages: messages)
        do {
            result = try BackupWriter.write(
                messages.map(\.bytes), manifest: manifest, to: url.deletingLastPathComponent(), baseName: url.deletingPathExtension().lastPathComponent)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
