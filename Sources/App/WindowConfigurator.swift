import AppKit
import SwiftUI

extension View {
    /// Keeps the hosting window clear of the menu bar and Dock and freely draggable. Layout inside is untouched.
    func placedWithinVisibleScreen() -> some View {
        background(WindowConfigurator())
    }
}

/// Zero-size view that reaches its `NSWindow` once and fits it to the screen's visible area (see `WindowPlacement`).
private struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowHookView { WindowHookView() }
    func updateNSView(_ nsView: WindowHookView, context: Context) {}
}

private final class WindowHookView: NSView {
    private var placedWindow: NSWindow?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, window !== placedWindow else { return }
        placedWindow = window
        // SwiftUI applies the default or restored frame after inserting the view; place the window once that is done.
        DispatchQueue.main.async { Self.place(window) }
    }

    private static func place(_ window: NSWindow) {
        window.isMovable = true
        guard let screen = window.screen ?? NSScreen.main else { return }
        let target = WindowPlacement.frame(current: window.frame, visible: screen.visibleFrame)
        if target != window.frame { window.setFrame(target, display: true) }
    }
}
