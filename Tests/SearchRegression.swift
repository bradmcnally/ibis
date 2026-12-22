import CoreText
import Foundation
import PDFKit

@main struct SearchRegression {
  @MainActor static func main() async throws {
    let pages = [
      0: DocumentSearch.normalize("An introduction to the café.\nPaper texture"),
      2: "A different subject: paper texture",
    ]
    precondition(DocumentSearch.hits(in: pages, query: " CAFE ").map(\.id) == [0])
    precondition(DocumentSearch.hits(in: pages, query: "paper   texture").map(\.id) == [0, 2])
    precondition(DocumentSearch.hits(in: pages, query: "missing").isEmpty)
    precondition(DocumentSearch.hits(in: pages, query: "   ").isEmpty)
    let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }
    let source = scratch.appendingPathComponent("search.pdf")
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    let pdf = CGContext(source as CFURL, mediaBox: &box, nil)!
    for text in ["First page: hummingbird", "Second page: photograph"] {
      pdf.beginPDFPage(nil)
      let attrs = [
        NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(
          "Helvetica" as CFString, 24, nil)
      ]
      pdf.textPosition = CGPoint(x: 60, y: 700)
      CTLineDraw(
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs)), pdf)
      pdf.endPDFPage()
    }
    pdf.closePDF()
    let model = Studio()
    model.load(source)
    for _ in 0..<400 {
      if !model.loading { break }
      try await Task.sleep(for: .milliseconds(25))
    }
    precondition(model.pages.count == 2)
    model.searchQuery = "PHOTOGRAPH"
    for _ in 0..<400 {
      if !model.searchIndexing { break }
      try await Task.sleep(for: .milliseconds(25))
    }
    precondition(model.searchFailures == 0 && model.searchIndexed == 2)
    precondition(model.searchHits.map(\.id) == [1])
    model.selectSearchResult(1)
    precondition(model.selected == 1 && model.batchSelection == [1])
    model.approvePage()
    model.reviewFilter = "Needs Review"
    precondition(model.searchHits.isEmpty)
    model.reviewFilter = "Approved"
    precondition(model.searchHits.map(\.id) == [1])
    model.reviewFilter = "All"
    model.searchQuery = "hummingbird"
    precondition(model.searchHits.map(\.id) == [0])
    model.searchQuery = ""
    precondition(model.searchHits.isEmpty && model.searchIndexed == 2)
    model.undo()
    precondition(!model.isDirty)
    model.load(source)
    precondition(model.searchText.isEmpty && model.searchIndexed == 0 && model.searchQuery.isEmpty)
    print(
      "Search: normalization, snippets, real PDF text extraction, result navigation, reuse and replacement verified."
    )
  }
}
