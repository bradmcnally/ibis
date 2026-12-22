import AppKit
import Combine
import CoreGraphics

@main struct PageAnalysisProgressRegression {
  @MainActor static func main() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    func document(_ name: String, _ count: Int) -> URL {
      let url = dir.appendingPathComponent(name + ".pdf")
      var box = CGRect(x: 0, y: 0, width: 612, height: 792)
      let ctx = CGContext(url as CFURL, mediaBox: &box, nil)!
      for index in 0..<count {
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(gray: 0.2, alpha: 1))
        ctx.fill(CGRect(x: 20, y: 20 + index, width: 150, height: 50))
        ctx.endPDFPage()
      }
      ctx.closePDF()
      return url
    }
    let large = document("large", 60)
    let small = document("small", 3)
    let studio = Studio()
    var reports = [PageAnalysisProgress]()
    let observer = studio.$pageAnalysisProgress.sink { if let value = $0 { reports.append(value) } }
    defer { observer.cancel() }
    studio.load(large)
    precondition(studio.loading && studio.pageAnalysisProgress == nil)
    for _ in 0..<1000 {
      if !studio.loading { break }
      try await Task.sleep(for: .milliseconds(10))
    }
    precondition(studio.pages.count == 60 && studio.pageAnalysisProgress == nil)
    precondition(reports.map(\.completed) == Array(0...60))
    precondition(reports.allSatisfy { $0.total == 60 })
    precondition(reports.first?.label == "Analyzing page 1 of 60")
    precondition(reports[59].label == "Analyzing page 60 of 60")
    precondition(reports.last?.completed == 60)

    // Replace an in-flight document. Stale updates must neither overwrite
    // the new document's count nor prematurely hide its progress.
    reports.removeAll()
    studio.load(large)
    for _ in 0..<1000 {
      if studio.pageAnalysisProgress != nil { break }
      try await Task.sleep(for: .milliseconds(1))
    }
    precondition(studio.loading && studio.pageAnalysisProgress != nil)
    studio.load(small)
    reports.removeAll()
    precondition(studio.pageAnalysisProgress == nil)
    for _ in 0..<1000 {
      if !studio.loading { break }
      try await Task.sleep(for: .milliseconds(10))
    }
    precondition(studio.pages.count == 3 && studio.pageAnalysisProgress == nil)
    precondition(reports.map(\.completed) == Array(0...3))
    precondition(reports.allSatisfy { $0.total == 3 })
    studio.load(dir.appendingPathComponent("missing.pdf"))
    for _ in 0..<1000 {
      if !studio.loading { break }
      try await Task.sleep(for: .milliseconds(10))
    }
    precondition(!studio.loading && studio.pageAnalysisProgress == nil && studio.error != nil)
    print(
      "Analysis progress reports each of 60 pages, resets for a replacement document, rejects stale updates and clears on failure."
    )
  }
}
