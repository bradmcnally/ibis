import AppKit
import SwiftUI

actor ThumbnailCache {
  let source: URL
  private var document: CGPDFDocument?
  private var images = [Int: CGImage]()
  private var order = [Int]()
  var count: Int { images.count }
  init(_ source: URL) { self.source = source }
  func image(_ index: Int) -> CGImage? {
    guard !Task.isCancelled else { return nil }
    if document == nil { document = CGPDFDocument(source as CFURL) }
    guard let document,
      let result = images[index]
        ?? (try? Restorer.render(document, index: index, maxDimension: 360).image)
    else { return nil }
    order.removeAll { $0 == index }
    order.append(index)
    images[index] = result
    if order.count > 48 { images.removeValue(forKey: order.removeFirst()) }
    return result
  }
}

struct ThumbnailView: View {
  let cache: ThumbnailCache?
  let index: Int
  final class Row: ObservableObject { @Published var image: CGImage? }
  @StateObject private var row = Row()
  var body: some View {
    Group {
      if let image = row.image {
        Image(decorative: image, scale: 1).resizable().scaledToFit()
      } else {
        Rectangle().fill(.quaternary).aspectRatio(0.77, contentMode: .fit)
      }
    }.task(id: cache.map(ObjectIdentifier.init)) {
      row.image = nil
      let result = await cache?.image(index)
      if !Task.isCancelled { row.image = result }
    }.onDisappear { row.image = nil }
  }
}

extension Studio {
  func cancelAnalysis() {
    analysisTask?.cancel()
    analysisTask = nil
    analysisID = UUID()
    loading = false
    pageAnalysisProgress = nil
  }
  func resumeAnalysis() {
    guard let source = url, pages.count < totalPages else { return }
    cancelAnalysis()
    loading = true
    let id = analysisID
    let start = pages.count
    let total = totalPages
    analysisTask = Task.detached(priority: .utility) { [weak self] in
      do {
        guard let doc = CGPDFDocument(source as CFURL), doc.numberOfPages == total else {
          throw RestoreError.page
        }
        await self?.reportPageAnalysis(completed: start, total: total, token: id)
        for index in start..<total {
          try Task.checkCancellation()
          let recommendation = try autoreleasepool {
            try Restorer.recommend(Restorer.render(doc, index: index, maxDimension: 360).image)
          }
          guard await self?.appendPage(index, recommendation, id) == true else { return }
        }
      } catch {
        await self?.analysisFailed(error, id)
      }
    }
  }
  func reportPageAnalysis(completed: Int, total: Int, token: UUID) {
    guard token == analysisID else { return }
    pageAnalysisProgress = PageAnalysisProgress(completed: completed, total: total)
  }
  func analysisFailed(_ failure: Error, _ id: UUID) {
    guard id == analysisID else { return }
    cancelAnalysis()
    error = failure.localizedDescription
  }
  func appendPage(_ index: Int, _ a: Adjustments, _ id: UUID) -> Bool {
    guard id == analysisID, index == pages.count else { return false }
    let old = visibleIndices
    savedRecords.append(ProjectPage(recommended: a, current: a, reviewed: false))
    pages.append(PageEntry(id: index, recommended: a, current: a))
    reportPageAnalysis(completed: index + 1, total: totalPages, token: id)
    if index == 0 { batchSelection = [0] }
    if index == 0 || old != visibleIndices { refresh(debounce: false) }
    if pages.count == totalPages {
      loading = false
      pageAnalysisProgress = nil
      if !processing { refresh(debounce: false) }
      if isSearching { startSearchIndex() }
      if projectURL != nil { scheduleProjectSave() }
    }
    return true
  }
}
