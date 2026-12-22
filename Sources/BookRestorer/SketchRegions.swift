import CoreGraphics
import Foundation

extension Restorer {
  /// Find an embedded sheet of original drawing paper rather than a printed
  /// photo or the book's own substrate. Conservative: require a coherent
  /// rectangular boundary, a distinct light paper tone, and sparse marks.
  /// Returns top-left normalized rectangles, independently of preview/export resolution.
  static func sketchRegions(_ image: CGImage) -> [CGRect] {
    let scale = min(1, 320.0 / Double(max(image.width, image.height)))
    let w = max(1, Int(Double(image.width) * scale))
    let h = max(1, Int(Double(image.height) * scale))
    guard min(w, h) >= 64,
      let c = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: colorSpace,
        bitmapInfo: bitmap),
      let p = c.data?.assumingMemoryBound(to: UInt8.self)
    else { return [] }
    c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    struct Tone {
      var r: Float
      var g: Float
      var b: Float
      var l: Float { 0.2126 * r + 0.7152 * g + 0.0722 * b }
      func distance(_ other: Tone) -> Float {
        (abs(r - other.r) + abs(g - other.g) + abs(b - other.b)) / 3
      }
    }
    func pixel(_ x: Int, _ y: Int) -> Tone {
      let i = (y * w + x) * 4
      return Tone(r: Float(p[i]), g: Float(p[i + 1]), b: Float(p[i + 2]))
    }
    func median(_ samples: [Tone]) -> Tone? {
      guard !samples.isEmpty else { return nil }
      let s = samples.sorted { $0.l < $1.l }
      return s[s.count / 2]
    }
    var margins = [Tone]()
    for y in stride(from: 0, to: h, by: 3) {
      for x in stride(from: 0, to: w, by: 3) {
        let fx = Double(x) / Double(w)
        let fy = Double(y) / Double(h)
        // Avoid a scanner's black rim or a pure white padding strip.
        if fx > 0.035 && fx < 0.12 || fx > 0.88 && fx < 0.965 || fy > 0.035 && fy < 0.12
          || fy > 0.88 && fy < 0.965
        {
          let t = pixel(x, y)
          if t.l > 135 { margins.append(t) }
        }
      }
    }
    guard let page = median(margins), page.l > 155 else { return [] }
    let nx = 24
    let ny = max(12, Int(Double(h) / Double(w) * 24))
    let sx = Double(w) / Double(nx)
    let sy = Double(h) / Double(ny)
    var tones = [Tone?](repeating: nil, count: nx * ny)
    for ty in 0..<ny {
      for tx in 0..<nx {
        let x0 = Int(Double(tx) * sx)
        let x1 = Int(Double(tx + 1) * sx)
        let y0 = Int(Double(ty) * sy)
        let y1 = Int(Double(ty + 1) * sy)
        var samples = [Tone]()
        for y in y0..<y1 { for x in x0..<x1 { samples.append(pixel(x, y)) } }
        guard let t = median(samples), t.l > 145, t.distance(page) > 12, t.distance(page) < 75
        else { continue }
        let flat = Float(samples.filter { $0.distance(t) < 13 }.count) / Float(samples.count)
        if flat > 0.66 { tones[ty * nx + tx] = t }
      }
    }
    var visited = Set<Int>()
    var result = [CGRect]()
    for seed in tones.indices {
      guard let seedTone = tones[seed], !visited.contains(seed) else { continue }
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
          if !visited.contains(j), let t = tones[j], t.distance(seedTone) < 16 {
            visited.insert(j)
            stack.append(j)
          }
        }
      }
      guard cells.count >= 8 else { continue }
      let xs = cells.map { $0 % nx }
      let ys = cells.map { $0 / nx }
      let left = xs.min()!
      let right = xs.max()!
      let top = ys.min()!
      let bottom = ys.max()!
      let area = (right - left + 1) * (bottom - top + 1)
      guard right - left >= 2, bottom - top >= 2, Double(cells.count) / Double(area) > 0.58,
        Double(area) / Double(nx * ny) >= 0.035, area < nx * ny * 3 / 4
      else { continue }
      guard let sheet = median(cells.compactMap { tones[$0] }) else { continue }
      let rough = CGRect(
        x: Double(left) * sx, y: Double(top) * sy, width: Double(right - left + 1) * sx,
        height: Double(bottom - top + 1) * sy)
      // For every side require a real, abrupt transition from the original
      // paper tone to book paper. Reject smooth photo backgrounds and shadows.
      func edge(vertical: Bool, low: Bool) -> Int? {
        let estimate = Int(
          vertical ? (low ? rough.minX : rough.maxX) : (low ? rough.minY : rough.maxY))
        let dim = vertical ? w : h
        let cross = vertical ? h : w
        let lo = Int(vertical ? rough.minY : rough.minX)
        let hi = Int(vertical ? rough.maxY : rough.maxX)
        let inset = max(2, (hi - lo) / 8)
        guard hi - lo > 12 else { return nil }
        let reach = max(4, Int((vertical ? sx : sy) * 1.8))
        let start = max(3, estimate - reach)
        let end = min(dim - 4, estimate + reach)
        guard start <= end else { return nil }
        var best: Int?
        var bestScore: Float = 0
        let sign = low ? 1 : -1
        for a in start...end {
          var count = 0
          var good = 0
          var strength: Float = 0
          for b in stride(from: max(0, lo + inset), to: min(cross, hi - inset), by: 2) {
            let inside = vertical ? pixel(a + sign * 2, b) : pixel(b, a + sign * 2)
            let outside = vertical ? pixel(a - sign * 2, b) : pixel(b, a - sign * 2)
            count += 1
            if inside.distance(sheet) < 15 && outside.distance(page) < 16
              && inside.distance(outside) > 11
            {
              good += 1
              strength += inside.distance(outside)
            }
          }
          guard count > 0, Float(good) / Float(count) > 0.62 else { continue }
          let score = strength / Float(count)
          if score > bestScore {
            best = a
            bestScore = score
          }
        }
        return best
      }
      guard let x0 = edge(vertical: true, low: true), let x1 = edge(vertical: true, low: false),
        let y0 = edge(vertical: false, low: true), let y1 = edge(vertical: false, low: false),
        x1 - x0 > 15, y1 - y0 > 15
      else { continue }
      var flat = 0
      var marks = 0
      var count = 0
      var markedBands = Set<Int>()
      for y in y0 + 2..<y1 - 2 {
        for x in x0 + 2..<x1 - 2 {
          let t = pixel(x, y)
          count += 1
          if t.distance(sheet) < 15 {
            flat += 1
          } else if t.l < sheet.l - 19 || t.distance(sheet) > 30 {
            marks += 1
            markedBands.insert((y - y0) * 4 / max(1, y1 - y0))
          }
        }
      }
      let paperRatio = Double(flat) / Double(max(1, count))
      let markRatio = Double(marks) / Double(max(1, count))
      guard paperRatio > 0.62, markRatio >= 0.009, markRatio < 0.30, markedBands.count >= 2 else {
        continue
      }
      let rect = CGRect(
        x: Double(x0) / Double(w), y: Double(y0) / Double(h), width: Double(x1 - x0) / Double(w),
        height: Double(y1 - y0) / Double(h))
      if !result.contains(where: { $0.intersects(rect) }) { result.append(rect) }
    }
    return result
  }
}
