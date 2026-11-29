import SwiftUI

@main
struct InspectorApp: App {
    @State private var inspector = InspectorModel()
    @State private var device = DeviceModel()
    @State private var backup = BackupModel()
    @State private var restore = RestoreModel()
    @State private var tab = AppTab.inspect

    var body: some Scene {
        WindowGroup("Elektron SysEx Inspector") {
            RootView(inspector: inspector, device: device, backup: backup, restore: restore, tab: $tab)
                .frame(minWidth: WindowPlacement.minimumSize.width, minHeight: WindowPlacement.minimumSize.height)
                .placedWithinVisibleScreen()
                .onOpenURL { inspector.open([$0]) }
                .onAppear(perform: applyLaunchOptions)
        }
        .defaultSize(WindowPlacement.preferredSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open…") {
                    tab = .inspect
                    inspector.presentOpenPanel()
                }
                .keyboardShortcut("o")
            }
        }
    }

    /// `open -a "Elektron SysEx Inspector" --args -tab restore -restoreFile x.syx -simulatorSeed y.syx`: macOS puts
    /// `-key value` arguments into UserDefaults' argument domain. None of these can send anything: MIDI output stays Off.
    private func applyLaunchOptions() {
        let defaults = UserDefaults.standard
        if let path = defaults.string(forKey: "simulatorSeed"), let analysis = try? BackupAnalysis.load(URL(fileURLWithPath: path)) {
            device.useSimulator = true
            device.seedSimulator(analysis)
        }
        if let path = defaults.string(forKey: "inspectFile") { inspector.open([URL(fileURLWithPath: path)]) }
        if let path = defaults.string(forKey: "restoreFile") {
            restore.load(URL(fileURLWithPath: path))
            tab = .restore
        }
        switch defaults.string(forKey: "tab") {
        case "backup": tab = .backup
        case "restore": tab = .restore
        default: break
        }
    }
}
