import AppKit
import SwiftUI

/// Configure the AppKit scroll view backing a SwiftUI panel without replacing
/// its native accessibility, scroll-wheel, drag, or scrollbar behavior.
struct PanelScrollChrome: ViewModifier {
  func body(content: Content) -> some View {
    content.overlay { ScrollProbe().allowsHitTesting(false).accessibilityHidden(true) }
  }
}

private struct ScrollProbe: NSViewRepresentable {
  func makeNSView(context: Context) -> ProbeView { ProbeView() }
  func updateNSView(_ view: ProbeView, context: Context) { view.schedule() }

  final class ProbeView: NSView {
    private var scheduled = false
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      schedule()
    }
    override func layout() {
      super.layout()
      schedule()
    }
    func schedule() {
      guard !scheduled else { return }
      scheduled = true
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.scheduled = false
        self.configure()
      }
    }
    private func configure() {
      guard let root = window?.contentView, bounds.width > 0, bounds.height > 0 else { return }
      let target = convert(bounds, to: nil)
      var best: (NSScrollView, CGFloat)?
      func visit(_ view: NSView) {
        if let scroll = view as? NSScrollView {
          let rect = scroll.convert(scroll.bounds, to: nil)
          let error =
            abs(rect.minX - target.minX) + abs(rect.maxX - target.maxX)
            + abs(rect.minY - target.minY) + abs(rect.maxY - target.maxY)
          // The canvas underlaps the panels; choose only a scroll
          // view whose bounds actually correspond to this panel.
          if error < 48 && (best == nil || error < best!.1) { best = (scroll, error) }
        }
        for child in view.subviews { visit(child) }
      }
      visit(root)
      if let scroll = best?.0 { configureCompactScrollers(scroll) }
    }
  }
}

func configureCompactScrollers(_ scroll: NSScrollView) {
  if scroll.scrollerStyle != .overlay { scroll.scrollerStyle = .overlay }
  if !scroll.autohidesScrollers { scroll.autohidesScrollers = true }
  let opacity: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 1 : 0.58
  for scroller in [scroll.verticalScroller, scroll.horizontalScroller].compactMap({ $0 }) {
    if scroller.controlSize != .small { scroller.controlSize = .small }
    // Keep AppKit's adaptive knob color, hover, tracking and overlay
    // fade. A view-level opacity reduces the brightness in either
    // appearance without replacing the native scrollbar.
    if scroller.knobStyle != .default { scroller.knobStyle = .default }
    if abs(scroller.alphaValue - opacity) > 0.001 { scroller.alphaValue = opacity }
  }
}
