import AppKit
import SwiftUI

/// Routes unmodified document-level keyboard shortcuts to the current window.
struct StudioKeyMonitor: NSViewRepresentable {
  @ObservedObject var model: Studio

  func makeCoordinator() -> Coordinator { Coordinator(model: model) }

  func makeNSView(context: Context) -> NSView {
    let view = NSView(frame: .zero)
    context.coordinator.attach(view)
    return view
  }

  func updateNSView(_ view: NSView, context: Context) {
    context.coordinator.model = model
    context.coordinator.updateChrome()
  }

  static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
    coordinator.detach()
  }

  @MainActor final class Coordinator {
    var model: Studio
    private weak var view: NSView?
    private weak var chromeWindow: NSWindow?
    private var monitor: Any?
    private var titleBarMonitor: Any?
    private let titleBar = WindowTitleBar()
    private var originalTitleVisibility: NSWindow.TitleVisibility?

    init(model: Studio) { self.model = model }

    func attach(_ view: NSView) {
      self.view = view
      titleBarMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) {
        [weak self] event in
        guard let self, let window = self.view?.window, event.window === window else {
          return event
        }
        return self.titleBar.handle(event, in: window, controlsHidden: self.model.focusMode)
          ? nil : event
      }
      monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
        guard let self, let window = self.view?.window, event.window == window,
          window.attachedSheet == nil,
          !(window.firstResponder is NSTextView),
          !self.model.pages.isEmpty
        else { return event }
        let flags = event.modifierFlags
        if flags.intersection([.command, .control, .option, .shift]) == [.command],
          event.keyCode == 36 || event.keyCode == 76
        {
          if !event.isARepeat { self.model.togglePageApproval() }
          return nil
        }
        if flags.intersection([.command, .control, .option, .shift]) == [.command],
          event.charactersIgnoringModifiers?.lowercased() == "s"
        {
          self.model.saveProject()
          return nil
        }
        if flags.intersection([.command, .control, .option, .shift]) == [.command, .shift],
          event.charactersIgnoringModifiers?.lowercased() == "s"
        {
          self.model.saveProject(asNew: true)
          return nil
        }
        if flags.intersection([.command, .control, .option, .shift]) == [.command],
          event.charactersIgnoringModifiers?.lowercased() == "w"
        {
          window.performClose(nil)
          return nil
        }
        // Route undo to the active document, even when the canvas
        // or an AppKit slider has focus; native text fields keep their own undo.
        if flags.contains(.command), flags.intersection([.control, .option]).isEmpty,
          event.charactersIgnoringModifiers?.lowercased() == "z"
        {
          if !event.isARepeat {
            if flags.contains(.shift) { self.model.redo() } else { self.model.undo() }
          }
          return nil
        }
        // Accept + (Shift-=), =, and keypad + / -, with optional Command.
        // Preserve other shortcuts and text entry.
        if flags.intersection([.control, .option]).isEmpty {
          switch event.charactersIgnoringModifiers {
          case "+", "=":
            self.model.zoomIn()
            return nil
          case "-", "−":
            self.model.zoomOut()
            return nil
          default: break
          }
        }
        guard flags.intersection([.command, .control, .option, .shift]).isEmpty else {
          return event
        }
        switch event.keyCode {
        case 48:  // Tab
          if !event.isARepeat { self.model.toggleFocusMode() }
          return nil
        case 51, 117:  // Delete / Forward Delete
          guard !self.model.focusMode, self.model.previewMode == "Mask",
            self.model.selectedRegion != nil
          else { return event }
          if !event.isARepeat { self.model.deleteSelectedRegion() }
          return nil
        case 123, 126:  // Left / Up
          self.model.navigate(-1)
          return nil
        case 124, 125:  // Right / Down
          self.model.navigate(1)
          return nil
        default:
          return event
        }
      }
    }

    func updateChrome() {
      guard let window = view?.window else { return }
      window.isDocumentEdited = model.isDirty
      window.isMovable = true
      if model.focusMode {
        if originalTitleVisibility == nil {
          chromeWindow = window
          originalTitleVisibility = window.titleVisibility
        }
        window.titleVisibility = .hidden
        // Hiding the SwiftUI toolbar itself on macOS can hide the
        // traffic lights; keep the native chrome and hide only app actions.
        if !window.styleMask.contains(.fullScreen) {
          if let toolbar = window.toolbar, !toolbar.isVisible { toolbar.isVisible = true }
          for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(kind)?.isHidden = false
          }
        }
      } else {
        restoreChrome()
      }
    }

    private func restoreChrome() {
      if let window = chromeWindow, let visibility = originalTitleVisibility {
        window.titleVisibility = visibility
      }
      originalTitleVisibility = nil
      chromeWindow = nil
    }

    func detach() {
      if let monitor { NSEvent.removeMonitor(monitor) }
      monitor = nil
      if let titleBarMonitor { NSEvent.removeMonitor(titleBarMonitor) }
      titleBarMonitor = nil
      restoreChrome()
      view = nil
    }
  }
}
