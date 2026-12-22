import AppKit

/// Read the system preference at the time of the gesture, not at launch.
enum TitleBarDoubleClickAction: Equatable {
  case fill, zoom, minimize, none

  static func resolve(_ preference: String?, legacyMinimize: Bool = false) -> Self {
    switch preference?.lowercased() {
    case "fill": return .fill
    case "maximize", "zoom": return .zoom
    case "minimize": return .minimize
    case "none": return .none
    case nil: return legacyMinimize ? .minimize : .zoom
    default: return .none
    }
  }
}

/// Route blank title-bar presses to window chrome before the underlapping
/// SwiftUI document receives mouse-down. A transparent toolbar can display
/// the document behind it, but must never share its pointer gestures.
@MainActor final class WindowTitleBar {
  private var preFillFrame: NSRect?
  private weak var fillWindow: NSWindow?

  static func contains(_ point: NSPoint, contentLayoutRect: NSRect, windowSize: NSSize) -> Bool {
    point.y >= contentLayoutRect.maxY && point.y < windowSize.height && point.x >= 0
      && point.x < windowSize.width
  }

  func handle(_ event: NSEvent, in window: NSWindow, controlsHidden: Bool = false) -> Bool {
    guard event.type == .leftMouseDown,
      event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
      window.isMovable, window.attachedSheet == nil,
      !window.styleMask.contains(.fullScreen),
      let frameView = window.contentView?.superview
    else { return false }
    let point = event.locationInWindow
    guard
      Self.contains(
        point, contentLayoutRect: window.contentLayoutRect,
        windowSize: window.frame.size)
    else { return false }

    func contains(_ view: NSView) -> Bool {
      !view.isHiddenOrHasHiddenAncestor && view.bounds.contains(view.convert(point, from: nil))
    }
    for button in [
      NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton, .documentIconButton,
    ] {
      if let view = window.standardWindowButton(button), contains(view) { return false }
    }
    if !controlsHidden, let items = window.toolbar?.visibleItems {
      for item in items where item.itemIdentifier != .space && item.itemIdentifier != .flexibleSpace
      {
        if let view = item.view, contains(view) { return false }
      }
    }

    // Native toolbar controls sometimes have no custom NSToolbarItem.view.
    // Protect those and their subviews as well.
    var hit = frameView.hitTest(frameView.superview?.convert(point, from: nil) ?? point)
    while let current = hit, current !== frameView {
      if current is NSControl || current is NSTextView {
        return false
      }
      hit = current.superview
    }

    // Consume the initial press, not its mouse-up: Compare starts moving
    // on mouse-down (minimumDistance: 0). AppKit tracks the drag itself,
    // including motion that subsequently crosses into the canvas.
    if event.clickCount != 2 {
      window.performDrag(with: event)
      return true
    }

    let defaults = UserDefaults.standard
    let action = TitleBarDoubleClickAction.resolve(
      defaults.string(forKey: "AppleActionOnDoubleClick"),
      legacyMinimize: defaults.bool(forKey: "AppleMiniaturizeOnDoubleClick")
    )
    switch action {
    case .none: break
    case .minimize: window.performMiniaturize(nil)
    case .zoom: window.performZoom(nil)
    case .fill:
      guard let screen = window.screen else { return false }
      let target = screen.visibleFrame
      if fillWindow === window, let old = preFillFrame,
        abs(window.frame.minX - target.minX) < 2,
        abs(window.frame.minY - target.minY) < 2,
        abs(window.frame.width - target.width) < 2,
        abs(window.frame.height - target.height) < 2
      {
        window.setFrame(old, display: true, animate: true)
        preFillFrame = nil
      } else if window.styleMask.contains(.resizable) {
        fillWindow = window
        preFillFrame = window.frame
        window.setFrame(target, display: true, animate: true)
      }
    }
    return true
  }
}
