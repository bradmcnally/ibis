import AppKit
import SwiftUI

/// Native recent-document persistence. Only a running Ibis bundle writes to
/// the system list; test harnesses don't modify the user's recent files.
@MainActor final class RecentDocuments: ObservableObject {
  static let shared = RecentDocuments()
  @Published private(set) var urls: [URL] = []
  private init() {
    if Self.isApp { urls = NSDocumentController.shared.recentDocumentURLs }
  }
  private static var isApp: Bool { Bundle.main.bundleIdentifier == "local.bookrestorer.studio" }
  static func note(_ url: URL) {
    guard isApp else { return }
    NSDocumentController.shared.noteNewRecentDocumentURL(url)
    shared.urls = NSDocumentController.shared.recentDocumentURLs
  }
  func clear() {
    if Self.isApp { NSDocumentController.shared.clearRecentDocuments(nil) }
    urls = []
  }
}

/// Keep the same commands visible even with no document. Observing the active
/// Studio updates menu titles, checkmarks and enablement as edits occur.
private struct ObservedMenuContent<Content: View>: View {
  @ObservedObject var studio: Studio
  let content: (Studio?) -> Content
  var body: some View { content(studio) }
}

private struct ActiveMenuContent<Content: View>: View {
  let studio: Studio?
  @ViewBuilder let content: (Studio?) -> Content
  var body: some View {
    if let studio { ObservedMenuContent(studio: studio, content: content) } else { content(nil) }
  }
}

@MainActor private func hasPage(_ studio: Studio?) -> Bool {
  guard let studio else { return false }
  return studio.pages.indices.contains(studio.selected)
}

/// Shared command validation, evaluated against the focused document.
struct IbisMenuAvailability: Equatable {
  let hasDocument: Bool
  let canApproveSelection: Bool
  let canUnapproveSelection: Bool
  let canResetSelection: Bool
  let canResetDocument: Bool

  @MainActor init(_ studio: Studio?) {
    hasDocument = hasPage(studio)
    guard hasDocument, let studio else {
      canApproveSelection = false
      canUnapproveSelection = false
      canResetSelection = false
      canResetDocument = false
      return
    }
    let selected = studio.selectedIndices.map { studio.pages[$0] }
    canApproveSelection = selected.contains { !$0.reviewed }
    canUnapproveSelection = selected.contains { $0.reviewed }
    canResetSelection = selected.contains { $0.modified }
    canResetDocument = studio.pages.contains { $0.modified }
  }
}

private struct FileMenuItems: View {
  let studio: Studio?
  let openNew: () -> Void
  let openRecent: (URL) -> Void
  @ObservedObject private var recent = RecentDocuments.shared
  var body: some View {
    Button("New Window", action: openNew).keyboardShortcut("n")
    Button("Open…") {
      if let studio, studio.url != nil { studio.choose() } else { openNew() }
    }
    .keyboardShortcut("o")
    .disabled(studio?.exporting == true)
    Menu("Open Recent") {
      if recent.urls.isEmpty { Button("No Recent Documents") {}.disabled(true) }
      ForEach(recent.urls, id: \.self) { url in
        Button(url.lastPathComponent) { openRecent(url) }
          .disabled(studio?.exporting == true)
      }
      Divider()
      Button("Clear Menu", action: recent.clear).disabled(recent.urls.isEmpty)
    }
  }
}

private struct SaveMenuItems: View {
  let studio: Studio?
  var body: some View {
    Button("Close") {
      guard let studio, !studio.exporting, let window = NSApp.keyWindow else { return }
      window.performClose(nil)
    }
    .keyboardShortcut("w")
    .disabled(studio == nil || studio?.exporting == true)
    Divider()
    Button("Save") { studio?.saveProject() }
      .keyboardShortcut("s")
      .disabled(!hasPage(studio) || studio?.url == nil)
    Button("Save As…") { studio?.saveProject(asNew: true) }
      .keyboardShortcut("s", modifiers: [.command, .shift])
      .disabled(!hasPage(studio) || studio?.url == nil)
    Divider()
    Button("Export PDF…") { studio?.requestExport() }
      .keyboardShortcut("e")
      .disabled(studio?.canExport != true || studio?.showExport == true)
  }
}

