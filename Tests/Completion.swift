import AppKit
import Foundation
import PDFKit

@main struct Completion {
  @MainActor static func main() async throws {
    let source = URL(fileURLWithPath: CommandLine.arguments[1])
    let out = URL(fileURLWithPath: CommandLine.arguments[2])
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let model = Studio()
    model.load(source)
    for _ in 0..<1200 {
      if !model.loading { break }
      try await Task.sleep(for: .milliseconds(25))
    }
    precondition(model.pages.count == 7)
    model.set(\.paper, 0.44, name: "Paper")
    model.addRegion(CGRect(x: 0.2, y: 0.3, width: 0.2, height: 0.3), to: 0)
    model.selectBatch([0, 2, 4])
    model.applySelected()
    precondition(
      model.pages[0].current.paper == 0.44 && model.pages[2].current.paper == 0.44
        && model.pages[4].current.paper == 0.44)
    precondition(model.pages[1].current == model.pages[1].recommended)
    model.markReviewed(true)
    precondition(model.reviewCount == 3)
    model.undo()
    precondition(model.reviewCount == 0)
    model.redo()
    precondition(model.reviewCount == 3)
    model.setLayout(.spreads)
    model.compression = .lossless
    model.exportSize = 0
    let projectURL = out.appendingPathComponent("Regression.ibis")
    try model.writeProject(to: projectURL)
    let project = try IbisProject.read(projectURL)
    precondition(project.matches(source) && project.pages == model.records)
    let wrong = out.appendingPathComponent("wrong.pdf")
    try Data([1, 2, 3]).write(to: wrong)
    precondition(!project.matches(wrong))
    let restored = Studio()
    restored.load(source, project: project, projectFile: projectURL)
    for _ in 0..<1200 {
      if !restored.loading { break }
      try await Task.sleep(for: .milliseconds(25))
    }
    precondition(
      restored.records == model.records && restored.reviewCount == 3 && restored.layout == .spreads
        && restored.compression == .lossless && restored.exportSize == 0 && !restored.isDirty)
    restored.set(\.photoWarmth, 0.15, name: "Warmth")
    precondition(!restored.pages[restored.selected].reviewed && restored.isDirty)
    try await Task.sleep(for: .milliseconds(900))
    let autosaved = try IbisProject.read(projectURL)
    precondition(autosaved.pages == restored.records && !restored.isDirty)
    restored.undo()
    precondition(restored.pages[restored.selected].reviewed)
    restored.flushProjectSave()
    print("Autosave and review invalidation verified.")
    print(
      "Batch edits, review undo/redo and project reopening verified; source fingerprint rejects mismatch."
    )
    try photoAndWarp()
    let pdf = CGPDFDocument(source as CFURL)!
    let dimensions = (1...pdf.numberOfPages).map { Restorer.sourceDimension(pdf.page(at: $0)) }
    print("Source resolution estimates: \(dimensions)")
    precondition(dimensions.allSatisfy { $0 >= 256 && $0 <= 6000 })
    var settings = restored.pages.map(\.current)
    settings[4].geometry.bendLeft = 0.01
    let lossless = out.appendingPathComponent("lossless.pdf")
    try Restorer.exportPDF(
      input: source, output: lossless, settings: settings, maxDimension: 0, ocr: true,
      quality: .lossless
    ) { print("Lossless page \($0)") }
    let result = PDFDocument(url: lossless)!
    precondition(result.pageCount == 7 && (result.page(at: 4)?.string?.count ?? 0) > 100)
    print("Source-estimate lossless export verified: \(result.pageCount) pages; OCR text retained.")
  }
  static func photoAndWarp() throws {
    let w = 200
    let h = 200
    let ctx = CGContext(
      data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
      space: Restorer.colorSpace, bitmapInfo: Restorer.bitmap)!
    let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
    for y in 0..<h {
      for x in 0..<w {
        let v: UInt8 = y == 80 || y == 81 ? 0 : 150
        let k = (y * w + x) * 4
        p[k] = v
        p[k + 1] = v
        p[k + 2] = v
        p[k + 3] = 255
      }
    }
    let img = ctx.makeImage()!
    var a = Adjustments.original
    a.kind = .text
    a.regions = [
      ProtectionRegion(rect: CGRect(x: 0.5, y: 0, width: 0.5, height: 1), treatment: .photo)
    ]
    a.photoExposure = 0.4
    a.photoWarmth = 0.2
    let edited = NSBitmapImageRep(cgImage: try Restorer.restore(img, a))
    let left = edited.colorAt(x: 20, y: 30)!
    let right = edited.colorAt(x: 160, y: 30)!
    precondition(
      abs(left.redComponent - 150.0 / 255) < 0.01 && right.redComponent > left.redComponent + 0.1
        && right.redComponent > right.blueComponent)
    let warped = NSBitmapImageRep(cgImage: try ScanGeometry(bendLeft: 0.04).apply(img))
    precondition(
      warped.colorAt(x: 0, y: 88)!.redComponent < 0.01
        && warped.colorAt(x: 100, y: 80)!.redComponent < 0.01)
    precondition(warped.colorAt(x: 0, y: 80)!.redComponent > 0.5)
    print(
      "Photo-local filters preserve paper; manual bend shifts the spine without moving page center."
    )
  }
}
