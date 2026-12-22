import AppKit
import SwiftUI

/// Offscreen AppKit window exercising the real thumbnail sidebar's layout.
@main struct SidebarFilterRegression {
  @MainActor static func main() {
    _ = NSApplication.shared
    // Selection remains consistent after filtering. Shift uses the
    // visible order, not absolute page numbers; command toggles a page.
    let visible = [1, 4, 7, 9]
    precondition(
      SidebarSelection.afterClick(
        7, visible: visible, selected: [1], anchor: 1, command: false, shift: true) == [1, 4, 7])
    precondition(
      SidebarSelection.afterClick(
        9, visible: visible, selected: [1, 4], anchor: 1, command: true, shift: false) == [1, 4, 9])
    precondition(
      SidebarSelection.afterClick(
        4, visible: visible, selected: [1, 4], anchor: 1, command: true, shift: false) == [1])
    precondition(
      SidebarSelection.afterClick(
        7, visible: visible, selected: [0], anchor: 0, command: false, shift: true) == [7])
    let model = Studio()
    let standard = Adjustments.standard
    model.pages = (0..<40).map { i in
      return PageEntry(id: i, recommended: standard, current: standard, reviewed: i % 3 == 0)
    }
    model.selectBatch([0, 1, 2])
    let host = NSHostingView(rootView: SidebarThumbnailList(model: model))
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 190, height: 520),
      styleMask: [.titled, .resizable], backing: .buffered, defer: true)
    window.contentView = host
    window.isReleasedWhenClosed = false
    // Transparent window participates in AppKit's display cycle without
    // showing a second UI or making it the user's active window.
    window.alphaValue = 0
    window.orderFront(nil)
    defer {
      window.orderOut(nil)
      window.close()
    }
    func containsHostedTable(_ view: NSView) -> Bool {
      view is NSTableView || view.subviews.contains(where: containsHostedTable)
    }
    let filters = ["All", "Needs Review", "Approved"]
    for i in 0..<120 {
      let filter = filters[i % filters.count]
      model.reviewFilter = filter
      precondition(
        SidebarThumbnailList(model: model).heading == (filter == "All" ? "Pages" : filter))
      model.select(i % model.pages.count)
      if i % 4 == 0 { model.togglePageApproval() }
      let width = CGFloat(140 + (i % 15) * 10)
      window.setContentSize(NSSize(width: width, height: 520))
      RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.004))
      window.layoutIfNeeded()
      window.displayIfNeeded()
      let expected = model.pages.filter {
        filter == "All" || ($0.reviewed == (filter == "Approved"))
      }.map(\.id)
      precondition(model.filteredPages.map(\.id) == expected)
      if containsHostedTable(host) {
        fatalError("Sidebar still uses the NSTableView layout path implicated in the crash")
      }
    }
    print(
      "120 offscreen filter changes, approval updates, page selections and width changes completed without an NSTableView."
    )
  }
}
