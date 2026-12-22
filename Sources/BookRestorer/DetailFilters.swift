import Foundation

extension Restorer {
  /// A small anti-halftone low-pass. Opposite sample pairs distinguish a
  /// recurring dot pattern from a directional image edge; strong edges are
  /// left alone. Intentionally opt-in because real fine details can overlap
  /// the same frequencies as printed screen dots.
  static func descreenPixel(
    x: Int, y: Int, w: Int, h: Int, radius: Int, rgb: [UInt8], luma: [UInt8]
  ) -> (Float, Float, Float, Float) {
    let k = y * w + x
    let i = k * 4
    let d = max(1, radius)
    guard x >= d, y >= d, x + d < w, y + d < h else {
      return (Float(rgb[i]), Float(rgb[i + 1]), Float(rgb[i + 2]), 0)
    }
    let pairs = [
      (k - d, k + d), (k - d * w, k + d * w), (k - d * w - d, k + d * w + d),
      (k - d * w + d, k + d * w - d),
    ]
    var red = Float(rgb[i]) * 4
    var green = Float(rgb[i + 1]) * 4
    var blue = Float(rgb[i + 2]) * 4
    var weight: Float = 4
    var edge: Float = 0
    var variation: Float = 0
    for (a, b) in pairs {
      let aa = Float(luma[a])
      let bb = Float(luma[b])
      edge = max(edge, abs(aa - bb))
      variation = max(variation, abs(Float(luma[k]) - (aa + bb) * 0.5))
      let q: Float = 1
      red += Float(Int(rgb[a * 4]) + Int(rgb[b * 4])) * q
      green += Float(Int(rgb[a * 4 + 1]) + Int(rgb[b * 4 + 1])) * q
      blue += Float(Int(rgb[a * 4 + 2]) + Int(rgb[b * 4 + 2])) * q
      weight += 2 * q
    }
    let gate = (1 - smooth(18, 70, edge)) * smooth(2, 12, variation)
    return (red / weight, green / weight, blue / weight, gate)
  }
  /// Only remove tiny dark islands surrounded by locally bright paper.
  /// A wider ring rejects connected strokes and closely spaced text.
  static func isolatedSpeck(
    x: Int, y: Int, w: Int, h: Int, radius: Int, luma: [UInt8], paper: Float
  ) -> Bool {
    let d = max(2, radius + 1)
    guard x >= d, y >= d, x + d < w, y + d < h else { return false }
    let threshold = paper - 23
    for dy in -d...d {
      for dx in -d...d where abs(dx) == d || abs(dy) == d {
        if Float(luma[(y + dy) * w + x + dx]) < threshold { return false }
      }
    }
    var dark = 0
    for dy in -d + 1..<d {
      for dx in -d + 1..<d {
        if Float(luma[(y + dy) * w + x + dx]) < paper - 35 { dark += 1 }
      }
    }
    return dark <= max(1, radius * radius)
  }
}