private struct UndoMenuItems: View {
  let studio: Studio?
  private var textUndo: UndoManager? {
    (NSApp.keyWindow?.firstResponder as? NSTextView)?.undoManager
  }
  var body: some View {
    Button(textUndo?.undoMenuItemTitle ?? studio?.undoTitle ?? "Undo") {
      if let manager = textUndo { manager.undo() } else { studio?.undo() }
    }
    .keyboardShortcut("z")
    .disabled(!(textUndo?.canUndo ?? (studio?.canUndo == true)))
    Button(textUndo?.redoMenuItemTitle ?? studio?.redoTitle ?? "Redo") {
      if let manager = textUndo { manager.redo() } else { studio?.redo() }
    }
    .keyboardShortcut("z", modifiers: [.command, .shift])
    .disabled(!(textUndo?.canRedo ?? (studio?.canRedo == true)))
  }
}

private struct DisplayMenuItems: View {
  let studio: Studio?
  private var focused: Bool { studio?.focusMode == true }
  private var sidebarVisible: Bool {
    studio != nil && studio?.sidebarVisibility != .detailOnly && !focused
  }
  private var inspectorVisible: Bool { studio?.showInspector == true && !focused }
  var body: some View {
    Button(sidebarVisible ? "Hide Sidebar" : "Show Sidebar") {
      guard let studio else { return }
      studio.sidebarVisibility = sidebarVisible ? .detailOnly : .all
    }
    .keyboardShortcut("s", modifiers: [.command, .control])
    .disabled(!hasPage(studio) || focused)
    Button(inspectorVisible ? "Hide Inspector" : "Show Inspector") {
      studio?.showInspector.toggle()
    }
    .keyboardShortcut("i", modifiers: [.command, .option])
    .disabled(!hasPage(studio) || focused)
    Button(focused ? "Exit Focus Mode" : "Enter Focus Mode") { studio?.toggleFocusMode() }
      .disabled(!hasPage(studio))
    Divider()
    Menu("Preview") {
      ForEach(["Original", "Compare", "Restored", "Mask"], id: \.self) { mode in
        MenuCheckButton(
          title: mode == "Mask" ? "Regions" : mode, selected: studio?.previewMode == mode
        ) { studio?.previewMode = mode }
      }
    }
    .disabled(!hasPage(studio) || focused)
    Menu("Page Layout") {
      ForEach(PageLayout.allCases) { layout in
        MenuCheckButton(title: layout.rawValue, selected: studio?.layout == layout) {
          studio?.setLayout(layout)
        }
      }
    }
    .disabled(!hasPage(studio))
    Divider()
    Button {
      studio?.zoomIn()
    } label: {
      Label("Zoom In", systemImage: "plus.magnifyingglass")
    }
    .keyboardShortcut("+")
    .disabled(!hasPage(studio) || (studio?.zoom ?? 4) >= 4)
    Button {
      studio?.zoomOut()
    } label: {
      Label("Zoom Out", systemImage: "minus.magnifyingglass")
    }
    .keyboardShortcut("-")
    .disabled(!hasPage(studio) || (studio?.zoom ?? 1) <= 1)
    Button("Fit to Window") { studio?.zoom = 1 }
      .keyboardShortcut("0")
      .disabled(!hasPage(studio) || studio?.zoom == 1)
    Divider()
    Menu("Filter Pages") {
      ForEach(["All", "Needs Review", "Approved"], id: \.self) { filter in
        MenuCheckButton(title: filter, selected: studio?.reviewFilter == filter) {
          studio?.reviewFilter = filter
        }
      }
    }
    .disabled(!hasPage(studio))
  }
}

private struct MenuCheckButton: View {
  let title: String
  let selected: Bool
  let action: () -> Void
  var body: some View {
    // A native menu toggle shows a checkmark in the selection column.
    Toggle(title, isOn: Binding(get: { selected }, set: { _ in action() }))
  }
}

