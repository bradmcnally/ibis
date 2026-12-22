import Foundation
import PDFKit
import Vision

struct PageSearchHit: Identifiable, Equatable {
  let id: Int
  let snippet: String
}

enum DocumentSearch {
  static func normalize(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  static func hits(in pages: [Int: String], query: String) -> [PageSearchHit] {
    let term = normalize(query)
    guard !term.isEmpty else { return [] }
    return pages.keys.sorted().compactMap { index in
      guard let text = pages[index],
        let match = text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive])
      else { return nil }
      let start =
        text.index(match.lowerBound, offsetBy: -30, limitedBy: text.startIndex) ?? text.startIndex
      let end =
        text.index(match.upperBound, offsetBy: 75, limitedBy: text.endIndex) ?? text.endIndex
      let snippet =
        (start == text.startIndex ? "" : "…") + String(text[start..<end])
        + (end == text.endIndex ? "" : "…")
      return PageSearchHit(id: index, snippet: snippet)
    }
  }

  // Call on a background worker. PDFKit objects are confined to that worker.
  static func text(in document: PDFDocument, source: URL, page index: Int) throws -> String {
    guard let page = document.page(at: index) else { throw RestoreError.page }
    let existing = normalize(page.string ?? "")
    if !existing.isEmpty { return existing }
    guard let pdf = document.documentRef else { throw RestoreError.page }
    let image = try Restorer.render(pdf, index: index, maxDimension: 3200).image
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    try VNImageRequestHandler(cgImage: image).perform([request])
    return normalize(
      (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(
        separator: " "))
  }
}
