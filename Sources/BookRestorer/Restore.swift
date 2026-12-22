import AppKit
import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Vision

enum PageKind: String, CaseIterable, Identifiable, Codable {
  case automatic = "Automatic"
  case text = "Text"
  case drawing = "Drawing"
  case mixed = "Mixed media"
  case photo = "Photograph"
  var id: String { rawValue }
}

enum RegionTreatment: String, Codable, CaseIterable, Identifiable {
  case photo = "Photo"
  case drawing = "Sketch"
  case paper = "Paper"
  var id: String { rawValue }
}
// Normalized coordinates, measured from the top-left of the rendered page.
struct ProtectionRegion: Equatable, Codable, Identifiable {
  let id: UUID
  var rect: CGRect
  var treatment: RegionTreatment
  var protected: Bool { treatment != .paper }
  init(rect: CGRect, treatment: RegionTreatment) {
    self.id = UUID()
    self.rect = rect
    self.treatment = treatment
  }
  init(rect: CGRect, protected: Bool) {
    self.init(rect: rect, treatment: protected ? .photo : .paper)
  }
}
struct RestorationPreview {
  let image: CGImage
  let mask: CGImage?
}
struct Adjustments: Equatable, Codable {
  var kind: PageKind = .automatic
  var balance: Double = 0.75
  var paper: Double = 0.76
  var texture: Double = 0.35
  var illumination: Double = 0.65
  var contrast: Double = 0.10
  var ink: Double = 0.18
  var saturation: Double = 0.0
  var protect: Double = 1
  var protectDrawings: Double = 1
  var descreen: Double = 0
  var specks: Double = 0
  var regions: [ProtectionRegion] = []
  var geometry = ScanGeometry()
  var bindingShadow: Double = 0
  var bleedThrough: Double = 0
  var photoExposure: Double = 0
  var photoContrast: Double = 0
  var photoWarmth: Double = 0
  var photoSaturation: Double = 0
  var photoSharpness: Double = 0
  /// The reusable portion of a treatment, independent of the page's layout and masks.
  var tonalValues: Adjustments {
    var values = self
    values.geometry = ScanGeometry()
    values.regions = []
    return values
  }
  static func builtInPreset(_ kind: PageKind) -> Adjustments {
    switch kind {
    case .automatic: return .standard
    case .text: return .cleanText
    case .drawing: return .archive
    case .mixed:
      var a = standard
      a.kind = .mixed
      return a
    case .photo: return .photo
    }
  }
  static let original = Adjustments(
    balance: 0, paper: 0, texture: 0, illumination: 0, contrast: 0, ink: 0, saturation: 0,
    protect: 1)
  static let standard = Adjustments()
  static let archive = Adjustments(
    kind: .drawing, balance: 0.30, paper: 0, texture: 0, illumination: 0.25, contrast: 0.08, ink: 0)
  static let cleanText = Adjustments(
    kind: .text, balance: 1, paper: 0.95, texture: 0.55, illumination: 0.8, contrast: 0.10,
    ink: 0.45)
  static let photo = Adjustments(
    kind: .photo, balance: 0, paper: 0, texture: 0.12, illumination: 0, contrast: 0.16, ink: 0,
    saturation: 0.05, protect: 1)
}

struct RenderedPage {
  let image: CGImage
  let size: CGSize
}
enum RestoreError: LocalizedError {
  case page, render, export
  var errorDescription: String? {
    switch self {
    case .page: return "Could not read the PDF page."
    case .render: return "Could not render the page."
    case .export: return "Could not write the PDF."
    }
  }
}

