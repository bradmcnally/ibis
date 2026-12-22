import AppKit
import SwiftUI

@main struct RegionToolSelectorRegression {
  @MainActor static func main() {
    _ = NSApplication.shared
    var selection = RegionTreatment.photo
    let binding = Binding(get: { selection }, set: { selection = $0 })
    let host = NSHostingView(rootView: RegionToolSelector(selection: binding))
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 280, height: 60),
      styleMask: [.titled], backing: .buffered, defer: true)
    window.contentView = host
    window.isReleasedWhenClosed = false
    window.alphaValue = 0
    window.orderFront(nil)
    defer {
      window.orderOut(nil)
      window.close()
    }
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
    window.layoutIfNeeded()
    func find(_ v: NSView) -> NSSegmentedControl? {
      if let c = v as? NSSegmentedControl { return c }
      return v.subviews.compactMap(find).first
    }
    guard let picker = find(host) else { fatalError("Native region selector missing") }
    let cases = RegionTreatment.allCases
    precondition(picker.segmentCount == cases.count && picker.selectedSegment == 0)
    for (index, treatment) in cases.enumerated() {
      precondition(picker.label(forSegment: index) == treatment.rawValue)
      precondition(picker.image(forSegment: index) != nil)
      picker.selectedSegment = index
      precondition(picker.sendAction(picker.action, to: picker.target))
      precondition(selection == treatment)
    }
    print(
      "Photo, Sketch and Paper segments have matching labels and icons; selection binding verified."
    )
  }
}
