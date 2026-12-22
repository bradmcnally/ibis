import CoreGraphics

/// Space occupied by floating chrome, measured in view points from each edge.
struct CanvasInsets: Equatable {
  var top: CGFloat = 0
  var left: CGFloat = 0
  var bottom: CGFloat = 0
  var right: CGFloat = 0
}

/// A single document coordinate space across the entire window. The panels
/// cover part of the viewport, but are never part of the rendered PDF.
struct CanvasLayout: Equatable {
  let viewport: CGSize
  let insets: CanvasInsets
  let imageSize: CGSize

  var documentSize: CGSize {
    CGSize(
      width: max(viewport.width, imageSize.width + insets.left + insets.right + 40),
      height: max(viewport.height, imageSize.height + insets.top + insets.bottom + 40))
  }

  static func fittedHeight(viewport: CGSize, insets: CanvasInsets, ratio: CGFloat, gutter: CGFloat)
    -> CGFloat
  {
    min(
      max(20, viewport.height - insets.top - insets.bottom - 40),
      max(20, viewport.width - insets.left - insets.right - 40 - gutter) / max(0.01, ratio))
  }

  func imageRect(flipped: Bool) -> CGRect {
    let size = documentSize
    let x = insets.left + (size.width - insets.left - insets.right - imageSize.width) / 2
    let y =
      (flipped ? insets.top : insets.bottom)
      + (size.height - insets.top - insets.bottom - imageSize.height) / 2
    return CGRect(origin: CGPoint(x: x, y: y), size: imageSize)
  }

  func unobscuredRect(in bounds: CGRect, flipped: Bool) -> CGRect {
    CGRect(
      x: bounds.minX + insets.left, y: bounds.minY + (flipped ? insets.top : insets.bottom),
      width: max(0, bounds.width - insets.left - insets.right),
      height: max(0, bounds.height - insets.top - insets.bottom))
  }

  func relativePoint(_ point: CGPoint, flipped: Bool) -> CGPoint {
    let rect = imageRect(flipped: flipped)
    return CGPoint(
      x: (point.x - rect.minX) / max(1, rect.width),
      y: (point.y - rect.minY) / max(1, rect.height))
  }

  func documentPoint(_ relative: CGPoint, flipped: Bool) -> CGPoint {
    let rect = imageRect(flipped: flipped)
    return CGPoint(x: rect.minX + relative.x * rect.width, y: rect.minY + relative.y * rect.height)
  }
}

/// A crop guide is positioned relative to the retained page, not the full scan.
/// The retained page determines fit, zoom, centering and the spread gutter.
struct CropPreviewPlacement {
  let sourceSize: CGSize
  let crop: CGRect  // normalized, top-left coordinates

  var retainedRatio: CGFloat {
    max(0.01, sourceSize.width * crop.width / max(0.01, sourceSize.height * crop.height))
  }

  func fullFrame(in retained: CGRect) -> CGRect {
    let width = retained.width / max(0.001, crop.width)
    let height = retained.height / max(0.001, crop.height)
    return CGRect(
      x: retained.minX - crop.minX * width,
      y: retained.minY - crop.minY * height,
      width: width, height: height)
  }

  /// In spreads, dimmed overflow may extend outward, but never over the
  /// neighboring retained page. Clip it to the midpoint of the gutter.
  func visibleGuideFrame(in retained: CGRect, clipLeading: Bool, clipTrailing: Bool, gap: CGFloat)
    -> CGRect
  {
    let full = fullFrame(in: retained)
    let left = clipLeading ? max(full.minX, retained.minX - gap / 2) : full.minX
    let right = clipTrailing ? min(full.maxX, retained.maxX + gap / 2) : full.maxX
    return CGRect(x: left, y: full.minY, width: max(0, right - left), height: full.height)
  }

  static func normalized(pixelCrop: CGRect, sourceSize: CGSize) -> CGRect {
    CGRect(
      x: pixelCrop.minX / max(1, sourceSize.width), y: pixelCrop.minY / max(1, sourceSize.height),
      width: pixelCrop.width / max(1, sourceSize.width),
      height: pixelCrop.height / max(1, sourceSize.height))
  }
}
