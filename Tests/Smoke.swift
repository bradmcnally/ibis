import AppKit
import Foundation
import PDFKit

@main struct Smoke {
  static func main() throws {
    verifyPageLayouts()
    try verifyInkDensity()
    try verifyNewFilters()
    try verifyScanCorrection()
    let input = URL(fileURLWithPath: CommandLine.arguments[1])
    let out = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let doc = CGPDFDocument(input as CFURL)!
    var settings = [Adjustments]()
    for n in 0..<doc.numberOfPages {
      let original = try Restorer.render(input, index: n, maxDimension: 1200)
      let a = Restorer.recommend(original.image)
      settings.append(a)
      if a.kind == .drawing {
        precondition(
          a.texture == 0 && a.paper == 0,
          "Drawing recommendations should retain the original substrate")
      }
      let image = try Restorer.restore(original.image, a)
      let bitmap = NSBitmapImageRep(cgImage: image)
      let data = bitmap.representation(using: .png, properties: [:])!
      try data.write(to: out.appendingPathComponent("restored-\(n+1).png"))
      print("Page \(n+1): \(a.kind.rawValue)")
    }
    let destination = out.appendingPathComponent("test-restored.pdf")
    try Restorer.exportPDF(
      input: input, output: destination, settings: settings, maxDimension: 3200, ocr: true
    ) { print("Exported \($0)") }
    let result = PDFDocument(url: destination)!
    precondition(result.pageCount == doc.numberOfPages)
    let count = result.page(at: 4)?.string?.count ?? 0
    print("Verified: \(result.pageCount) pages; text page OCR: \(count) chars")
    precondition(count > 100)
    // Crop one real page and check that exported PDF geometry and searchable text survive.
    settings[4].geometry = ScanGeometry(angle: 1, left: 0.04, right: 0.02, top: 0.02, bottom: 0.01)
    let geometryDestination = out.appendingPathComponent("test-geometry.pdf")
    try Restorer.exportPDF(
      input: input, output: geometryDestination, settings: settings, maxDimension: 1200, ocr: true
    ) { _ in }
    let changed = PDFDocument(url: geometryDestination)!
    let sourceBox = result.page(at: 4)!.bounds(for: .cropBox)
    let changedBox = changed.page(at: 4)!.bounds(for: .cropBox)
    precondition(
      abs(changedBox.width / sourceBox.width - 0.94) < 0.003
        && abs(changedBox.height / sourceBox.height - 0.97) < 0.003)
    precondition((changed.page(at: 4)?.string?.count ?? 0) > 100)
    print("Geometry export: crop dimensions and searchable text verified")
  }
  static func verifyScanCorrection() throws {
    let w = 300
    let h = 400
    func raster(_ fill: (Int, Int) -> UInt8) -> CGImage {
      let ctx = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
        space: Restorer.colorSpace, bitmapInfo: Restorer.bitmap)!
      let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
      for y in 0..<h {
        for x in 0..<w {
          let v = fill(x, y)
          let i = (y * w + x) * 4
          p[i] = v
          p[i + 1] = v
          p[i + 2] = v
          p[i + 3] = 255
        }
      }
      return ctx.makeImage()!
    }
    func pixel(_ img: CGImage, _ x: Int, _ y: Int) -> Int {
      let rep = NSBitmapImageRep(cgImage: img)
      return Int((rep.colorAt(x: x, y: y)!.redComponent * 255).rounded())
    }
    let lines = raster { x, y in
      (40..<260).contains(x) && (40..<360).contains(y) && y % 18 < 3 && x % 13 < 9 ? 35 : 230
    }
    let tilted = try ScanGeometry(angle: 2).apply(lines)
    let angle = Restorer.suggestedDeskew(tilted)
    print("Deskew estimated: \(String(describing:angle))")
    precondition(angle != nil && abs(angle! + 2) < 0.75)
    let rim = raster { x, y in x < 12 || y < 8 ? 15 : 228 }
    let crop = Restorer.suggestedCrop(rim)!
    precondition(
      abs(crop.left - 0.04) < 0.01 && abs(crop.top - 0.02) < 0.01 && crop.right == 0
        && crop.bottom == 0)
    let cropped = try crop.apply(rim)
    precondition(cropped.width == 288 && cropped.height == 392 && pixel(cropped, 5, 5) > 200)
    let combined = ScanGeometry(
      angle: 2, left: 0.04, right: 0.03, top: 0.02, bottom: 0.01, bendLeft: 0.01)
    let full = try combined.withoutCrop.apply(rim)
    let guideResult = try combined.cropImage(full)
    let exportResult = try combined.apply(rim)
    precondition(
      full.width == w && full.height == h && combined.withoutCrop.angle == 2
        && combined.withoutCrop.bendLeft == 0.01)
    precondition(
      guideResult.width == exportResult.width && guideResult.height == exportResult.height)
    for y in stride(from: 0, to: guideResult.height, by: 31) {
      for x in stride(from: 0, to: guideResult.width, by: 31) {
        precondition(pixel(guideResult, x, y) == pixel(exportResult, x, y))
      }
    }
    let transform = crop.pageTransform(size: CGSize(width: w, height: h), width: w, height: h)
    let point = CGPoint(x: 12, y: 392).applying(transform)
    precondition(abs(point.x) < 0.1 && abs(point.y - 392) < 0.1)
    let shadow = raster { x, y in UInt8(140 + min(90, x * 2)) }
    var a = Adjustments.original
    a.kind = .text
    a.bindingShadow = 1
    let fixed = try Restorer.restore(shadow, a)
    precondition(
      pixel(fixed, 5, 200) > pixel(shadow, 5, 200) + 25
        && abs(pixel(fixed, 150, 200) - pixel(shadow, 150, 200)) <= 1)
    let bleed = raster { x, y in
      (87..<94).contains(x) && (90..<140).contains(y)
        ? 207 : (160..<165).contains(x) && (90..<140).contains(y) ? 75 : 232
    }
    a = Adjustments.original
    a.kind = .text
    a.bleedThrough = 1
    let clean = try Restorer.restore(bleed, a)
    print("Bleed \(pixel(bleed,90,110)) → \(pixel(clean,90,110)); ink \(pixel(clean,162,110))")
    precondition(
      pixel(clean, 90, 110) > 220 && abs(pixel(clean, 162, 110) - pixel(bleed, 162, 110)) <= 1)
    a.regions = [
      ProtectionRegion(rect: CGRect(x: 0.2, y: 0.2, width: 0.3, height: 0.3), treatment: .drawing)
    ]
    let protected = try Restorer.restore(bleed, a)
    precondition(pixel(protected, 90, 110) == pixel(bleed, 90, 110))
    print(
      "Scanner crop, coordinate transform, edge shadow, faint bleed and sketch protection verified")
  }
  static func verifyPageLayouts() {
    precondition(PageLayout.single.indices(containing: 2, count: 7) == [2])
    precondition(PageLayout.spreads.indices(containing: 0, count: 7) == [0, 1])
    precondition(PageLayout.spreads.indices(containing: 1, count: 7) == [0, 1])
    precondition(PageLayout.spreads.indices(containing: 6, count: 7) == [6])
    precondition(PageLayout.cover.indices(containing: 0, count: 7) == [0])
    precondition(PageLayout.cover.indices(containing: 2, count: 7) == [1, 2])
    precondition(PageLayout.cover.indices(containing: 5, count: 6) == [5])
    for layout in PageLayout.allCases {
      for count in 1...10 {
        var visited = [Int]()
        var selected = 0
        while true {
          let spread = layout.indices(containing: selected, count: count)
          visited += spread
          for page in spread {
            precondition(layout.indices(containing: page, count: count) == spread)
            precondition(
              layout.adjacent(to: page, count: count, direction: 1)
                == layout.adjacent(to: selected, count: count, direction: 1))
            precondition(
              layout.adjacent(to: page, count: count, direction: -1)
                == layout.adjacent(to: selected, count: count, direction: -1))
          }
          guard let next = layout.adjacent(to: selected, count: count, direction: 1) else { break }
          precondition(layout.adjacent(to: next, count: count, direction: -1) == selected)
          selected = next
        }
        precondition(visited == Array(0..<count))
      }
    }
    print("Page layouts: single, spreads, and cover spreads verified for odd/even document lengths")
  }
  static func verifyNewFilters() throws {
    let w = 240
    let h = 240
    func image(_ fill: (UnsafeMutablePointer<UInt8>, Int, Int) -> Void) -> CGImage {
      let c = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
        space: Restorer.colorSpace, bitmapInfo: Restorer.bitmap)!
      let p = c.data!.assumingMemoryBound(to: UInt8.self)
      for y in 0..<h { for x in 0..<w { fill(p, x, y) } }
      return c.makeImage()!
    }
    func sample(_ img: CGImage, _ x: Int, _ y: Int) -> Int {
      let c = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
        space: Restorer.colorSpace, bitmapInfo: Restorer.bitmap)!
      c.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
      return Int(c.data!.assumingMemoryBound(to: UInt8.self)[(y * w + x) * 4])
    }
    func set(_ p: UnsafeMutablePointer<UInt8>, _ x: Int, _ y: Int, _ v: UInt8) {
      let i = (y * w + x) * 4
      p[i] = v
      p[i + 1] = v
      p[i + 2] = v
      p[i + 3] = 255
    }
    let shadow = image { p, x, y in set(p, x, y, UInt8(145 + x * 90 / (w - 1))) }
    var a = Adjustments.original
    a.kind = .text
    a.illumination = 1
    let fixed = try Restorer.restore(shadow, a)
    let before = sample(shadow, 210, 120) - sample(shadow, 30, 120)
    let after = abs(sample(fixed, 210, 120) - sample(fixed, 30, 120))
    precondition(after < before / 2, "Adaptive illumination should flatten a broad shadow")
    print("Illumination gradient: \(before) → \(after)")
    let pale = image { p, x, y in set(p, x, y, 180) }
    a = Adjustments.original
    a.kind = .text
    a.paper = 1
    a.regions = [
      ProtectionRegion(rect: CGRect(x: 0, y: 0, width: 0.5, height: 0.5), protected: true)
    ]
    let protected = try Restorer.process(pale, a, showMask: true)
    let overlay = NSBitmapImageRep(cgImage: protected.mask!)
    precondition(
      overlay.colorAt(x: 50, y: 50)!.alphaComponent > 0.5
        && overlay.colorAt(x: 190, y: 190)!.alphaComponent < 0.05)
    precondition(
      sample(protected.image, 50, 50) == 180 && sample(protected.image, 50, 190) > 220
        && sample(protected.image, 190, 50) > 220)
    a.regions.append(
      ProtectionRegion(rect: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2), protected: false))
    let exposed = try Restorer.restore(pale, a)
    precondition(sample(exposed, 50, 50) > 220)
    print("Normalized mask orientation and last-region override verified")
    // A tinted scan should keep exact RGB values within fully protected
    // regions regardless of all the paper restoration settings.
    let tinted = image { p, x, y in
      let i = (y * w + x) * 4
      p[i] = 225
      p[i + 1] = 205
      p[i + 2] = 185
      p[i + 3] = 255
      if (40...80).contains(x) && (40...80).contains(y) {
        p[i] = 128
        p[i + 1] = 108
        p[i + 2] = 88
      }
    }
    a = Adjustments.cleanText
    a.contrast = 0
    a.saturation = 0
    a.specks = 1
    a.regions = [
      ProtectionRegion(rect: CGRect(x: 0, y: 0, width: 0.5, height: 0.5), protected: true)
    ]
    let preserved = try Restorer.restore(tinted, a)
    let inputRep = NSBitmapImageRep(cgImage: tinted)
    let resultRep = NSBitmapImageRep(cgImage: preserved)
    for pt in [(20, 20), (60, 60)] {
      let lhs = inputRep.colorAt(x: pt.0, y: pt.1)!
      let rhs = resultRep.colorAt(x: pt.0, y: pt.1)!
      precondition(
        abs(lhs.redComponent - rhs.redComponent) < 0.005
          && abs(lhs.greenComponent - rhs.greenComponent) < 0.005
          && abs(lhs.blueComponent - rhs.blueComponent) < 0.005)
    }
    precondition(sample(preserved, 200, 200) > sample(tinted, 200, 200))
    print("Full protection preserves RGB while exposed paper is corrected")
    let mixed = image { p, x, y in
      let i = (y * w + x) * 4
      let inSketch = (48..<188).contains(x) && (35..<155).contains(y)
      let line =
        inSketch && ((x % 28 == 0 && y > 43 && y < 147) || (y % 29 == 0 && x > 55 && x < 180))
      let inPhoto = (70..<170).contains(x) && (178..<219).contains(y)
      let value: (UInt8, UInt8, UInt8) =
        line
        ? (73, 69, 63)
        : inSketch
          ? (211, 191, 165)
          : inPhoto ? (UInt8(40 + x % 70), 70, UInt8(85 + y % 60)) : (232, 229, 225)
      p[i] = value.0
      p[i + 1] = value.1
      p[i + 2] = value.2
      p[i + 3] = 255
    }
    let regions = Restorer.sketchRegions(mixed)
    print("Detected sketch rectangles: \(regions)")
    precondition(
      regions.count == 1 && regions[0].contains(CGPoint(x: 0.5, y: 0.4))
        && !regions[0].contains(CGPoint(x: 0.5, y: 0.84)))
    precondition(Restorer.recommend(mixed).kind == .mixed)
    a = Restorer.recommend(mixed)
    a.descreen = 1
    let sketchPreview = try Restorer.process(mixed, a, showMask: true)
    let maskRep = NSBitmapImageRep(cgImage: sketchPreview.mask!)
    let amber = maskRep.colorAt(x: 100, y: 100)!
    precondition(amber.redComponent > amber.blueComponent && amber.alphaComponent > 0.5)
    let mixedRep = NSBitmapImageRep(cgImage: mixed)
    let sketchRep = NSBitmapImageRep(cgImage: sketchPreview.image)
    for pt in [(100, 100), (112, 100)] {
      let lhs = mixedRep.colorAt(x: pt.0, y: pt.1)!
      let rhs = sketchRep.colorAt(x: pt.0, y: pt.1)!
      precondition(
        abs(lhs.redComponent - rhs.redComponent) < 0.005
          && abs(lhs.greenComponent - rhs.greenComponent) < 0.005
          && abs(lhs.blueComponent - rhs.blueComponent) < 0.005)
    }
    precondition(sample(sketchPreview.image, 20, 20) > sample(mixed, 20, 20))
    a.regions = [
      ProtectionRegion(rect: CGRect(x: 0.35, y: 0.35, width: 0.2, height: 0.2), treatment: .paper)
    ]
    let cleanedSketch = try Restorer.restore(mixed, a)
    precondition(sample(cleanedSketch, 100, 100) != sample(mixed, 100, 100))
    a.regions = [
      ProtectionRegion(rect: CGRect(x: 0, y: 0, width: 0.18, height: 0.18), treatment: .drawing)
    ]
    let manualSketch = try Restorer.restore(mixed, a)
    precondition(sample(manualSketch, 20, 20) == sample(mixed, 20, 20))
    print(
      "Sketch stays pixel-identical, book paper brightens; manual Paper and Sketch override verified"
    )
    let dust = image { p, x, y in
      set(p, x, y, (x == 100 && y == 100 || x == 120 && (90...150).contains(y)) ? 60 : 230)
    }
    a = Adjustments.cleanText
    a.specks = 1
    let cleaned = try Restorer.restore(dust, a)
    precondition(sample(cleaned, 100, 100) > 210 && sample(cleaned, 120, 110) < 80)
    print("Speck suppressed; connected stroke retained")
    let pattern = image { p, x, y in set(p, x, y, UInt8((x + y) % 2 == 0 ? 100 : 160)) }
    a = Adjustments.original
    a.kind = .photo
    a.descreen = 1
    let screened = try Restorer.restore(pattern, a)
    let delta = abs(sample(screened, 100, 100) - sample(screened, 101, 100))
    precondition(delta < 35, "Descreening should reduce periodic contrast")
    print("Screen-dot contrast: 60 → \(delta)")
  }
  static func verifyInkDensity() throws {
    let w = 240
    let h = 240
    let ctx = CGContext(
      data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
      space: Restorer.colorSpace, bitmapInfo: Restorer.bitmap)!
    ctx.setFillColor(CGColor(gray: 0.86, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.setFillColor(CGColor(gray: 0.42, alpha: 1))
    ctx.fill(CGRect(x: 80, y: 100, width: 80, height: 3))
    let original = ctx.makeImage()!
    var a = Adjustments.original
    a.kind = .text
    let clean = try Restorer.restore(original, a)
    a.ink = 0.75
    let dense = try Restorer.restore(original, a)
    func sample(_ image: CGImage, _ x: Int, _ y: Int) -> Int {
      let c = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
        space: Restorer.colorSpace, bitmapInfo: Restorer.bitmap)!
      c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
      return Int(c.data!.assumingMemoryBound(to: UInt8.self)[(y * w + x) * 4])
    }
    let paper = sample(clean, 30, 30)
    let paperAfter = sample(dense, 30, 30)
    let ink = min(sample(clean, 120, 101), sample(clean, 120, 138))
    let inkAfter = min(sample(dense, 120, 101), sample(dense, 120, 138))
    precondition(abs(paper - paperAfter) <= 1, "Ink density should not alter the paper background")
    precondition(inkAfter < ink - 15, "Ink density should darken the printed mark")
    print("Ink density verified: paper \(paper) → \(paperAfter), ink \(ink) → \(inkAfter)")
  }
}
