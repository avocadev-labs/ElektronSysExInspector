import CoreGraphics

func windowPlacementTests() {
    // 14" MacBook Pro default scaling with the Dock at the bottom: 1512×982 points, ~37 pt menu bar, ~70 pt Dock.
    let laptop = CGRect(x: 0, y: 70, width: 1512, height: 875)
    let margin = WindowPlacement.margin

    let restoredFromBigScreen = CGRect(x: 320, y: 84, width: 1280, height: 908)
    let fitted = WindowPlacement.frame(current: restoredFromBigScreen, visible: laptop)
    expect(laptop.insetBy(dx: margin, dy: margin).contains(fitted), "oversized window is fitted inside the margins")
    expectEqual(laptop.maxY - fitted.maxY, margin, "title bar keeps its clearance below the menu bar")
    expectEqual(fitted.width, 1280, "width that already fits is kept")
    expectEqual(fitted.midX, laptop.midX, "fitted window is centred horizontally")

    let flushUnderMenuBar = CGRect(x: 100, y: laptop.maxY - 600, width: 1100, height: 600)
    let lowered = WindowPlacement.frame(current: flushUnderMenuBar, visible: laptop)
    expectEqual(lowered.size, flushUnderMenuBar.size, "a window that fits keeps its size when moved off the menu bar")
    expect(lowered.maxY <= laptop.maxY - margin, "a window flush against the menu bar is moved down")

    let userPlaced = CGRect(x: 60, y: 120, width: 1100, height: 700)
    expectEqual(WindowPlacement.frame(current: userPlaced, visible: laptop), userPlaced, "a position inside the margins is kept")

    let external = CGRect(x: -1920, y: -87, width: 1920, height: 1049)
    let moved = WindowPlacement.frame(current: restoredFromBigScreen, visible: external)
    expect(external.insetBy(dx: margin, dy: margin).contains(moved), "a window is moved onto its screen, including negative origins")
}
