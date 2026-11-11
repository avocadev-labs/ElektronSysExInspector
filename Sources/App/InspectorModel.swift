import AppKit
import Observation
import UniformTypeIdentifiers

/// One file in the sidebar.
struct LoadedBackup: Identifiable, Sendable {
    let id = UUID()
    let url: URL
    let analysis: BackupAnalysis
}

/// The loaded backups and the sidebar selection. Files are only ever read.
@MainActor @Observable
final class InspectorModel {
    private(set) var backups: [LoadedBackup] = []
    var selection: Set<LoadedBackup.ID> = []
    private(set) var loading = 0
    private(set) var errors: [String] = []

    var selected: [LoadedBackup] { backups.filter { selection.contains($0.id) } }
    /// The two selected backups, in sidebar order, when exactly two are selected.
    var comparePair: (LoadedBackup, LoadedBackup)? {
        let pair = selected
        return pair.count == 2 ? (pair[0], pair[1]) : nil
    }

    /// Analyses each URL off the main thread and adds it; a file already loaded is re-read in place.
    /// - Parameter urls: local .syx files (other files are still read and reported as non-SysEx).
    func open(_ urls: [URL]) {
        for url in urls where url.isFileURL {
            loading += 1
            Task {
                let result = await Task.detached(priority: .userInitiated) { Result { try BackupAnalysis.load(url) } }.value
                loading -= 1
                switch result {
                case .success(let analysis): add(LoadedBackup(url: url, analysis: analysis))
                case .failure(let error): errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
        }
    }

    private func add(_ backup: LoadedBackup) {
        backups.removeAll { $0.url == backup.url }
        backups.append(backup)
        if selection.count < 2 { selection.insert(backup.id) } else { selection = [backup.id] }
    }

    func remove(_ ids: Set<LoadedBackup.ID>) {
        backups.removeAll { ids.contains($0.id) }
        selection.subtract(ids)
    }

    func dismissErrors() { errors = [] }

    func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "syx") ?? .data, .data]
        if panel.runModal() == .OK { open(panel.urls) }
    }
}
