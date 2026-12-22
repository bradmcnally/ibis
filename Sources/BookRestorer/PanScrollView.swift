import AppKit
import SwiftUI

/// Native scroll view, with temporary hand-tool gestures before SwiftUI receives
/// pointer input. Ordinary left drag is still delivered to the comparison control.
struct PanScrollView<Content: View>: NSViewRepresentable {
  let layout: CanvasLayout
  var documentSize: CGSize { layout.documentSize }
  @Binding var zoom: Double
  let content: Content

  init(layout: CanvasLayout, zoom: Binding<Double>, @ViewBuilder content: () -> Content) {
    self.layout = layout
    self._zoom = zoom
    self.content = content()
  }

  func makeCoordinator() -> Coordinator { Coordinator(zoom: $zoom, layout: layout) }

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.automaticallyAdjustsContentInsets = false
    scroll.scrollerInsets = NSEdgeInsets(
      top: layout.insets.top, left: layout.insets.left,
      bottom: layout.insets.bottom, right: layout.insets.right)
    scroll.borderType = .noBorder
    scroll.hasHorizontalScroller = true
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.scrollerStyle = .overlay
    configureCompactScrollers(scroll)
    scroll.horizontalScrollElasticity = .none
    scroll.verticalScrollElasticity = .none
    let host = NSHostingView(rootView: content)
    host.sizingOptions = []
    host.frame = CGRect(origin: .zero, size: documentSize)
    scroll.documentView = host
    context.coordinator.attach(to: scroll)
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    guard let host = scroll.documentView as? NSHostingView<Content> else { return }
    configureCompactScrollers(scroll)
    let clip = scroll.contentView
    let oldLayout = context.coordinator.layout
    let visible = clip.bounds
    let flipped = clip.isFlipped
    let oldView = oldLayout.unobscuredRect(in: visible, flipped: flipped)
    let center = oldLayout.relativePoint(
      CGPoint(x: oldView.midX, y: oldView.midY), flipped: flipped)
    host.rootView = content
    context.coordinator.zoom = $zoom
    context.coordinator.layout = layout
    if oldLayout != layout || host.frame.size != documentSize {
      scroll.scrollerInsets = NSEdgeInsets(
        top: layout.insets.top, left: layout.insets.left,
        bottom: layout.insets.bottom, right: layout.insets.right)
      host.setFrameSize(documentSize)
      let origin: CGPoint
      if let anchor = context.coordinator.takeAnchor() {
        let point = layout.documentPoint(anchor.imagePoint, flipped: flipped)
        origin = CGPoint(x: point.x - anchor.viewportOffset.x, y: point.y - anchor.viewportOffset.y)
      } else {
        let point = layout.documentPoint(center, flipped: flipped)
        let newView = layout.unobscuredRect(
          in: CGRect(origin: .zero, size: clip.bounds.size), flipped: flipped)
        origin = CGPoint(x: point.x - newView.midX, y: point.y - newView.midY)
      }
      clip.scroll(
        to: clip.constrainBoundsRect(CGRect(origin: origin, size: clip.bounds.size)).origin)
      scroll.reflectScrolledClipView(clip)
    }

  }

  static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
    coordinator.detach()
  }

  final class Coordinator {
    var zoom: Binding<Double>
    var layout: CanvasLayout
    struct ZoomAnchor {
      let imagePoint: CGPoint
      let viewportOffset: CGPoint
    }
    private var pendingAnchor: ZoomAnchor?
    init(zoom: Binding<Double>, layout: CanvasLayout) {
      self.zoom = zoom
      self.layout = layout
    }
    func takeAnchor() -> ZoomAnchor? {
      defer { pendingAnchor = nil }
      return pendingAnchor
    }
    private weak var scroll: NSScrollView?
    private var monitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var spaceDown = false
    private var dragButton: Int?
    private var startPoint = CGPoint.zero
    private var startOrigin = CGPoint.zero

    func attach(to scroll: NSScrollView) {
      self.scroll = scroll
      monitor = NSEvent.addLocalMonitorForEvents(matching: [
        .keyDown, .keyUp, .leftMouseDown, .leftMouseDragged, .leftMouseUp,
        .otherMouseDown, .otherMouseDragged, .otherMouseUp, .scrollWheel,
      ]) { [weak self] event in
        guard let self else { return event }
        return self.handle(event)
      }
      resignObserver = NotificationCenter.default.addObserver(
        forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
      ) { [weak self] note in
        guard let self, let window = note.object as? NSWindow, window == self.scroll?.window else {
          return
        }
        self.reset()
      }
    }

    func detach() {
      reset()
      if let monitor { NSEvent.removeMonitor(monitor) }
      if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
      monitor = nil
      resignObserver = nil
      scroll = nil
    }

    private func reset() {
      let active = spaceDown || dragButton != nil
      spaceDown = false
      dragButton = nil
      if active { NSCursor.arrow.set() }
    }

    private func pointerInCanvas(_ window: NSWindow, _ point: CGPoint) -> Bool {
      guard let clip = scroll?.contentView else { return false }
      return layout.unobscuredRect(in: clip.bounds, flipped: clip.isFlipped).contains(
        clip.convert(point, from: nil))
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
      guard let scroll, let window = scroll.window, event.window == window else { return event }
      let clip = scroll.contentView

      switch event.type {
      case .scrollWheel:
        guard event.modifierFlags.contains(.command),
          pointerInCanvas(window, event.locationInWindow)
        else { return event }
        let delta = event.scrollingDeltaY
        guard delta != 0 else { return nil }
        let scale = exp(delta * (event.hasPreciseScrollingDeltas ? 0.018 : 0.12))
        let newZoom = min(4.0, max(1.0, zoom.wrappedValue * scale))
        guard abs(newZoom - zoom.wrappedValue) > 0.0001 else { return nil }
        let point = clip.convert(event.locationInWindow, from: nil)
        pendingAnchor = ZoomAnchor(
          imagePoint: layout.relativePoint(point, flipped: clip.isFlipped),
          viewportOffset: CGPoint(x: point.x - clip.bounds.minX, y: point.y - clip.bounds.minY)
        )
        zoom.wrappedValue = newZoom
        return nil
      case .keyDown:
        guard event.keyCode == 49,
          event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else { return event }
        if spaceDown { return nil }
        guard !(window.firstResponder is NSTextView),
          pointerInCanvas(window, window.convertPoint(fromScreen: NSEvent.mouseLocation))
        else { return event }
        spaceDown = true
        NSCursor.openHand.set()
        return nil
      case .keyUp:
        guard event.keyCode == 49, spaceDown else { return event }
        spaceDown = false
        if dragButton == nil { NSCursor.arrow.set() }
        return nil
      case .leftMouseDown, .otherMouseDown:
        let isMiddle = event.type == .otherMouseDown && event.buttonNumber == 2
        let isSpaceLeft = event.type == .leftMouseDown && spaceDown
        guard isMiddle || isSpaceLeft, pointerInCanvas(window, event.locationInWindow) else {
          return event
        }
        dragButton = event.buttonNumber
        startPoint = event.locationInWindow
        startOrigin = clip.bounds.origin
        NSCursor.closedHand.set()
        return nil
      case .leftMouseDragged, .otherMouseDragged:
        guard dragButton == event.buttonNumber else { return event }
        let dx = event.locationInWindow.x - startPoint.x
        let dy = event.locationInWindow.y - startPoint.y
        let proposed = CGPoint(
          x: startOrigin.x - dx, y: startOrigin.y + (clip.isFlipped ? dy : -dy))
        let bounds = clip.constrainBoundsRect(CGRect(origin: proposed, size: clip.bounds.size))
        clip.scroll(to: bounds.origin)
        scroll.reflectScrolledClipView(clip)
        NSCursor.closedHand.set()
        return nil
      case .leftMouseUp, .otherMouseUp:
        guard dragButton == event.buttonNumber else { return event }
        dragButton = nil
        if spaceDown { NSCursor.openHand.set() } else { NSCursor.arrow.set() }
        return nil
      default:
        return event
      }
    }
  }
}
