import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor enum IbisOpenPanel {
  static func make() -> NSOpenPanel {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [
      .pdf, UTType(exportedAs: "local.bookrestorer.project", conformingTo: .json),
    ]
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    return panel
  }
}

/// Reopening from the Dock should restore the picker when no document is open.
@MainActor final class IbisAppDelegate: NSObject, NSApplicationDelegate {
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    WindowLifecycle.terminate()
  }
  static var openStudio: (() -> Void)?

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    false
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    guard !flag, sender.modalWindow == nil, let open = Self.openStudio else { return true }
    open()
    return false
  }
}

/// Keep each new editor invisible until a document is opened. A standalone
/// AppKit panel (not a sheet on an empty editor) is the first visible window.
struct LaunchFilePicker: NSViewRepresentable {
  @ObservedObject var model: Studio
  @Environment(\.openWindow) private var openWindow

  func makeNSView(context: Context) -> PickerHost {
    let action = openWindow
    IbisAppDelegate.openStudio = { action(id: "studio") }
    return PickerHost(model: model)
  }

  func updateNSView(_ view: PickerHost, context: Context) {
    view.documentChanged()
  }

  static func dismantleNSView(_ view: PickerHost, coordinator: ()) {
    view.detach()
  }
}

enum LaunchPickerOutcome: Equatable {
  case reveal, retry, close

  static func resolve(hasDocument: Bool, accepted: Bool) -> Self {
    if hasDocument { return .reveal }
    return accepted ? .retry : .close
  }
}

@MainActor final class PickerHost: NSView {
  private let model: Studio
  private lazy var lifecycle = WindowLifecycle(model)
  private weak var editor: NSWindow?
  private var panel: NSOpenPanel?
  private var waiting = false
  private var started = false
  private var finished = false

  // Consume a launch pathname once, rather than reopening it in every
  // subsequent window created with File > New or Command-O.
  private static var pendingRecentURL: URL?
  static func openRecentOnNextWindow(_ url: URL) { pendingRecentURL = url }

  private static var launchPath = CommandLine.arguments.dropFirst().first {
    ["pdf", "ibis"].contains(URL(fileURLWithPath: $0).pathExtension.lowercased())
  }

  init(model: Studio) {
    self.model = model
    super.init(frame: .zero)
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    super.viewWillMove(toWindow: newWindow)
    guard !finished, let newWindow else { return }
    editor = newWindow
    lifecycle.attach(newWindow)
    // Hide before the scene can be presented, including its title bar.
    if model.url == nil { newWindow.alphaValue = 0 }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil {
      DispatchQueue.main.async { [weak self] in self?.start() }
    }
  }

  func documentChanged() {
    guard !finished else { return }
    if model.url == nil && !model.verifying && waiting {
      waiting = false
      DispatchQueue.main.async { [weak self] in
        self?.reportFailure()
        self?.started = false
        self?.start()
      }
    }
    guard model.url != nil else { return }
    DispatchQueue.main.async { [weak self] in self?.reveal() }
  }

  private func start() {
    guard !finished, !started, let editor, window === editor else { return }
    lifecycle.attach(editor)
    started = true
    if model.url != nil {
      Self.pendingRecentURL = nil
      Self.launchPath = nil
      reveal()
      return
    }

    editor.orderOut(nil)
    if model.verifying {
      waiting = true
      return
    }
    if Self.pendingRecentURL == nil, Self.launchPath == nil {
      while let file = Recovery.pending.popLast() {
        let alert = NSAlert()
        alert.messageText = "Recover unsaved edits?"
        alert.informativeText = (try? IbisProject.read(file).sourcePath) ?? file.path
        alert.addButton(withTitle: "Recover")
        alert.addButton(withTitle: "Later")
        alert.addButton(withTitle: "Discard")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
          model.openFile(file, recovery: true)
          waiting = true
          return
        case .alertThirdButtonReturn: Recovery.remove(file)
        default: break
        }
      }
    }
    if let recent = Self.pendingRecentURL {
      Self.pendingRecentURL = nil
      Self.launchPath = nil
      model.openFile(recent)
      if model.verifying {
        waiting = true
        return
      }
      if model.url != nil {
        reveal()
        return
      }
      reportFailure()
    }
    if let path = Self.launchPath {
      Self.launchPath = nil
      model.openFile(URL(fileURLWithPath: path))
      if model.verifying {
        waiting = true
        return
      }
      if model.url != nil {
        reveal()
        return
      }
      reportFailure()
    }

    let picker = IbisOpenPanel.make()
    panel = picker
    let accepted = picker.runModal() == .OK
    panel = nil
    // An incoming Finder open event may have already opened a document
    // while the picker was active.
    guard !finished else { return }
    if model.url == nil, accepted, let url = picker.url {
      model.openFile(url)
    }
    if model.verifying {
      waiting = true
      return
    }
    switch LaunchPickerOutcome.resolve(hasDocument: model.url != nil, accepted: accepted) {
    case .reveal:
      reveal()
    case .retry:
      reportFailure()
      started = false
      DispatchQueue.main.async { [weak self] in self?.start() }
    case .close:
      finished = true
      editor.orderOut(nil)
      editor.close()
    }
  }

  private func reportFailure() {
    guard let message = model.error else { return }
    model.error = nil
    let alert = NSAlert()
    alert.messageText = "Couldn’t open document"
    alert.informativeText = message
    alert.runModal()
  }

  private func reveal() {
    guard !finished, let editor, model.url != nil else { return }
    finished = true
    panel?.cancel(nil)
    editor.alphaValue = 1
    editor.makeKeyAndOrderFront(nil)
  }

  func detach() {
    finished = true
    panel?.cancel(nil)
  }
}
