import CoreGraphics
import Foundation

/// Coordinates for crop are fractions of the original, deskewed canvas.
/// The source page and all region overrides remain unmodified.
struct ScanGeometry: Equatable, Codable {
  var angle: Double = 0  // Positive rotates clockwise in the preview.
  var left: Double = 0
  var right: Double = 0
  var top: Double = 0
  var bottom: Double = 0
  // Signed vertical correction as a fraction of page height, fading inward.
  var bendLeft: Double = 0
  var bendRight: Double = 0
  func dewarpShift(x: Double) -> Double {
    let left = max(0, 1 - x / 0.43)
    let right = max(0, 1 - (1 - x) / 0.43)
    return bendLeft * left * left + bendRight * right * right
  }

  var crop: CGRect {
    let l = max(0, min(0.30, left))
    let r = max(0, min(0.30, right))
    let t = max(0, min(0.30, top))
    let b = max(0, min(0.30, bottom))
    return CGRect(x: l, y: t, width: 1 - l - r, height: 1 - t - b)
  }
  var withoutCrop: ScanGeometry {
    var g = self
    g.left = 0
    g.right = 0
    g.top = 0
    g.bottom = 0
    return g
  }
  var hasCrop: Bool { crop != CGRect(x: 0, y: 0, width: 1, height: 1) }
  static func isCropAdjustment(_ path: WritableKeyPath<Adjustments, Double>) -> Bool {
    path == \Adjustments.geometry.left || path == \Adjustments.geometry.right
      || path == \Adjustments.geometry.top || path == \Adjustments.geometry.bottom
  }
  func cropImage(_ image: CGImage) throws -> CGImage {
    guard hasCrop else { return image }
    guard let result = image.cropping(to: pixelCrop(width: image.width, height: image.height))
    else { throw RestoreError.render }
    return result
  }
  var isIdentity: Bool {
    angle == 0 && bendLeft == 0 && bendRight == 0 && crop == CGRect(x: 0, y: 0, width: 1, height: 1)
  }
  func pixelCrop(width: Int, height: Int) -> CGRect {
    let c = crop
    let x0 = Int((c.minX * CGFloat(width)).rounded())
    let x1 = Int((c.maxX * CGFloat(width)).rounded())
    let y0 = Int((c.minY * CGFloat(height)).rounded())
    let y1 = Int((c.maxY * CGFloat(height)).rounded())
    return CGRect(x: x0, y: y0, width: max(1, x1 - x0), height: max(1, y1 - y0))
  }
  func croppedPageSize(_ size: CGSize, width: Int, height: Int) -> CGSize {
    let c = pixelCrop(width: width, height: height)
    return CGSize(
      width: size.width * c.width / CGFloat(width), height: size.height * c.height / CGFloat(height)
    )
  }
  /// Same affine transform as the raster operation, in bottom-left PDF points.
  func pageTransform(size: CGSize, width: Int, height: Int) -> CGAffineTransform {
    let c = pixelCrop(width: width, height: height)
    let x = c.minX * size.width / CGFloat(width)
    let y = (CGFloat(height) - c.maxY) * size.height / CGFloat(height)
    return CGAffineTransform(translationX: -x, y: -y)
      .translatedBy(x: size.width / 2, y: size.height / 2)
      .rotated(by: -angle * .pi / 180)
      .translatedBy(x: -size.width / 2, y: -size.height / 2)
  }
  func apply(_ src: CGImage) throws -> CGImage {
    if isIdentity { return src }
    let w = src.width
    let h = src.height
    var rotated = src
    if bendLeft != 0 || bendRight != 0 {
      guard
        let input = CGContext(
          data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
          space: Restorer.colorSpace, bitmapInfo: Restorer.bitmap),
        let output = CGContext(
          data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
          space: Restorer.colorSpace, bitmapInfo: Restorer.bitmap),
        let a = input.data?.assumingMemoryBound(to: UInt8.self),
        let b = output.data?.assumingMemoryBound(to: UInt8.self)
      else { throw RestoreError.render }
      input.draw(src, in: CGRect(x: 0, y: 0, width: w, height: h))
      for x in 0..<w {
        let shift = dewarpShift(x: Double(x) / Double(max(1, w - 1))) * Double(h)
        for y in 0..<h {
          let sy = Double(y) - shift
          let i = (y * w + x) * 4
          if sy < 0 || sy > Double(h - 1) {
            b[i] = 255
            b[i + 1] = 255
            b[i + 2] = 255
            continue
          }
          let low = Int(sy)
          let high = min(h - 1, low + 1)
          let t = sy - Double(low)
          let j = (low * w + x) * 4
          let k = (high * w + x) * 4
          for c in 0..<3 {
            b[i + c] = UInt8((Double(a[j + c]) * (1 - t) + Double(a[k + c]) * t).rounded())
          }
        }
      }
      guard let warped = output.makeImage() else { throw RestoreError.render }
      rotated = warped
    }
    if angle != 0 {
      guard
        let ctx = CGContext(
          data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
          space: Restorer.colorSpace, bitmapInfo: Restorer.bitmap)
      else { throw RestoreError.render }
      ctx.setFillColor(CGColor.white)
      ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
      ctx.interpolationQuality = .high
      ctx.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
      ctx.rotate(by: -angle * .pi / 180)
      ctx.draw(
        rotated,
        in: CGRect(x: -CGFloat(w) / 2, y: -CGFloat(h) / 2, width: CGFloat(w), height: CGFloat(h)))
      guard let img = ctx.makeImage() else { throw RestoreError.render }
      rotated = img
    }
    return try cropImage(rotated)
  }
}

