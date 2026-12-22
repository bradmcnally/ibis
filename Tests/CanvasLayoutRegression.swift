import CoreGraphics

@main struct CanvasLayoutRegression {
  static func main() {
    let viewport = CGSize(width: 1280, height: 840)
    let insets = CanvasInsets(top: 50, left: 190, bottom: 34, right: 340)
    let ratio = 0.8
    let fit = CanvasLayout.fittedHeight(viewport: viewport, insets: insets, ratio: ratio, gutter: 0)
    let layout = CanvasLayout(
      viewport: viewport, insets: insets, imageSize: CGSize(width: fit * ratio, height: fit))
    precondition(layout.documentSize == viewport)
    let visible = layout.unobscuredRect(in: CGRect(origin: .zero, size: viewport), flipped: true)
    let frame = layout.imageRect(flipped: true)
    precondition(visible.insetBy(dx: 19, dy: 19).contains(frame))
    precondition(abs(frame.midX - visible.midX) < 0.001 && abs(frame.midY - visible.midY) < 0.001)
    let zoom = CanvasLayout(
      viewport: viewport, insets: insets,
      imageSize: CGSize(width: frame.width * 4, height: frame.height * 4))
    // At zoom, a single image is larger than the physical window and
    // can continue beneath both panels, with room to pan to each edge.
    precondition(
      zoom.documentSize.width > viewport.width && zoom.documentSize.height > viewport.height)
    let relative = CGPoint(x: 0.73, y: 0.21)
    for flipped in [true, false] {
      let point = zoom.documentPoint(relative, flipped: flipped)
      let roundTrip = zoom.relativePoint(point, flipped: flipped)
      precondition(abs(roundTrip.x - relative.x) < 0.0001 && abs(roundTrip.y - relative.y) < 0.0001)
    }
    let rightmost = zoom.documentSize.width - viewport.width
    let visibleRight = zoom.unobscuredRect(
      in: CGRect(x: rightmost, y: 0, width: viewport.width, height: viewport.height), flipped: true)
    precondition(abs(visibleRight.maxX - zoom.imageRect(flipped: true).maxX - 20) < 0.001)
    // A crop guide is a full-size scan translated behind the retained
    // rectangle. The fit must be identical with the guide enabled or hidden.
    let scan = CGSize(width: 1000, height: 1500)
    let crop = CropPreviewPlacement.normalized(
      pixelCrop: CGRect(x: 200, y: 150, width: 700, height: 1050), sourceSize: scan)
    let placement = CropPreviewPlacement(sourceSize: scan, crop: crop)
    let cropFit = CanvasLayout.fittedHeight(
      viewport: viewport, insets: insets, ratio: placement.retainedRatio, gutter: 0)
    let retained = CGRect(x: 0, y: 0, width: cropFit * placement.retainedRatio, height: cropFit)
    let full = placement.fullFrame(in: retained)
    precondition(full.width > retained.width && full.height > retained.height)
    precondition(
      full.minX < 0 && full.minY < 0 && full.maxX > retained.maxX && full.maxY > retained.maxY)
    precondition(abs(full.minX + crop.minX * full.width - retained.minX) < 0.0001)
    precondition(abs(full.minY + crop.minY * full.height - retained.minY) < 0.0001)
    precondition(
      abs(crop.width * full.width - retained.width) < 0.0001
        && abs(crop.height * full.height - retained.height) < 0.0001)
    let trimmed = CropPreviewPlacement(
      sourceSize: CGSize(width: 700, height: 1050), crop: CGRect(x: 0, y: 0, width: 1, height: 1))
    precondition(abs(placement.retainedRatio - trimmed.retainedRatio) < 0.0001)
    let cropLayout = CanvasLayout(viewport: viewport, insets: insets, imageSize: retained.size)
    let fitFrame = cropLayout.imageRect(flipped: true)
    precondition(
      abs(fitFrame.midX - visible.midX) < 0.0001 && abs(fitFrame.midY - visible.midY) < 0.0001)
    let left = placement.visibleGuideFrame(
      in: retained, clipLeading: false, clipTrailing: true, gap: 4)
    let right = placement.visibleGuideFrame(
      in: retained, clipLeading: true, clipTrailing: false, gap: 4)
    precondition(left.maxX <= retained.maxX + 2 && right.minX >= retained.minX - 2)
    precondition(left.minX == full.minX && right.maxX == full.maxX)
    precondition(left.contains(retained) && right.contains(retained))
    print(
      "Crop layout: retained page fit, translated full scan, centered crop, guide/trim parity and spread gutter verified."
    )
    print(
      "Canvas layout: fit, asymmetric panel insets, actual underlap, edge accessibility and zoom anchors verified."
    )
  }
}
