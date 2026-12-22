import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct PageEdit {
  let index: Int
  let before: Adjustments
  let after: Adjustments
  var reviewedBefore: Bool? = nil
  var reviewedAfter: Bool? = nil
}

struct HistoryEdit {
  let name: String
  let changes: [PageEdit]
  let page: Int
  let beforeSelection: UUID?
  let afterSelection: UUID?
}

struct SliderEdit {
  let name: String
  let path: WritableKeyPath<Adjustments, Double>
  let page: Int
  let before: Adjustments
  let selection: UUID?
  let reviewed: Bool
}

extension Studio {
  var canUndo: Bool { !undoStack.isEmpty }
  var canRedo: Bool { !redoStack.isEmpty }
  var undoTitle: String { undoStack.last.map { "Undo " + $0.name } ?? "Undo" }
  var redoTitle: String { redoStack.last.map { "Redo " + $0.name } ?? "Redo" }

  func record(_ edit: HistoryEdit) {
    guard !edit.changes.isEmpty else { return }
    undoStack.append(edit)
    if undoStack.count > 150 { undoStack.removeFirst(undoStack.count - 150) }
    redoStack = []
    track(edit)
    scheduleProjectSave()
  }
  func beginSlider(_ name: String, path: WritableKeyPath<Adjustments, Double>) {
    finishSlider()
    guard pages.indices.contains(selected) else { return }
    if ScanGeometry.isCropAdjustment(path) { showCropGuide() }
    if path == \Adjustments.geometry.angle {
      if previewMode == "Original" || previewMode == "Mask" { previewMode = "Restored" }
      straighteningPage = selected
    }
    sliderEdit = SliderEdit(
      name: name, path: path, page: selected, before: adjustment, selection: selectedRegionID,
      reviewed: pages[selected].reviewed)
  }
  func updateSlider(_ path: WritableKeyPath<Adjustments, Double>, value: Double, name: String) {
    guard pages.indices.contains(selected) else { return }
    if ScanGeometry.isCropAdjustment(path) { showCropGuide() }
    if path == \Adjustments.geometry.angle, previewMode == "Original" || previewMode == "Mask" {
      previewMode = "Restored"
    }
    var a = adjustment
    a[keyPath: path] = value
    if let edit = sliderEdit, edit.path == path, edit.page == selected {
      guard a != adjustment else { return }
      pages[selected].current = a
      trackPage(selected)
      // Canvas composites the cached pre-rotation images immediately.
      // Defer raster work until mouse-up when those images are valid.
      if path == \Adjustments.geometry.angle, previews[selected]?.canLiveRotate(to: a) == true {
        return
      }
      refresh()
    } else {
      change(a, name: name)
    }
  }
  func finishSlider() {
    guard let edit = sliderEdit else { return }
    sliderEdit = nil
    let wasStraightening = straighteningPage != nil
    straighteningPage = nil
    guard pages.indices.contains(edit.page) else { return }
    let after = pages[edit.page].current
    if wasStraightening {
      // Commit the exact raster alignment immediately, even if the
      // slider returned to its initial value after a pending render.
      refresh(debounce: false)
    }
    guard after != edit.before else { return }
    pages[edit.page].reviewed = false
    record(
      HistoryEdit(
        name: edit.name,
        changes: [
          PageEdit(
            index: edit.page, before: edit.before, after: after, reviewedBefore: edit.reviewed,
            reviewedAfter: false)
        ],
        page: edit.page, beforeSelection: edit.selection, afterSelection: selectedRegionID))
  }
  private func restoreHistory(_ edit: HistoryEdit, forward: Bool) {
    guard pages.indices.contains(edit.page) else { return }
    let sameSpread = visibleIndices.contains(edit.page)
    for change in edit.changes where pages.indices.contains(change.index) {
      pages[change.index].current = forward ? change.after : change.before
      if let review = forward ? change.reviewedAfter : change.reviewedBefore {
        pages[change.index].reviewed = review
      }
    }
    selected = edit.page
    batchSelection = [edit.page]
    if !sameSpread { zoom = 1 }
    let id = forward ? edit.afterSelection : edit.beforeSelection
    selectedRegionID = adjustment.regions.first(where: { $0.id == id })?.id
    refresh(debounce: false)
  }
  func undo() {
    finishSlider()
    guard let edit = undoStack.popLast() else { return }
    restoreHistory(edit, forward: false)
    redoStack.append(edit)
    track(edit)
    scheduleProjectSave()
  }
  func redo() {
    finishSlider()
    guard let edit = redoStack.popLast() else { return }
    restoreHistory(edit, forward: true)
    undoStack.append(edit)
    track(edit)
    scheduleProjectSave()
  }
  func applyAll() {
    guard !incomplete else { return }
    applyTo(indices: Array(pages.indices), name: "Apply to All Pages")
  }
  func applySelected() { applyTo(indices: selectedIndices, name: "Apply to Selected Pages") }
  func applyTo(indices: [Int], name: String) {
    finishSlider()
    guard pages.indices.contains(selected) else { return }
    let a = adjustment
    var changes = [PageEdit]()
    for i in indices where pages.indices.contains(i) {
      let before = pages[i].current
      var copy = a
      copy.regions = before.regions
      copy.geometry = before.geometry
      if copy != before {
        changes.append(
          PageEdit(
            index: i, before: before, after: copy, reviewedBefore: pages[i].reviewed,
            reviewedAfter: false))
        pages[i].current = copy
        pages[i].reviewed = false
      }
    }
    record(
      HistoryEdit(
        name: name, changes: changes, page: selected, beforeSelection: selectedRegionID,
        afterSelection: selectedRegionID))
    if !changes.isEmpty { refresh() }
  }
  func recommendAll() {
    guard !incomplete else { return }
    resetPages(indices: Array(pages.indices), name: "Reset All Pages")
  }
  func resetSelected() { resetPages(indices: selectedIndices, name: "Reset Selected Pages") }
  func resetPages(indices: [Int], name: String) {
    finishSlider()
    guard pages.indices.contains(selected) else { return }
    let oldSelection = selectedRegionID
    var changes = [PageEdit]()
    for i in indices where pages.indices.contains(i) {
      let before = pages[i].current
      let after = pages[i].recommended
      if before != after {
        changes.append(
          PageEdit(
            index: i, before: before, after: after, reviewedBefore: pages[i].reviewed,
            reviewedAfter: false))
        pages[i].current = after
        pages[i].reviewed = false
      }
    }
    guard !changes.isEmpty else { return }
    selectedRegionID = adjustment.regions.first(where: { $0.id == oldSelection })?.id
    record(
      HistoryEdit(
        name: name, changes: changes, page: selected, beforeSelection: oldSelection,
        afterSelection: selectedRegionID))
    refresh()
  }

}