final class Restorer {
  static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
  static let bitmap = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
  static func render(_ url: URL, index: Int, maxDimension: Int) throws -> RenderedPage {
    guard let doc = CGPDFDocument(url as CFURL) else { throw RestoreError.page }
    return try render(doc, index: index, maxDimension: maxDimension)
  }
  static func render(_ doc: CGPDFDocument, index: Int, maxDimension: Int) throws -> RenderedPage {
    guard let page = doc.page(at: index + 1) else { throw RestoreError.page }
    let box = page.getBoxRect(.cropBox)
    let rotated = abs(page.rotationAngle) % 180 == 90
    let size = rotated ? CGSize(width: box.height, height: box.width) : box.size
    guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
      maxDimension > 0, maxDimension <= 6000
    else { throw RestoreError.page }
    let scale = CGFloat(maxDimension) / max(size.width, size.height)
    let w = max(1, Int((size.width * scale).rounded()))
    let h = max(1, Int((size.height * scale).rounded()))
    guard
      let ctx = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: colorSpace,
        bitmapInfo: bitmap)
    else { throw RestoreError.render }
    ctx.setFillColor(CGColor.white)
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.interpolationQuality = .high
    // Quartz's PDF drawing transform only scales the page down; if the
    // destination exceeds its point size, it centers the unscaled page.
    // Resolve the crop origin and rotation in PDF points first, then
    // explicitly map those points to the requested raster pixels.
    ctx.scaleBy(x: CGFloat(w) / size.width, y: CGFloat(h) / size.height)
    ctx.concatenate(
      page.getDrawingTransform(
        .cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
    ctx.drawPDFPage(page)
    guard let image = ctx.makeImage() else { throw RestoreError.render }
    return RenderedPage(image: image, size: size)
  }
  static func clamp(_ x: Float, _ min: Float = 0, _ max: Float = 255) -> Float {
    Swift.max(min, Swift.min(max, x))
  }
  static func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = clamp((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)
  }
  struct Tile {
    var r: Float = 0, g: Float = 0, b: Float = 0
    var lum: Float { 0.2126 * r + 0.7152 * g + 0.0722 * b }
    var dense: Float = 0
    var spread: Float = 0
    var protected: Float = 0
  }
  static func restore(_ src: CGImage, _ a: Adjustments) throws -> CGImage {
    let processed = try process(src, a, showMask: false).image
    return try a.geometry.apply(processed)
  }
  static func process(_ src: CGImage, _ a: Adjustments, showMask: Bool) throws -> RestorationPreview
  {
    try Task.checkCancellation()
    let w = src.width
    let h = src.height
    guard
      let ctx = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: colorSpace,
        bitmapInfo: bitmap), let ptr = ctx.data?.assumingMemoryBound(to: UInt8.self)
    else { throw RestoreError.render }
    ctx.draw(src, in: CGRect(x: 0, y: 0, width: w, height: h))
    if a == .original && !showMask { return RestorationPreview(image: src, mask: nil) }
    let nx = 24
    let ny = max(14, Int(Float(h) / Float(w) * 24))
    let stepX = Float(w) / Float(nx)
    let stepY = Float(h) / Float(ny)
    var tiles = Array(repeating: Tile(), count: nx * ny)
    for ty in 0..<ny {
      try Task.checkCancellation()
      for tx in 0..<nx {
        let x0 = Int(Float(tx) * stepX)
        let x1 = min(w, Int(Float(tx + 1) * stepX))
        let y0 = Int(Float(ty) * stepY)
        let y1 = min(h, Int(Float(ty + 1) * stepY))
        var samples: [(Float, Float, Float, Float)] = []
        let strideN = max(1, min(x1 - x0, y1 - y0) / 14)
        for y in stride(from: y0, to: y1, by: strideN) {
          for x in stride(from: x0, to: x1, by: strideN) {
            let i = (y * w + x) * 4
            let r = Float(ptr[i])
            let g = Float(ptr[i + 1])
            let b = Float(ptr[i + 2])
            samples.append((r, g, b, 0.2126 * r + 0.7152 * g + 0.0722 * b))
          }
        }
        samples.sort { $0.3 < $1.3 }
        guard samples.count > 0 else { continue }
        let lo = Int(Float(samples.count - 1) * 0.70)
        let hi = Int(Float(samples.count - 1) * 0.94)
        var r: Float = 0
        var g: Float = 0
        var b: Float = 0
        for s in samples[lo...hi] {
          r += s.0
          g += s.1
          b += s.2
        }
        let n = Float(hi - lo + 1)
        tiles[ty * nx + tx] = Tile(
          r: r / n, g: g / n, b: b / n, spread: samples[hi].3 - samples[lo].3)
      }
    }
    // The brighter, low-chroma tiles define the paper reference. Use a median to reject glare.
    let interior = tiles.indices.filter {
      $0 % nx > 0 && $0 % nx < nx - 1 && $0 / nx > 0 && $0 / nx < ny - 1
    }.map { tiles[$0] }
    let candidates = interior.filter {
      max($0.r, $0.g, $0.b) - min($0.r, $0.g, $0.b) < 65 && $0.lum > 100
    }.sorted { $0.lum > $1.lum }
    let group = Array(candidates.prefix(max(1, candidates.count / 3)))
    let reference = group.isEmpty ? Tile(r: 220, g: 220, b: 220) : group[group.count / 2]
    // Dense, non-paper tiles are grouped into rectangular picture regions. Sketch mode avoids this heuristic.
    for ty in 0..<ny {
      try Task.checkCancellation()
      for tx in 0..<nx {
        let id = ty * nx + tx
        let x0 = Int(Float(tx) * stepX)
        let x1 = min(w, Int(Float(tx + 1) * stepX))
        let y0 = Int(Float(ty) * stepY)
        let y1 = min(h, Int(Float(ty + 1) * stepY))
        let strideN = max(1, min(x1 - x0, y1 - y0) / 12)
        var dense: Float = 0
        var count: Float = 0
        for y in stride(from: y0, to: y1, by: strideN) {
          for x in stride(from: x0, to: x1, by: strideN) {
            let i = (y * w + x) * 4
            let r = Float(ptr[i])
            let g = Float(ptr[i + 1])
            let b = Float(ptr[i + 2])
            let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
            if l < reference.lum - 33
              || abs((r - g) - (reference.r - reference.g))
                + abs((b - g) - (reference.b - reference.g)) > 30
            {
              dense += 1
            }
            count += 1
          }
        }
        tiles[id].dense = dense / max(1, count)
      }
    }
    var photoRegions = [CGRect]()
    var fallbackProtected = Array(repeating: Float(0), count: tiles.count)
    if a.kind == .mixed || a.kind == .automatic {
      var visited = Set<Int>()
      for seed in tiles.indices where tiles[seed].dense > 0.45 && !visited.contains(seed) {
        var stack = [seed]
        var cells = [Int]()
        visited.insert(seed)
        while let k = stack.popLast() {
          cells.append(k)
          let x = k % nx
          let y = k / nx
          for (xx, yy) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
          where xx >= 0 && xx < nx && yy >= 0 && yy < ny {
            let j = yy * nx + xx
            if tiles[j].dense > 0.40 && !visited.contains(j) {
              visited.insert(j)
              stack.append(j)
            }
          }
        }
        let xs = cells.map { $0 % nx }
        let ys = cells.map { $0 / nx }
        let l = xs.min()!
        let r = xs.max()!
        let t = ys.min()!
        let b = ys.max()!
        let area = (r - l + 1) * (b - t + 1)
        if cells.count >= 6 && r - l >= 1 && b - t >= 1 && Float(cells.count) / Float(area) > 0.36 {
          let rough = CGRect(
            x: CGFloat(Float(l) * stepX), y: CGFloat(Float(t) * stepY),
            width: CGFloat(Float(r - l + 1) * stepX), height: CGFloat(Float(b - t + 1) * stepY))
          if let rect = refinePhotoRegion(
            rough, width: w, height: h, pixels: ptr, reference: reference)
          {
            photoRegions.append(rect)
            for yy in 0..<ny {
              for xx in 0..<nx {
                let pt = CGPoint(
                  x: CGFloat((Float(xx) + 0.5) * stepX), y: CGFloat((Float(yy) + 0.5) * stepY))
                if rect.contains(pt) { tiles[yy * nx + xx].protected = 1 }
              }
            }
          } else {
            for yy in t...b {
              for xx in l...r {
                tiles[yy * nx + xx].protected = 1
                fallbackProtected[yy * nx + xx] = 1
              }
            }
          }
        }
      }
    }
    let drawingRegions: [CGRect] =
      (a.kind == .mixed || a.kind == .automatic)
      ? sketchRegions(src).map {
        CGRect(
          x: $0.minX * CGFloat(w), y: $0.minY * CGFloat(h), width: $0.width * CGFloat(w),
          height: $0.height * CGFloat(h))
      } : []
    let paperGaps = photoRegions.flatMap {
      photoPaperGaps($0, width: w, height: h, pixels: ptr, reference: reference)
    }
    let isPhoto = a.kind == .photo
    let photoCoverage = Float(tiles.filter { $0.protected > 0 }.count) / Float(tiles.count)
    let inferredPhoto = a.kind == .automatic && photoCoverage > 0.84
    // Robust local paper field. Shadowed paper can be far darker than the
    // reference, so use chromaticity and the upper-tail spread rather than
    // rejecting every tile below the global brightness threshold.
    let manual = a.regions.map {
      (
        CGRect(
          x: $0.rect.minX * CGFloat(w), y: $0.rect.minY * CGFloat(h),
          width: $0.rect.width * CGFloat(w), height: $0.rect.height * CGFloat(h)), $0.treatment
      )
    }
    var reliable = Array(repeating: Float(0), count: tiles.count)
    for ty in 0..<ny {
      try Task.checkCancellation()
      for tx in 0..<nx {
        let k = ty * nx + tx
        let t = tiles[k]
        let pt = CGPoint(
          x: (CGFloat(tx) + 0.5) * CGFloat(stepX), y: (CGFloat(ty) + 0.5) * CGFloat(stepY))
        let override = manual.last(where: { $0.0.contains(pt) })?.1
        let isProtected =
          override.map { $0 != .paper }
          ?? (t.protected > 0.5 || isPhoto || inferredPhoto
            || drawingRegions.contains(where: { $0.contains(pt) }))
        let chroma =
          abs((t.r - t.g) - (reference.r - reference.g))
          + abs((t.b - t.g) - (reference.b - reference.g))
        if !isProtected && t.lum > max(65, reference.lum - 108) && chroma < 32 && t.spread < 30 {
          // Dense dark regions must be flat in their bright tail to qualify.
          let shadow = t.lum < reference.lum - 35
          if t.dense < 0.45 || (shadow && t.spread < 13) {
            reliable[k] = (1 - smooth(12, 30, t.spread)) * (1 - smooth(14, 32, chroma))
          }
        }
      }
    }
    var field = tiles
    for ty in 0..<ny {
      try Task.checkCancellation()
      for tx in 0..<nx {
        var rr: Float = 0
        var gg: Float = 0
        var bb: Float = 0
        var ww: Float = 0
        // Favor nearby paper samples, extending the search only when a
        // photo or printed block leaves no usable local background.
        for radius in [2, 5, 9] {
          for yy in max(0, ty - radius)...min(ny - 1, ty + radius) {
            for xx in max(0, tx - radius)...min(nx - 1, tx + radius) {
              let k = yy * nx + xx
              let t = tiles[k]
              guard reliable[k] > 0 else { continue }
              let d = Float((xx - tx) * (xx - tx) + (yy - ty) * (yy - ty))
              let weight = reliable[k] / (1 + d * 1.5)
              rr += t.r * weight
              gg += t.g * weight
              bb += t.b * weight
              ww += weight
            }
          }
          if ww > 0.12 { break }
          rr = 0
          gg = 0
          bb = 0
          ww = 0
        }
        field[ty * nx + tx] = ww > 0 ? Tile(r: rr / ww, g: gg / ww, b: bb / ww) : reference
      }
    }
    // Estimate residual spine shadow from the brighter exposed substrate in
    // each tile column, with a narrow edge taper. Avoid protected content.
    var edgeDeficit = [Float](repeating: 0, count: nx)
    if a.bindingShadow > 0 {
      for tx in 0..<nx {
        let samples = (0..<ny).compactMap { ty -> Float? in
          let t = tiles[ty * nx + tx]
          let pt = CGPoint(
            x: (CGFloat(tx) + 0.5) * CGFloat(stepX), y: (CGFloat(ty) + 0.5) * CGFloat(stepY))
          let override = manual.last(where: { $0.0.contains(pt) })?.1
          if override.map({ $0 != .paper })
            ?? (t.protected > 0.5 || drawingRegions.contains(where: { $0.contains(pt) }) || isPhoto
              || inferredPhoto)
          {
            return nil
          }
          let chroma =
            abs((t.r - t.g) - (reference.r - reference.g))
            + abs((t.b - t.g) - (reference.b - reference.g))
          return t.spread < 23 && chroma < 37 && t.lum > 55 ? t.lum : nil
        }.sorted()
        if samples.count >= 3 {
          edgeDeficit[tx] = max(0, reference.lum - samples[Int(Double(samples.count - 1) * 0.65)])
        }
      }
    }
    let paper = Float(a.paper)
    let balance = Float(a.balance)
    let illum = Float(a.illumination)
    let texture = Float(a.texture)
    let contrast = Float(a.contrast)
    let sat = Float(a.saturation)
    let protect = Float(a.protect)
    let ink = Float(a.ink)
    // The original luminance buffer permits a small edge-aware texture gate without
    // sampling already-adjusted pixels.
    var originalLuma = [UInt8]()
    if texture > 0 || a.descreen > 0 || a.specks > 0 || a.bleedThrough > 0 || a.photoSharpness > 0 {
      originalLuma = [UInt8](repeating: 0, count: w * h)
      for i in 0..<w * h {
        let offset = i * 4
        originalLuma[i] = UInt8(
          (Int(ptr[offset]) * 54 + Int(ptr[offset + 1]) * 183 + Int(ptr[offset + 2]) * 19) / 256)
      }
    }
    // Descreening samples immutable original pixels, not previously processed rows.
    let originalRGB = a.descreen > 0 ? Array(UnsafeBufferPointer(start: ptr, count: w * h * 4)) : []
    var maskBytes = showMask ? [UInt8](repeating: 0, count: w * h * 4) : []
    let radius = max(1, Int((Double(max(w, h)) / 1500).rounded()))
    let hasPhotoEdits =
      a.photoExposure != 0 || a.photoContrast != 0 || a.photoWarmth != 0 || a.photoSaturation != 0
      || a.photoSharpness != 0
    for y in 0..<h {
      try Task.checkCancellation()
      let activeManual = manual.filter { CGFloat(y) >= $0.0.minY && CGFloat(y) <= $0.0.maxY }
      let activeDrawings = drawingRegions.filter {
        CGFloat(y) >= $0.minY - 2 && CGFloat(y) <= $0.maxY + 2
      }
      let activeRegions = photoRegions.filter {
        CGFloat(y) >= $0.minY - 2 && CGFloat(y) <= $0.maxY + 2
      }
      let activeGaps = paperGaps.filter { CGFloat(y) >= $0.minY && CGFloat(y) <= $0.maxY }
      let fy = clamp(Float(y) / stepY - 0.5, 0, Float(ny - 1))
      let y0 = Int(fy)
      let y1 = min(ny - 1, y0 + 1)
      let dy = fy - Float(y0)
      for x in 0..<w {
        let fx = clamp(Float(x) / stepX - 0.5, 0, Float(nx - 1))
        let x0 = Int(fx)
        let x1 = min(nx - 1, x0 + 1)
        let dx = fx - Float(x0)
        let t0 = y0 * nx + x0
        let t1 = y0 * nx + x1
        let t2 = y1 * nx + x0
        let t3 = y1 * nx + x1
        let s0 = (1 - dx) * (1 - dy)
        let s1 = dx * (1 - dy)
        let s2 = (1 - dx) * dy
        let s3 = dx * dy
        let pr = field[t0].r * s0 + field[t1].r * s1 + field[t2].r * s2 + field[t3].r * s3
        let pg = field[t0].g * s0 + field[t1].g * s1 + field[t2].g * s2 + field[t3].g * s3
        let pb = field[t0].b * s0 + field[t1].b * s1 + field[t2].b * s2 + field[t3].b * s3
        var mask =
          isPhoto || inferredPhoto
          ? 1
          : smooth(
            0.10, 0.75,
            fallbackProtected[t0] * s0 + fallbackProtected[t1] * s1 + fallbackProtected[t2] * s2
              + fallbackProtected[t3] * s3)
        let i = (y * w + x) * 4
        var r = Float(ptr[i])
        var g = Float(ptr[i + 1])
        var b = Float(ptr[i + 2])
        let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let localL = 0.2126 * pr + 0.7152 * pg + 0.0722 * pb
        let chroma = abs((r - g) - (pr - pg)) + abs((b - g) - (pb - pg))
        let neutral = (1 - smooth(10, 45, chroma))
        let highlight = smooth(localL - 64, localL - 8, l)
        let paperLike = neutral * highlight
        // A tile mask must not protect adjacent exposed paper. Fade protection on substrate-like pixels at edges.
        if !isPhoto && !inferredPhoto {
          let density =
            tiles[t0].dense * s0 + tiles[t1].dense * s1 + tiles[t2].dense * s2 + tiles[t3].dense
            * s3
          mask *= 1 - paperLike * (1 - smooth(0.42, 0.90, density)) * 0.96
        }
        // A confidently detected photographic rectangle overrides the coarse mask.
        // Feather by just two pixels, not an entire analysis tile.
        for rect in activeRegions {
          let distance = min(
            Float(CGFloat(x) - rect.minX), Float(rect.maxX - CGFloat(x)),
            Float(CGFloat(y) - rect.minY), Float(rect.maxY - CGFloat(y)))
          mask = max(mask, smooth(-1, 2, distance))
        }
        if activeGaps.contains(where: { CGFloat(x) >= $0.minX && CGFloat(x) <= $0.maxX }) {
          // Remove only substrate-like pixels from a narrow paper gap;
          // photographs with skewed boundaries retain their actual subject.
          mask *= 1 - smooth(0.4, 0.9, paperLike)
        }
        var drawingMask: Float = 0
        for rect in activeDrawings {
          let distance = min(
            Float(CGFloat(x) - rect.minX), Float(rect.maxX - CGFloat(x)),
            Float(CGFloat(y) - rect.minY), Float(rect.maxY - CGFloat(y)))
          drawingMask = max(drawingMask, smooth(-1, 2, distance))
        }
        mask *= 1 - drawingMask
        for (rect, treatment) in activeManual
        where CGFloat(x) >= rect.minX && CGFloat(x) <= rect.maxX {
          mask = treatment == .photo ? 1 : 0
          drawingMask = treatment == .drawing ? 1 : 0
        }
        let preserveDrawing = drawingMask * Float(a.protectDrawings)
        if showMask {
          if preserveDrawing > mask * protect {
            maskBytes[i] = 240
            maskBytes[i + 1] = 164
            maskBytes[i + 2] = 35
            maskBytes[i + 3] = UInt8(clamp(preserveDrawing * 150))
          } else {
            maskBytes[i] = 30
            maskBytes[i + 1] = 160
            maskBytes[i + 2] = 255
            maskBytes[i + 3] = UInt8(clamp(mask * protect * 150))
          }
        }
        // Full sketch protection is an exact bypass, including image tone
        // controls and descreen, preserving original paper and pencil texture.
        if preserveDrawing >= 0.9999 { continue }
        let p = 1 - mask * protect
        if a.descreen > 0 && mask > 0.05 {
          var filtered = descreenPixel(
            x: x, y: y, w: w, h: h, radius: radius, rgb: originalRGB, luma: originalLuma)
          if radius > 1 {
            let finer = descreenPixel(
              x: x, y: y, w: w, h: h, radius: radius - 1, rgb: originalRGB, luma: originalLuma)
            if finer.3 > filtered.3 { filtered = finer }
          }
          let amount = Float(a.descreen) * mask * filtered.3
          r += (filtered.0 - r) * amount
          g += (filtered.1 - g) * amount
          b += (filtered.2 - b) * amount
        }
        var speckAmount: Float = 0
        if a.specks > 0 && p > 0.5 && neutral > 0.8 && l < localL - 35
          && isolatedSpeck(
            x: x, y: y, w: w, h: h, radius: radius, luma: originalLuma, paper: localL)
        {
          speckAmount = Float(a.specks) * p
          r += (pr - r) * speckAmount
          g += (pg - g) * speckAmount
          b += (pb - b) * speckAmount
        }
        // All substrate corrections follow the same protection multiplier.
        // At full protection, the original photographic color is untouched;
        // deliberate image controls (contrast, saturation, descreen) remain available.
        let wb = balance * p
        r += (reference.lum - reference.r) * wb
        g += (reference.lum - reference.g) * wb
        b += (reference.lum - reference.b) * wb
        let lighting = (reference.lum - localL) * illum * p
        let edgeDistance = min(Float(x) / Float(w), 1 - Float(x) / Float(w))
        let edgeWeight = 1 - smooth(0.055, 0.23, edgeDistance)
        let deficit = edgeDeficit[x0] * (1 - dx) + edgeDeficit[x1] * dx
        let shadow =
          max(0, deficit * p - max(0, lighting)) * Float(a.bindingShadow) * edgeWeight * neutral
          * smooth(localL - 85, localL - 22, l)
        r += lighting + shadow
        g += lighting + shadow
        b += lighting + shadow
        let whiteLift = (255 - reference.lum) * paper * p
        // Lift paper, not ink. Antialiased characters retain their original dark cores.
        let lift = whiteLift * (highlight + (1 - highlight) * speckAmount)
        r += lift
        g += lift
        b += lift
        if texture > 0 {
          let k = y * w + x
          let center = Int(originalLuma[k])
          let edge = Float(
            max(
              abs(Int(originalLuma[y * w + max(0, x - 1)]) - center),
              abs(Int(originalLuma[y * w + min(w - 1, x + 1)]) - center),
              abs(Int(originalLuma[max(0, y - 1) * w + x]) - center),
              abs(Int(originalLuma[min(h - 1, y + 1) * w + x]) - center)))
          let flatness = 1 - smooth(9, 25, edge)
          let nearPaper = 1 - smooth(8, 34, abs(l - localL))
          let amount = texture * p * neutral * nearPaper * flatness
          let tr = pr + (reference.lum - reference.r) * wb + lighting + whiteLift
          let tg = pg + (reference.lum - reference.g) * wb + lighting + whiteLift
          let tb = pb + (reference.lum - reference.b) * wb + lighting + whiteLift
          r += (tr - r) * amount
          g += (tg - g) * amount
          b += (tb - b) * amount
        }
        // Faint reverse-side printing is low contrast and neutral. Do
        // not suppress pixels next to a dark foreground stroke.
        var bleed: Float = 0
        if a.bleedThrough > 0 && p > 0.01 {
          let d = localL - l
          let faint = smooth(6, 17, d) * (1 - smooth(30, 52, d))
          if faint > 0.01 && neutral > 0.5 {
            let reach = max(1, radius * 2)
            var darkest = Float(originalLuma[y * w + x])
            for yy in max(0, y - reach)...min(h - 1, y + reach) {
              for xx in max(0, x - reach)...min(w - 1, x + reach) {
                darkest = min(darkest, Float(originalLuma[yy * w + xx]))
              }
            }
            let isolated = 1 - smooth(45, 72, localL - darkest)
            bleed = Float(a.bleedThrough) * p * neutral * faint * isolated
            let targetR = pr + (reference.lum - reference.r) * wb + lighting + shadow + whiteLift
            let targetG = pg + (reference.lum - reference.g) * wb + lighting + shadow + whiteLift
            let targetB = pb + (reference.lum - reference.b) * wb + lighting + shadow + whiteLift
            r += (targetR - r) * bleed
            g += (targetG - g) * bleed
            b += (targetB - b) * bleed
          }
        }
        // Ink density selectively lowers dark neutral marks on exposed paper.
        // It has no effect on the paper white point or protected photographs.
        let inkWeight = smooth(17, 70, localL - l) * neutral * p * (1 - speckAmount) * (1 - bleed)
        let inkScale = 1 - ink * inkWeight * 0.66
        r *= inkScale
        g *= inkScale
        b *= inkScale
        let c = contrast * (1 - mask * 0.42)
        r += (r - 128) * c
        g += (g - 128) * c
        b += (b - 128) * c
        let grey = 0.2126 * r + 0.7152 * g + 0.0722 * b
        r += (r - grey) * sat
        g += (g - grey) * sat
        b += (b - grey) * sat
        // These controls are deliberately independent of paper restoration.
        if hasPhotoEdits && mask > 0.001 {
          let exposure = Float(a.photoExposure) * mask
          let gain = pow(2, exposure)
          let tone = Float(a.photoContrast) * mask
          let warmth = Float(a.photoWarmth) * mask * 32
          r = r * gain + (r - 128) * tone + warmth
          g = g * gain + (g - 128) * tone
          b = b * gain + (b - 128) * tone - warmth
          let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
          let saturation = Float(a.photoSaturation) * mask
          r += (r - lum) * saturation
          g += (g - lum) * saturation
          b += (b - lum) * saturation
          if a.photoSharpness > 0 && x > radius && x < w - radius - 1 && y > radius
            && y < h - radius - 1
          {
            let k = y * w + x
            let d = radius
            let blur =
              (Float(originalLuma[k - d]) + Float(originalLuma[k + d])
                + Float(originalLuma[k - d * w]) + Float(originalLuma[k + d * w])) / 4
            let detail =
              clamp(Float(originalLuma[k]) - blur, -32, 32) * Float(a.photoSharpness) * mask
              * (1 - Float(a.descreen) * 0.8)
            r += detail
            g += detail
            b += detail
          }
        }
        r += (Float(ptr[i]) - r) * preserveDrawing
        g += (Float(ptr[i + 1]) - g) * preserveDrawing
        b += (Float(ptr[i + 2]) - b) * preserveDrawing
        ptr[i] = UInt8(clamp(r))
        ptr[i + 1] = UInt8(clamp(g))
        ptr[i + 2] = UInt8(clamp(b))
      }
    }
    guard let output = ctx.makeImage() else { throw RestoreError.render }
    var overlay: CGImage?
    if showMask, let provider = CGDataProvider(data: Data(maskBytes) as CFData) {
      overlay = CGImage(
        width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
        space: colorSpace,
        bitmapInfo: CGBitmapInfo(
          rawValue: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.last.rawValue),
        provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
    return RestorationPreview(image: output, mask: overlay)
  }

}

extension Restorer {
  static func recommend(_ image: CGImage) -> Adjustments {
    let w = 96
    let h = max(32, Int(96.0 * Double(image.height) / Double(image.width)))
    guard
      let ctx = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: colorSpace,
        bitmapInfo: bitmap), let p = ctx.data?.assumingMemoryBound(to: UInt8.self)
    else { return .standard }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    var samples = [Float]()
    var colors = [Float]()
    for i in 0..<(w * h) {
      let r = Float(p[i * 4])
      let g = Float(p[i * 4 + 1])
      let b = Float(p[i * 4 + 2])
      samples.append(0.2126 * r + 0.7152 * g + 0.0722 * b)
      colors.append(max(r, g, b) - min(r, g, b))
    }
    let sorted = samples.sorted()
    let ref = sorted[Int(Double(sorted.count - 1) * 0.85)]
    let dark = Float(samples.filter { $0 < ref - 48 }.count) / Float(samples.count)
    let colorful = Float(colors.filter { $0 > 45 }.count) / Float(colors.count)
    var blocks = 0
    var dense = 0
    for y in stride(from: 0, to: h - 8, by: 8) {
      for x in stride(from: 0, to: w - 8, by: 8) {
        var count = 0
        for yy in y..<y + 8 {
          for xx in x..<x + 8 { if samples[yy * w + xx] < ref - 35 { count += 1 } }
        }
        blocks += 1
        if count > 40 { dense += 1 }
      }
    }
    let coverage = Double(dense) / Double(max(1, blocks))
    if !sketchRegions(image).isEmpty {
      var a = Adjustments.standard
      a.kind = .mixed
      return a
    }
    if coverage > 0.72 { return .photo }
    if coverage < 0.28 && colorful > 0.045 { return .archive }
    if coverage > 0.11 || dark > 0.24 {
      var a = Adjustments.standard
      a.kind = .mixed
      return a
    }
    if colorful > 0.045 { return .archive }
    // Distinguish a pale archival sketch from neutral printed text by substrate chroma.
    let marginColors = colors.enumerated().filter { samples[$0.offset] > ref - 12 }.map {
      $0.element
    }.sorted()
    if !marginColors.isEmpty && marginColors[marginColors.count / 2] > 28 { return .archive }
    return .cleanText
  }
}
