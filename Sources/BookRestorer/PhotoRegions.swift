import CoreGraphics
import Foundation

extension Restorer {
  /// Refine a coarse dense-content component using straight, coherent scan
  /// boundaries. A light photographic background can be connected to dark
  /// photographic content even if it is indistinguishable by tile density.
  static func refinePhotoRegion(
    _ rough: CGRect, width w: Int, height h: Int,
    pixels: UnsafePointer<UInt8>, reference: Tile
  ) -> CGRect? {
    let strideSize = max(1, max(w, h) / 1000)
    let band = max(2, max(w, h) / 600)
    let referenceLum = reference.lum
    func color(_ x: Int, _ y: Int) -> (Float, Float, Float) {
      let i = (max(0, min(h - 1, y)) * w + max(0, min(w - 1, x))) * 4
      return (Float(pixels[i]), Float(pixels[i + 1]), Float(pixels[i + 2]))
    }
    func edge(
      vertical: Bool, side: Int, roughEdge: CGFloat,
      spanMin: CGFloat, spanMax: CGFloat, pale: Bool = false
    ) -> (CGFloat, Float)? {
      let dim = vertical ? w : h
      let cross = vertical ? h : w
      let approximate = Int(roughEdge)
      let span = vertical ? rough.width : rough.height
      let reach = Int(
        min(Double(dim) * (vertical ? 0.11 : 0.36), Double(span) * (vertical ? 0.40 : 0.65)))
      let inward = max(8, dim / 18)
      let start = max(band * 2, approximate + (side < 0 ? -reach : -inward))
      let end = min(dim - band * 2 - 1, approximate + (side < 0 ? inward : reach))
      if approximate < band * 2 || approximate > dim - band * 2 - 1 {
        return (approximate < dim / 2 ? 0 : CGFloat(dim), 18)
      }
      guard end > start else { return nil }
      let lo = max(0, Int(spanMin + 0.13 * (spanMax - spanMin)))
      let hi = min(cross - 1, Int(spanMax - 0.13 * (spanMax - spanMin)))
      guard hi - lo > 16 else { return nil }
      let sampleStep = max(1, (hi - lo) / 48)
      var scored: [(Int, Float, Float)] = []
      for p in stride(from: start, through: end, by: strideSize) {
        var score: Float = 0
        var coherent: Float = 0
        var count: Float = 0
        var paperOutside: Float = 0
        for q in stride(from: lo, through: hi, by: sampleStep) {
          let outside = vertical ? color(p + side * band, q) : color(q, p + side * band)
          let inside = vertical ? color(p - side * band, q) : color(q, p - side * band)
          let outsideL = 0.2126 * outside.0 + 0.7152 * outside.1 + 0.0722 * outside.2
          let outsideChroma =
            abs((outside.0 - outside.1) - (reference.r - reference.g))
            + abs((outside.2 - outside.1) - (reference.b - reference.g))
          let dist = abs(outsideL - referenceLum) + outsideChroma * 0.45
          let difference =
            (abs(outside.0 - inside.0) + abs(outside.1 - inside.1) + abs(outside.2 - inside.2)) / 3
          if dist < 24 {
            paperOutside += 1
            score += min(difference, 35)
            if difference > (pale ? 3.0 : 5.5) { coherent += 1 }
          }
          count += 1
        }
        let confidence = coherent / max(count, 1)
        let value = score / max(count, 1)
        if paperOutside / count > 0.72 && confidence > (pale ? 0.49 : 0.53)
          && value > (pale ? 3.4 : 5.8)
        {
          scored.append((p, value, confidence))
        }
      }
      guard !scored.isEmpty else { return nil }
      // Prefer an outward coherent boundary rather than a high-contrast
      // object silhouette inside the photograph.
      let viable = scored.filter { $0.2 > 0.56 }
      let chosen: (Int, Float, Float)?
      if pale {
        chosen = viable.min(by: { side < 0 ? $0.0 < $1.0 : $0.0 > $1.0 })
      } else {
        chosen = viable.max(by: { a, b in
          let sa = a.1 / (1 + Float(abs(a.0 - approximate)) / Float(max(12, dim / 12)))
          let sb = b.1 / (1 + Float(abs(b.0 - approximate)) / Float(max(12, dim / 12)))
          return sa < sb
        })
      }
      guard let selected = chosen else { return nil }
      // Resolve the actual edge within the small detection band.
      let local =
        scored.filter { abs($0.0 - selected.0) <= band * 3 }.max(by: { $0.1 < $1.1 }) ?? selected
      return (CGFloat(local.0), local.1)
    }
    var leftCandidate = edge(
      vertical: true, side: -1, roughEdge: rough.minX, spanMin: rough.minY, spanMax: rough.maxY)
    var rightCandidate = edge(
      vertical: true, side: 1, roughEdge: rough.maxX, spanMin: rough.minY, spanMax: rough.maxY)
    guard leftCandidate != nil || rightCandidate != nil else { return nil }
    let initialLeft = leftCandidate?.0 ?? rough.minX
    let initialRight = rightCandidate?.0 ?? rough.maxX
    guard initialRight - initialLeft > rough.width * 0.55 else { return nil }
    let missingSide = leftCandidate == nil || rightCandidate == nil
    let topCandidate = edge(
      vertical: false, side: -1, roughEdge: rough.minY, spanMin: initialLeft, spanMax: initialRight,
      pale: missingSide)
    let bottomCandidate = edge(
      vertical: false, side: 1, roughEdge: rough.maxY, spanMin: initialLeft, spanMax: initialRight)
    guard let top = topCandidate, let bottom = bottomCandidate,
      bottom.0 - top.0 > rough.height * 0.55
    else { return nil }
    // Sometimes a pale photograph has only a clear edge above its dark subject.
    // Re-evaluate the missing side across that lighter portion of the image.
    let lightSpanEnd = top.0 + (bottom.0 - top.0) * 0.40
    if leftCandidate == nil {
      leftCandidate = edge(
        vertical: true, side: -1, roughEdge: rough.minX, spanMin: top.0, spanMax: lightSpanEnd,
        pale: true)
    }
    if rightCandidate == nil {
      rightCandidate = edge(
        vertical: true, side: 1, roughEdge: rough.maxX, spanMin: top.0, spanMax: lightSpanEnd,
        pale: true)
    }
    guard let left = leftCandidate, let right = rightCandidate else { return nil }
    let result = CGRect(x: left.0, y: top.0, width: right.0 - left.0, height: bottom.0 - top.0)
    guard result.width < rough.width * 1.40, result.height < rough.height * 1.70 else { return nil }
    // Reject a tiny intersection or a rectangle that swallowed the full page.
    let overlap = result.intersection(rough)
    guard !overlap.isNull, overlap.width * overlap.height > rough.width * rough.height * 0.65,
      result.width * result.height < CGFloat(w * h) * 0.92
    else { return nil }
    return result
  }
  /// Locate short horizontal strips of exposed paper inside a photo column.
  /// A large pale photographic background is intentionally not classified as a gutter.
  static func photoPaperGaps(
    _ rect: CGRect, width w: Int, height h: Int,
    pixels: UnsafePointer<UInt8>, reference: Tile
  ) -> [CGRect] {
    let xmin = max(0, Int(rect.minX))
    let xmax = min(w - 1, Int(rect.maxX))
    let ymin = max(0, Int(rect.minY))
    let ymax = min(h - 1, Int(rect.maxY))
    let step = max(1, (xmax - xmin) / 64)
    let maxGap = max(3, Int(rect.height * 0.065))
    var gaps = [CGRect]()
    var start: Int?
    func close(_ end: Int) {
      guard let first = start else { return }
      let length = end - first
      if length >= 2 && length <= maxGap {
        // A real gutter is separated from photographs by abrupt edges.
        // A gradual brightness change within a photo must never become a white stripe.
        func edgeStrength(_ a: Int, _ b: Int) -> Float {
          let ya = max(ymin, min(ymax, a))
          let yb = max(ymin, min(ymax, b))
          var sum: Float = 0
          var count: Float = 0
          for x in stride(from: xmin, through: xmax, by: step) {
            let ia = (ya * w + x) * 4
            let ib = (yb * w + x) * 4
            let d =
              Float(
                abs(Int(pixels[ia]) - Int(pixels[ib]))
                  + abs(Int(pixels[ia + 1]) - Int(pixels[ib + 1]))
                  + abs(Int(pixels[ia + 2]) - Int(pixels[ib + 2]))) / 3
            sum += min(36, d)
            count += 1
          }
          return sum / max(1, count)
        }
        let center = (first + end - 1) / 2
        let band = max(3, max(w, h) / 350)
        let upper = first - ymin < band || edgeStrength(center, first - band) > 9
        let lower = ymax - end < band || edgeStrength(center, end + band) > 9
        if upper && lower {
          gaps.append(
            CGRect(
              x: xmin, y: max(ymin, first - 2), width: xmax - xmin,
              height: min(ymax, end + 2) - max(ymin, first - 2)))
        }
      }
      start = nil
    }
    for y in ymin...ymax {
      var matches = 0
      var count = 0
      for x in stride(from: xmin + min(4, max(0, xmax - xmin) / 4), through: xmax, by: step) {
        let i = (y * w + x) * 4
        let r = Float(pixels[i])
        let g = Float(pixels[i + 1])
        let b = Float(pixels[i + 2])
        let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let chroma =
          abs((r - g) - (reference.r - reference.g)) + abs((b - g) - (reference.b - reference.g))
        if abs(l - reference.lum) < 19 && chroma < 15 { matches += 1 }
        count += 1
      }
      if Float(matches) / Float(max(1, count)) > 0.72 {
        if start == nil { start = y }
      } else {
        close(y)
      }
    }
    close(ymax + 1)
    return gaps
  }
}
