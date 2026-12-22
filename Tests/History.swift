import AppKit
import Foundation

@main struct HistoryTest {
  @MainActor static func main() {
    let model = Studio()
    let noDocument = IbisMenuAvailability(nil)
    precondition(
      !noDocument.hasDocument && !noDocument.canApproveSelection && !noDocument.canResetDocument)
    precondition(IbisMenuAvailability(model) == noDocument)
    let original = Adjustments.standard
    model.pages = (0..<3).map { PageEntry(id: $0, recommended: original, current: original) }
    let initialMenu = IbisMenuAvailability(model)
    precondition(
      initialMenu.hasDocument && initialMenu.canApproveSelection
        && !initialMenu.canUnapproveSelection)
    precondition(!initialMenu.canResetSelection && !initialMenu.canResetDocument)
    model.beginSlider("Whiteness", path: \.paper)
    for n in 1...10 { model.updateSlider(\.paper, value: Double(n) / 10, name: "Whiteness") }
    model.finishSlider()
    precondition(model.adjustment.paper == 1 && model.undoTitle == "Undo Whiteness")
    precondition(
      IbisMenuAvailability(model).canResetSelection && IbisMenuAvailability(model).canResetDocument)
    model.undo()
    precondition(model.adjustment == original && !model.canUndo && model.canRedo)
    model.redo()
    precondition(model.adjustment.paper == 1 && !model.canRedo)
    model.beginSlider("Contrast", path: \.contrast)
    model.updateSlider(\.contrast, value: 0.5, name: "Contrast")
    model.updateSlider(\.contrast, value: original.contrast, name: "Contrast")
    model.finishSlider()
    precondition(model.undoTitle == "Undo Whiteness")  // No-op drag.
    model.addRegion(CGRect(x: 0.1, y: 0.1, width: 0.4, height: 0.4), to: 0)
    let region = model.selectedRegion!.id
    model.deleteSelectedRegion()
    precondition(model.adjustment.regions.isEmpty)
    model.undo()
    precondition(model.selectedRegionID == region && model.adjustment.regions.count == 1)
    model.undo()
    precondition(model.adjustment.regions.isEmpty && model.selectedRegionID == nil)
    model.redo()
    precondition(model.selectedRegionID == region)
    model.select(1)
    model.set(\.geometry.left, 0.1, name: "Crop Left")
    model.set(\.contrast, 0.6, name: "Contrast")
    let secondBefore = model.adjustment
    model.applyAll()
    precondition(model.pages.allSatisfy { $0.current.contrast == 0.6 })
    precondition(model.pages[0].current.regions.first?.id == region)
    precondition(model.pages[0].current.geometry.isIdentity)
    model.select(2)
    model.undo()
    precondition(model.selected == 1 && model.adjustment == secondBefore)
    precondition(
      model.pages[0].current.contrast == original.contrast && model.pages[2].current == original)
    model.redo()
    precondition(model.pages[0].current.contrast == 0.6 && model.pages[2].current.contrast == 0.6)
    model.recommendAll()
    precondition(model.pages.allSatisfy { $0.current == original })
    model.undo()
    precondition(
      model.pages[0].current.regions.first?.id == region
        && model.pages[1].current.geometry.left == 0.1)
    model.set(\.texture, 0.99, name: "Texture")
    precondition(!model.canRedo)
    model.undo()
    precondition(model.adjustment.texture == original.texture)
    // Current-page approval must not affect other selected pages.
    model.selectBatch([0, 1, 2])
    let approvedIndex = model.selected
    precondition(model.canApprovePage)
    model.approvePage()
    precondition(model.reviewCount == 1 && model.isCurrentPageApproved && !model.canApprovePage)
    precondition(
      IbisMenuAvailability(model).canApproveSelection
        && IbisMenuAvailability(model).canUnapproveSelection)
    precondition(model.undoTitle == "Undo Approve Page")
    model.approvePage()
    model.undo()
    precondition(model.reviewCount == 0)
    model.redo()
    precondition(model.pages[approvedIndex].reviewed && model.reviewCount == 1)
    model.set(\.paper, 0.21, name: "Whiteness")
    precondition(!model.isCurrentPageApproved && model.canApprovePage)
    model.undo()
    precondition(model.isCurrentPageApproved)
    model.togglePageApproval()
    precondition(!model.isCurrentPageApproved && model.undoTitle == "Undo Mark Page Needs Review")
    model.undo()
    precondition(model.isCurrentPageApproved)
    model.redo()
    precondition(!model.isCurrentPageApproved)
    model.togglePageApproval()
    precondition(model.isCurrentPageApproved && model.reviewCount == 1)
    model.reviewFilter = "Approved"
    precondition(model.filteredPages.map(\.id) == [approvedIndex])
    model.reviewFilter = "Needs Review"
    precondition(model.filteredPages.count == 2)
    model.markReviewed(false)
    precondition(model.reviewCount == 0)
    // Independent property reset preserves geometry, other values and manual regions.
    model.select(0)
    model.set(\.paper, 0.24, name: "Whiteness")
    let beforeReset = model.adjustment
    model.approvePage()
    model.resetProperty(\.paper, name: "Whiteness")
    var expected = beforeReset
    expected.paper = original.paper
    precondition(
      model.adjustment == expected && !model.isCurrentPageApproved
        && model.undoTitle == "Undo Reset Whiteness")
    model.undo()
    precondition(model.adjustment == beforeReset && model.isCurrentPageApproved)
    model.redo()
    precondition(model.adjustment == expected && !model.isCurrentPageApproved)
    // Crop editing reveals the full-page overlay; crop and alignment can reset separately.
    model.previewMode = "Mask"
    model.beginSlider("Top", path: \.geometry.top)
    model.updateSlider(\.geometry.top, value: 0.12, name: "Top")
    model.finishSlider()
    precondition(model.showCropBoundary && model.previewMode == "Restored")
    model.set(\.geometry.angle, 2, name: "Straighten")
    model.resetProperty(\.geometry.top, name: "Top")
    precondition(model.adjustment.geometry.top == 0 && model.adjustment.geometry.angle == 2)
    model.undo()
    precondition(model.adjustment.geometry.top == 0.12)
    model.resetCrop()
    precondition(!model.adjustment.geometry.hasCrop && model.adjustment.geometry.angle == 2)
    model.undo()
    model.resetAlignment()
    precondition(model.adjustment.geometry.top == 0.12 && model.adjustment.geometry.angle == 0)
    model.previewMode = "Original"
    precondition(!model.showCropBoundary)
    // Straighten enters an aligned preview and shows guides only during the drag.
    model.beginSlider("Straighten", path: \.geometry.angle)
    precondition(model.straighteningPage == model.selected && model.previewMode == "Restored")
    model.updateSlider(\.geometry.angle, value: 1.2, name: "Straighten")
    precondition(
      model.straighteningPage == model.selected && model.adjustment.geometry.angle == 1.2)
    model.finishSlider()
    precondition(model.straighteningPage == nil && model.undoTitle == "Undo Straighten")
    model.undo()
    precondition(model.adjustment.geometry.angle == 0)
    // Built-in, saved, edited and recommended presets share the selector.
    let geometry = model.adjustment.geometry
    let regions = model.adjustment.regions
    model.presets = []
    model.applyBuiltInPreset(.drawing)
    precondition(model.presetTitle == "Drawing" && model.matchesBuiltInPreset)
    model.set(\.balance, 0.41, name: "White Balance")
    precondition(model.presetTitle == "Drawing · Edited")
    let saved = NamedPreset(name: "My Drawing", adjustments: model.adjustment)
    model.presets = [saved]
    precondition(model.presetTitle == "My Drawing")
    model.applyRecommendedPreset()
    precondition(
      model.matchesRecommendation && model.adjustment.geometry == geometry
        && model.adjustment.regions == regions)
    precondition(model.presetTitle == "Recommended · " + model.recommended.kind.rawValue)
    model.undo()
    precondition(model.presetTitle == "My Drawing")
    // Focus hides the toolbar without altering the selected preview mode.
    model.previewMode = "Restored"
    model.sidebarVisibility = .all
    model.showInspector = true
    model.toggleFocusMode()
    precondition(model.focusMode && model.previewMode == "Restored" && !model.showInspector)
    model.toggleFocusMode()
    precondition(
      !model.focusMode && model.previewMode == "Restored" && model.showInspector
        && model.sidebarVisibility == .all)
    // The Mask action returns to whichever preview the editor was using.
    for mode in ["Original", "Compare", "Restored"] {
      model.previewMode = mode
      model.previewMode = "Mask"
      model.finishMaskEditing()
      precondition(model.previewMode == mode)
    }
    print("Focus round trip and mask editing return mode verified.")
    print(
      "Single-property resets, crop guide state, independent alignment and crop, preset matching and preservation verified."
    )
    // Menu/sheet export flow consumes confirmation once and never exports on cancel.
    precondition(!model.canExport)
    model.requestExport()
    precondition(!model.showExport)
    model.url = URL(fileURLWithPath: "/tmp/ibis-test.pdf")
    precondition(model.canExport)
    model.requestExport()
    precondition(model.showExport)
    model.showExport = false
    precondition(!model.takeExportConfirmation())
    model.requestExport()
    model.confirmExportOptions()
    precondition(!model.showExport && model.takeExportConfirmation())
    precondition(!model.takeExportConfirmation())
    model.exporting = true
    model.requestExport()
    precondition(!model.showExport && !model.canExport)
    model.exporting = false
    model.url = nil
    print("Export menu availability and single-use sheet confirmation verified.")
    print(
      "Page approval: active page only, idempotent approval, undo/redo, edit invalidation and approval filters verified."
    )
    print(
      "Undo/redo: slider grouping, no-op drag, exact region selection, page navigation, geometry, batch reset, redo invalidation verified."
    )
  }
}
