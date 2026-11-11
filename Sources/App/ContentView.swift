import SwiftUI

struct ContentView: View {
    @Bindable var model: InspectorModel
    let onRestore: (URL) -> Void
    @State private var targeted = false

    var body: some View {
        NavigationSplitView {
            List(model.backups, selection: $model.selection) { backup in
                SidebarRow(backup: backup)
            }
            .contextMenu(forSelectionType: LoadedBackup.ID.self) { ids in
                Button("Remove") { model.remove(ids) }
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting(model.backups.filter { ids.contains($0.id) }.map(\.url))
                }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 260)
            .overlay { if model.backups.isEmpty { Text("Drop .syx files here").foregroundStyle(.secondary) } }
        } detail: {
            detail
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.open(urls)
            return !urls.isEmpty
        } isTargeted: {
            targeted = $0
        }
        .overlay { if targeted { RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: 3).padding(4) } }
        .toolbar {
            ToolbarItem { Button("Open…", systemImage: "folder") { model.presentOpenPanel() } }
            ToolbarItem { if model.loading > 0 { ProgressView().controlSize(.small) } }
        }
        .alert("Couldn't read a file", isPresented: .constant(!model.errors.isEmpty)) {
            Button("OK") { model.dismissErrors() }
        } message: {
            Text(model.errors.joined(separator: "\n"))
        }
    }

    @ViewBuilder private var detail: some View {
        if let (left, right) = model.comparePair {
            CompareView(left: left, right: right)
        } else if let backup = model.selected.first {
            BackupDetailView(backup: backup, onRestore: onRestore).id(backup.id)
        } else {
            ContentUnavailableView(
                "No backup selected", systemImage: "waveform.badge.magnifyingglass",
                description: Text("Drag one or more .syx files into the window. Select two to compare them. Files are only read, never changed."))
        }
    }
}

private struct SidebarRow: View {
    let backup: LoadedBackup

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(backup.analysis.metadata.name).lineLimit(1).truncationMode(.middle)
            Text(backup.analysis.assessment.scope).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding(.vertical, 2)
        .help(backup.url.path)
    }
}
