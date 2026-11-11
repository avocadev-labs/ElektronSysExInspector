import SwiftUI

enum AppTab: Hashable {
    case inspect, backup, restore
}

/// The three tabs: Inspect (read-only analysis), Backup (retrieve from the Rytm), Restore (send to the Rytm).
struct RootView: View {
    @Bindable var inspector: InspectorModel
    let device: DeviceModel
    let backup: BackupModel
    let restore: RestoreModel
    @Binding var tab: AppTab

    var body: some View {
        TabView(selection: $tab) {
            ContentView(model: inspector) { url in
                restore.load(url)
                tab = .restore
            }
            .tabItem { Label("Inspect", systemImage: "doc.text.magnifyingglass") }
            .tag(AppTab.inspect)
            BackupView(model: backup, device: device) { url in
                inspector.open([url])
                tab = .inspect
            }
            .tabItem { Label("Backup", systemImage: "arrow.down.doc") }
            .tag(AppTab.backup)
            RestoreView(model: restore, device: device)
                .tabItem { Label("Restore", systemImage: "arrow.up.doc") }
                .tag(AppTab.restore)
        }
    }
}