extension Restorer {
  static func scanLuma(_ image: CGImage, maxSize: Int) -> (Int, Int, [UInt8])? {
    let scale = min(1, Double(maxSize) / Double(max(image.width, image.height)))
    let w = max(1, Int(Double(image.width) * scale))
    let h = max(1, Int(Double(image.height) * scale))
    guard
      let ctx = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: colorSpace,
        bitmapInfo: bitmap),
      let p = ctx.data?.assumingMemoryBound(to: UInt8.self)
    else { return nil }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    var l = [UInt8](repeating: 0, count: w * h)
    for i in 0..<w * h {
      let k = i * 4
      l[i] = UInt8((54 * Int(p[k]) + 183 * Int(p[k + 1]) + 19 * Int(p[k + 2])) / 256)
    }
    return (w, h, l)
  }

  /// Text-line projection score. A confident peak is required; graphics,
  /// blank sheets and scans without horizontal marks return no suggestion.
  static func suggestedDeskew(_ image: CGImage) -> Double? {
    guard let (w, h, p) = scanLuma(image, maxSize: 480), min(w, h) > 80 else { return nil }
    let sorted = p.sorted()
    let white = Int(sorted[Int(Double(sorted.count - 1) * 0.8)])
    let threshold = max(40, white - 58)
    var points = [(Double, Double)]()
    for y in h / 12..<h - h / 12 {
      for x in w / 12..<w - w / 12 {
        let k = y * w + x
        if Int(p[k]) < threshold && Int(p[k - w]) >= threshold {
          points.append((Double(x) - Double(w) / 2, Double(y)))
        }
      }
    }
    guard points.count >= 120, points.count < w * h / 8 else { return nil }
    let pad = w / 8 + 4
    func score(_ angle: Double) -> Double {
      let slope = tan(angle * .pi / 180)
      let size = h + 2 * pad
      var bins = [Double](repeating: 0, count: size)
      for (x, y) in points {
        let pos = y + x * slope + Double(pad)
        let i = Int(pos)
        if i >= 0 && i + 1 < size {
          let f = pos - Double(i)
          bins[i] += 1 - f
          bins[i + 1] += f
        }
      }
      return bins.reduce(0) { $0 + $1 * $1 }
    }
    let base = score(0)
    var best = 0.0
    var bestScore = base
    for i in -20...20 {
      let a = Double(i) / 4
      let s = score(a)
      if s > bestScore {
        best = a
        bestScore = s
      }
    }
    guard abs(best) < 5, bestScore > base * 1.07 else { return nil }
    return abs(best) < 0.25 ? 0 : best
  }

  /// Detect only thin, contiguous near-black scanner rims. Never trim
  /// whitespace or infer a content crop from photographs or illustrations.
  static func suggestedCrop(_ image: CGImage) -> ScanGeometry? {
    guard let (w, h, p) = scanLuma(image, maxSize: 480), min(w, h) > 80 else { return nil }
    let center = (h / 4..<h * 3 / 4).flatMap { y in (w / 4..<w * 3 / 4).map { Int(p[y * w + $0]) } }
    guard center.filter({ $0 > 155 }).count > center.count / 2 else { return nil }
    func border(vertical: Bool, low: Bool) -> Double {
      let dim = vertical ? w : h
      let cross = vertical ? h : w
      let limit = Int(Double(dim) * 0.13)
      var n = 0
      for a in 0..<limit {
        let pos = low ? a : dim - 1 - a
        var dark = 0
        var total = 0
        for b in cross / 8..<cross - cross / 8 {
          let i = vertical ? b * w + pos : pos * w + b
          if p[i] < 70 { dark += 1 }
          total += 1
        }
        if Double(dark) / Double(max(1, total)) < 0.92 { break }
        n += 1
      }
      guard n >= 2, n < limit else { return 0 }
      return Double(n) / Double(dim)
    }
    let g = ScanGeometry(
      left: border(vertical: true, low: true), right: border(vertical: true, low: false),
      top: border(vertical: false, low: true), bottom: border(vertical: false, low: false))
    return g.isIdentity ? nil : g
  }
}