/// Review and selection only. No reset or restoration commands share this menu.
private struct PageMenuItems: View {
  let studio: Studio?
  private var availability: IbisMenuAvailability { IbisMenuAvailability(studio) }
  var body: some View {
    Button(studio?.layout.isSpread == true ? "Previous Spread" : "Previous Page") {
      studio?.navigate(-1)
    }
    .disabled(studio?.adjacent(-1) == nil)
    Button(studio?.layout.isSpread == true ? "Next Spread" : "Next Page") { studio?.navigate(1) }
      .disabled(studio?.adjacent(1) == nil)
    Button("First Page") { studio?.select(0) }
      .disabled(!hasPage(studio) || studio?.selected == 0)
    Button("Last Page") {
      if let studio { studio.select(studio.pages.count - 1) }
    }
    .disabled(!hasPage(studio) || studio?.selected == (studio?.pages.count ?? 0) - 1)
    Divider()
    Button("Select All Visible Pages") { studio?.selectAllVisible() }
      .disabled(
        !hasPage(studio) || studio?.isSearching == true || studio?.filteredPages.isEmpty != false)
    Divider()
    Button {
      studio?.togglePageApproval()
    } label: {
      Label(
        studio?.isCurrentPageApproved == true ? "Mark Page as Needs Review" : "Approve Page",
        systemImage: studio?.isCurrentPageApproved == true
          ? "checkmark.circle.fill" : "checkmark.circle")
    }
    .keyboardShortcut(.return)
    .disabled(!hasPage(studio))
    Button("Approve Selected Pages") { studio?.markReviewed(true) }
      .disabled(!availability.canApproveSelection)
    Button("Mark Selected Pages as Needs Review") { studio?.markReviewed(false) }
      .disabled(!availability.canUnapproveSelection)
  }
}

/// All commands that can alter restoration settings are kept away from review.
private struct RestoreMenuItems: View {
  let studio: Studio?
  private var availability: IbisMenuAvailability { IbisMenuAvailability(studio) }
  private var enabled: Bool { availability.hasDocument }
  private var maskEnabled: Bool { enabled && studio?.focusMode != true }
  var body: some View {
    Menu("Preset") {
      MenuCheckButton(
        title: "Recommended" + (studio.map { " · " + $0.recommended.kind.rawValue } ?? ""),
        selected: studio?.matchesRecommendation == true
      ) { studio?.applyRecommendedPreset() }
      Divider()
      ForEach(PageKind.allCases) { kind in
        MenuCheckButton(
          title: kind.rawValue,
          selected: studio?.matchingSavedPreset == nil && studio?.matchesRecommendation == false
            && studio?.matchesBuiltInPreset == true && studio?.adjustment.kind == kind
        ) { studio?.applyBuiltInPreset(kind) }
      }
      Divider()
      Menu("Saved Presets") {
        if studio?.presets.isEmpty != false { Button("No Saved Presets") {}.disabled(true) }
        ForEach(studio?.presets ?? []) { preset in
          MenuCheckButton(
            title: preset.name,
            selected: studio?.matchesRecommendation == false
              && studio?.matchingSavedPreset?.id == preset.id
          ) { studio?.usePreset(preset) }
        }
      }
      .disabled(studio?.presets.isEmpty != false)
      Button("Save Current Preset…") { studio?.savePreset() }
      Menu("Delete Preset") {
        if studio?.presets.isEmpty != false { Button("No Saved Presets") {}.disabled(true) }
        ForEach(studio?.presets ?? []) { preset in
          Button(preset.name, role: .destructive) { studio?.deletePreset(preset.id) }
        }
      }
      .disabled(studio?.presets.isEmpty != false)
    }
    .disabled(!enabled)
    Divider()
    Button("Auto Straighten") { studio?.autoDeskew() }
      .disabled(!enabled || studio?.previews[studio?.selected ?? -1] == nil)
    Button("Auto Crop") { studio?.autoCrop() }
      .disabled(!enabled || studio?.previews[studio?.selected ?? -1] == nil)
    Button(studio?.showCropBoundary == true ? "Hide Crop Boundary" : "Show Crop Boundary") {
      if studio?.showCropBoundary == true {
        studio?.showCropBoundary = false
      } else {
        studio?.showCropGuide()
      }
    }
    .disabled(!maskEnabled)
    Divider()
    Button(studio?.previewMode == "Mask" ? "Done Editing Regions" : "Edit Regions") {
      if studio?.previewMode == "Mask" {
        studio?.finishMaskEditing()
      } else {
        studio?.previewMode = "Mask"
      }
    }
    .disabled(!maskEnabled)
    Menu("Region Treatment") {
      ForEach(RegionTreatment.allCases) { kind in
        MenuCheckButton(title: kind.rawValue, selected: studio?.regionTreatment == kind) {
          studio?.regionTreatment = kind
        }
      }
    }
    .disabled(!maskEnabled || studio?.previewMode != "Mask")
    Button("Delete Selected Region") { studio?.deleteSelectedRegion() }
      .disabled(!maskEnabled || studio?.previewMode != "Mask" || studio?.selectedRegion == nil)
    Button("Clear All Regions") { studio?.clearRegions() }
      .disabled(
        !maskEnabled || studio?.previewMode != "Mask" || studio?.adjustment.regions.isEmpty != false
      )
    Divider()
    Button("Apply Adjustments to Selected Pages") { studio?.applySelected() }
      .disabled(!enabled || (studio?.selectedIndices.count ?? 0) < 2)
    Button("Apply Adjustments to All Pages") { studio?.applyAll() }
      .disabled(!enabled || studio?.incomplete == true || (studio?.pages.count ?? 0) < 2)
    Divider()
    Menu("Reset") {
      Button("Alignment") { studio?.resetAlignment() }
        .disabled(studio?.adjustment.geometry.withoutCrop.isIdentity != false)
      Button("Crop") { studio?.resetCrop() }
        .disabled(studio?.adjustment.geometry.hasCrop != true)
      Divider()
      Button("Selected Pages to Recommendations") { studio?.resetSelected() }
        .disabled(!availability.canResetSelection)
      Button("All Pages to Recommendations") { studio?.recommendAll() }
        .disabled(!availability.canResetDocument || studio?.incomplete == true)
    }
    .disabled(!enabled)
  }
}

