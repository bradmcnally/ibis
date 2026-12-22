import AppKit

extension Studio {
  enum CloseDecision { case save, discard, cancel }
  func prepareClose(decide: (() -> CloseDecision)? = nil) -> Bool {
    guard !exporting, !suspended else { return false }
    suspended = true
    stopSaving()
    finishSlider()
    guard isDirty, !pages.isEmpty else { return true }
    let decision = decide?() ?? prompt()
    if decision == .discard || (decision == .save && saveProject()) { return true }
    resumeSaving()
    return false
  }
  private func prompt() -> CloseDecision {
    let alert = NSAlert()
    alert.messageText = "Save changes to \(url?.lastPathComponent ?? "this project")?"
    alert.informativeText = "Unsaved restoration settings and review marks will be lost."
    alert.addButton(withTitle: "Save")
    alert.addButton(withTitle: "Discard")
    alert.addButton(withTitle: "Cancel")
    switch alert.runModal() {
    case .alertFirstButtonReturn: return .save
    case .alertSecondButtonReturn: return .discard
    default: return .cancel
    }
  }
  func resumeSaving() {
    suspended = false
    scheduleProjectSave()
  }
  func endSession() {
    closed = true
    stopSaving()
    cancelOpen()
    cancelAnalysis()
    digestTask?.cancel()
    digestTask = nil
    revision += 1
    previewTask?.cancel()
    placeholderTask?.cancel()
    resetSearch()
    Recovery.remove(recoveryURL)
  }
}

// Keep SwiftUI's window delegate responsible for scene management.
@MainActor final class WindowLifecycle: NSObject, NSWindowDelegate {
  static let sessions = NSHashTable<WindowLifecycle>.weakObjects()
  let model: Studio
  weak var original: NSWindowDelegate?
  init(_ model: Studio) { self.model = model }
  func attach(_ window: NSWindow) {
    guard window.delegate !== self else { return }
    original = window.delegate
    window.delegate = self
    Self.sessions.add(self)
  }
  override func responds(to selector: Selector!) -> Bool {
    super.responds(to: selector) || original?.responds(to: selector) == true
  }
  override func forwardingTarget(for selector: Selector!) -> Any? { original }
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if model.closed { return true }
    guard original?.windowShouldClose?(sender) != false, model.prepareClose() else { return false }
    model.endSession()
    return true
  }
  static func terminate() -> NSApplication.TerminateReply {
    let models = sessions.allObjects.map(\.model).filter { !$0.closed }
    guard !models.contains(where: { $0.exporting }) else { return .terminateCancel }
    var prepared = [Studio]()
    for model in models { model.stopSaving() }
    for model in models {
      guard model.prepareClose() else {
        for item in models { item.resumeSaving() }
        return .terminateCancel
      }
      prepared.append(model)
    }
    for model in prepared { model.endSession() }
    return .terminateNow
  }
}
