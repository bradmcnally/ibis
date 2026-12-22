import AppKit
import CoreGraphics
import PDFKit

/// A page's raster resolution must never change the normalized position/size
/// of its content, even when the requested pixels exceed the PDF's point size.
@main struct PDFRenderScaleRegression {
  static func coverage(_ image: CGImage) -> CGRect {
    let w = image.width
    let h = image.height
    let ctx = CGContext(
      data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
      space: Restorer.colorSpace, bitmapInfo: Restorer.bitmap)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
    var x0 = w
    var y0 = h
    var x1 = -1
    var y1 = -1
    for y in 0..<h {
      for x in 0..<w {
        let i = (y * w + x) * 4
        if min(p[i], p[i + 1], p[i + 2]) < 220 {
          x0 = min(x0, x)
          x1 = max(x1, x)
          y0 = min(y0, y)
          y1 = max(y1, y)
        }
      }
    }
    guard x1 >= x0, y1 >= y0 else { return .zero }
    return CGRect(
      x: Double(x0) / Double(w), y: Double(y0) / Double(h),
      width: Double(x1 - x0 + 1) / Double(w), height: Double(y1 - y0 + 1) / Double(h))
  }
  static func verify(_ url: URL, index: Int) throws {
    let small = try Restorer.render(url, index: index, maxDimension: 360)
    let expected = coverage(small.image)
    for n in [900, 1500, 2400] {
      let p = try Restorer.render(url, index: index, maxDimension: n)
      let actual = coverage(p.image)
      let errors = [
        abs(expected.minX - actual.minX), abs(expected.minY - actual.minY),
        abs(expected.maxX - actual.maxX), abs(expected.maxY - actual.maxY),
      ]
      guard errors.allSatisfy({ $0 < 0.025 }) else {
        print("FAIL page \(index+1) at \(n): thumbnail \(expected), render \(actual)")
        exit(1)
      }
      precondition(p.size == small.size)
      precondition(max(p.image.width, p.image.height) == n)
    }
  }
  static func main() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("small.pdf")
    var box = CGRect(x: 0, y: 0, width: 459, height: 504)
    let pdf = CGContext(url as CFURL, mediaBox: &box, nil)!
    pdf.beginPDFPage(nil)
    pdf.setFillColor(CGColor(red: 0.2, green: 0.3, blue: 0.6, alpha: 1))
    pdf.fill(CGRect(x: 17, y: 31, width: 414, height: 428))
    pdf.endPDFPage()
    pdf.closePDF()
    try verify(url, index: 0)
    let exported = dir.appendingPathComponent("exported.pdf")
    try Restorer.exportPDF(
      input: url, output: exported, settings: [.original], maxDimension: 1500, ocr: false,
      quality: .lossless
    ) { _ in }
    let source = try Restorer.render(url, index: 0, maxDimension: 360)
    let result = try Restorer.render(exported, index: 0, maxDimension: 360)
    let a = coverage(source.image)
    let b = coverage(result.image)
    precondition(
      abs(a.minX - b.minX) < 0.025 && abs(a.minY - b.minY) < 0.025 && abs(a.maxX - b.maxX) < 0.025
        && abs(a.maxY - b.maxY) < 0.025)
    precondition(source.size == result.size)
    // A shifted crop box and a quarter-turn must retain the same bounds
    // across thumbnail, preview, and export sizes as well.
    let doc = PDFDocument(url: url)!
    let page = doc.page(at: 0)!
    page.rotation = 90
    page.setBounds(CGRect(x: 25, y: 40, width: 400, height: 440), for: .cropBox)
    let rotated = dir.appendingPathComponent("rotated.pdf")
    precondition(doc.write(to: rotated))
    try verify(rotated, index: 0)
    if CommandLine.arguments.count > 1 {
      try verify(URL(fileURLWithPath: CommandLine.arguments[1]), index: 6)
    }
    print(
      "PDF raster coverage is resolution-independent for small, shifted/rotated, and optional sample pages; export preserves physical size and coverage."
    )
  }
}