struct IbisMenuCommands: Commands {
  @Environment(\.openWindow) private var openWindow
  @FocusedValue(\.ibisStudio) private var studio
  var body: some Commands {
    CommandGroup(replacing: .newItem) {
      ActiveMenuContent(studio: studio) { active in
        FileMenuItems(
          studio: active, openNew: { openWindow(id: "studio") },
          openRecent: { url in
            if let active, active.url != nil {
              active.openFile(url)
            } else {
              PickerHost.openRecentOnNextWindow(url)
              openWindow(id: "studio")
            }
          })
      }
    }
    CommandGroup(replacing: .saveItem) {
      ActiveMenuContent(studio: studio) { SaveMenuItems(studio: $0) }
    }
    CommandGroup(replacing: .undoRedo) {
      ActiveMenuContent(studio: studio) { UndoMenuItems(studio: $0) }
    }
    CommandGroup(after: .pasteboard) {
      ActiveMenuContent(studio: studio) { active in
        Button {
          active?.find()
        } label: {
          Label("Find…", systemImage: "magnifyingglass")
        }
        .keyboardShortcut("f")
        .disabled(!hasPage(active))
      }
    }
    CommandGroup(replacing: .sidebar) {
      ActiveMenuContent(studio: studio) { DisplayMenuItems(studio: $0) }
    }
    CommandMenu("Page") {
      ActiveMenuContent(studio: studio) { PageMenuItems(studio: $0) }
    }
    CommandMenu("Restore") {
      ActiveMenuContent(studio: studio) { RestoreMenuItems(studio: $0) }
    }
    CommandGroup(replacing: .help) {
      Button("Ibis Help") {
        if let url = Bundle.main.url(forResource: "IbisHelp", withExtension: "html") {
          NSWorkspace.shared.open(url)
        }
      }
    }
  }
}
