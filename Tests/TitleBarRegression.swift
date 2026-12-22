import AppKit

@main struct TitleBarRegression {
  @MainActor static func main() {
    precondition(TitleBarDoubleClickAction.resolve("Fill") == .fill)
    precondition(TitleBarDoubleClickAction.resolve("Maximize") == .zoom)
    precondition(TitleBarDoubleClickAction.resolve("Zoom") == .zoom)
    precondition(TitleBarDoubleClickAction.resolve("Minimize") == .minimize)
    precondition(TitleBarDoubleClickAction.resolve("None") == .none)
    precondition(TitleBarDoubleClickAction.resolve(nil) == .zoom)
    precondition(TitleBarDoubleClickAction.resolve(nil, legacyMinimize: true) == .minimize)
    precondition(TitleBarDoubleClickAction.resolve("Unknown") == .none)
    // The document can extend underneath the header at high zoom.
    // The boundary is always the window's native content layout rect,
    // not the scroll view's bounds, document position or sidebars.
    let window = NSSize(width: 1280, height: 840)
    let layout = NSRect(x: 0, y: 0, width: 1280, height: 790)
    for x in [CGFloat(0), 190, 640, 975, 1279] {
      precondition(
        WindowTitleBar.contains(
          NSPoint(x: x, y: 810), contentLayoutRect: layout, windowSize: window))
      precondition(
        WindowTitleBar.contains(
          NSPoint(x: x, y: 790), contentLayoutRect: layout, windowSize: window))
      precondition(
        !WindowTitleBar.contains(
          NSPoint(x: x, y: 789), contentLayoutRect: layout, windowSize: window))
    }
    precondition(
      !WindowTitleBar.contains(
        NSPoint(x: -1, y: 810), contentLayoutRect: layout, windowSize: window))
    precondition(
      !WindowTitleBar.contains(
        NSPoint(x: 1280, y: 810), contentLayoutRect: layout, windowSize: window))
    precondition(
      !WindowTitleBar.contains(
        NSPoint(x: 640, y: 840), contentLayoutRect: layout, windowSize: window))
    print("Title bar system preference mapping and canvas/header boundary verified.")
  }
}
