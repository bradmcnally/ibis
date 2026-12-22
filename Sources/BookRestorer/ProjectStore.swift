import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct ProjectOptions: Equatable {
  var size = 3200
  var ocr = true
  var quality: ExportCompression = .high
}
extension Studio {
  func track(_ edit: HistoryEdit) { for change in edit.changes { trackPage(change.index) } }
  func trackPage(_ i: Int) {
    guard savedRecords.indices.contains(i) else { return }
    let page = pages[i]
    let baseline = savedRecords[i]
    if page.current == baseline.current && page.reviewed == baseline.reviewed {
      dirtyPages.remove(i)
    } else {
      dirtyPages.insert(i)
    }
  }
  func stopSaving() {
    projectSaveTask?.cancel()
    projectSaveTask = nil
  }
  func scheduleProjectSave() {
    guard !closed, !suspended, url != nil, !pages.isEmpty else { return }
    projectSaveTask?.cancel()
    projectSaveTask = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(700))
      guard !Task.isCancelled, let self else { return }
      self.flushProjectSave()
    }
  }
  func flushProjectSave() {
    projectSaveTask?.cancel()
    projectSaveTask = nil
    guard !closed, !suspended, sliderEdit == nil, !pages.isEmpty, sourceDigest != nil else {
      return
    }
    do {
      if let destination = projectURL {
        try writeProject(to: destination)
      } else if isDirty {
        try Recovery.save(snapshot(), to: recoveryURL)
      } else {
        Recovery.remove(recoveryURL)
      }
    } catch { self.error = error.localizedDescription }
  }
  @discardableResult func saveProject(asNew: Bool = false) -> Bool {
    guard let source = url, !pages.isEmpty else { return false }
    finishSlider()
    var destination = asNew ? nil : projectURL
    if destination == nil {
      let panel = NSSavePanel()
      panel.allowedContentTypes = [
        UTType(exportedAs: "local.bookrestorer.project", conformingTo: .json)
      ]
      panel.nameFieldStringValue = source.deletingPathExtension().lastPathComponent + ".ibis"
      guard panel.runModal() == .OK, let u = panel.url else { return false }
      destination = u
    }
    do {
      try writeProject(to: destination!)
      return true
    } catch {
      self.error = error.localizedDescription
      return false
    }
  }
  func writeProject(to destination: URL) throws {
    guard let source = url, !pages.isEmpty,
      destination.standardizedFileURL != source.standardizedFileURL
    else { throw ProjectError.invalid }
    let project = try snapshot()
    try project.write(to: destination)
    stopSaving()
    Recovery.remove(recoveryURL)
    if projectURL != destination { RecentDocuments.note(destination) }
    projectURL = destination
    savedRecords = project.pages
    dirtyPages.removeAll()
    savedOptions = options
    recovered = false
  }
  func snapshot() throws -> IbisProject {
    guard let source = url, let digest = sourceDigest else { throw ProjectError.pending }
    return IbisProject(
      totalPages: totalPages, sourcePath: source.path, sourceDigest: digest, pages: records,
      selected: selected, layout: layout.rawValue,
      previewMode: previewMode, exportSize: exportSize, searchable: searchable,
      compression: compression)
  }
}

enum Recovery {
  static let directory =
    ProcessInfo.processInfo.environment["IBIS_TEST"].map { _ in
      FileManager.default.temporaryDirectory.appendingPathComponent(
        "IbisTests-" + String(ProcessInfo.processInfo.processIdentifier))
    }
    ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Ibis/Recovery", isDirectory: true)
  static func save(_ project: IbisProject, to url: URL) throws {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try project.write(to: url)
  }
  static func remove(_ url: URL) { try? FileManager.default.removeItem(at: url) }
  @MainActor static var pending =
    ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil))
    ?? []).filter { $0.pathExtension == "ibis" }
}
