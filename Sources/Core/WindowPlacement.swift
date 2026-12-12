import CoreGraphics

/// Window geometry for the main window. Pure: takes the screen's visible frame (AppKit coordinates, origin bottom-left,
/// already excluding the menu bar and Dock) and returns where the window should go.
public enum WindowPlacement {
    /// Size the window opens at when the screen has room for it.
    public static let preferredSize = CGSize(width: 1280, height: 880)
    /// Smallest content size the layout supports.
    public static let minimumSize = CGSize(width: 1000, height: 680)
    /// Clearance kept between the window and the menu bar, Dock and screen sides.
    public static let margin: CGFloat = 24

    /// The frame to show the window in.
    /// - Parameter current: the window's frame as opened (default size or one restored from a previous session).
    /// - Parameter visible: the target screen's `visibleFrame`.
    /// - Parameter margin: clearance from every edge of `visible`.
    /// - Returns: `current` unchanged when it already sits inside the margins, otherwise a frame shrunk to fit them and
    ///   centred, so the title bar never ends up under or flush against the menu bar.
    public static func frame(current: CGRect, visible: CGRect, margin: CGFloat = margin) -> CGRect {
        let usable = visible.insetBy(dx: margin, dy: margin)
        if usable.contains(current) { return current }
        let size = CGSize(width: min(current.width, usable.width), height: min(current.height, usable.height))
        let origin = CGPoint(x: (usable.midX - size.width / 2).rounded(), y: (usable.midY - size.height / 2).rounded())
        return CGRect(origin: origin, size: size)
    }
}
