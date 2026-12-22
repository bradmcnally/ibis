import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct IbisStudioKey: FocusedValueKey {
  typealias Value = Studio
}
extension FocusedValues {
  var ibisStudio: Studio? {
    get { self[IbisStudioKey.self] }
    set { self[IbisStudioKey.self] = newValue }
  }
}

@main struct BookRestorerApp: App {
  @NSApplicationDelegateAdaptor(IbisAppDelegate.self) private var appDelegate
  var body: some Scene {
    WindowGroup("Ibis", id: "studio") { StudioView() }
      .defaultSize(width: 1280, height: 840)
      .windowToolbarStyle(.unified)
      .windowResizability(.contentMinSize)
      .commands { IbisMenuCommands() }
  }
}
