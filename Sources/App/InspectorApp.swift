import SwiftUI

@main
struct InspectorApp: App {
    @State private var model = InspectorModel()

    var body: some Scene {
        WindowGroup("Elektron SysEx Inspector") {
            ContentView(model: model)
                .frame(minWidth: 900, minHeight: 600)
                .onOpenURL { model.open([$0]) }
        }
        .defaultSize(width: 1180, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open…") { model.presentOpenPanel() }.keyboardShortcut("o")
            }
        }
    }
}
