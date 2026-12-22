import AppKit
import Foundation

@main struct PreviewCacheRegression {
  @MainActor static func waitUntil(
    _ description: String, seconds: Double = 20, _ predicate: () -> Bool
  ) async throws {
    let start = Date()
    while !predicate() {
      guard Date().timeIntervalSince(start) < seconds else {
        fatalError("Timed out: " + description)
      }
      try await Task.sleep(for: .milliseconds(10))
    }
  }

  @MainActor static func main() async throws {
    let ctx = CGContext(
      data: nil, width: 100, height: 140, bitsPerComponent: 8, bytesPerRow: 400,
      space: Restorer.colorSpace, bitmapInfo: Restorer.bitmap)!
    ctx.setFillColor(CGColor.white)
    ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 140))
    ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
    ctx.fill(CGRect(x: 6, y: 20, width: 57, height: 12))
    let source = ctx.makeImage()!
    let settings = Adjustments.standard
    let preview = PagePreview(
      original: source, rawRestored: source, preRotationOriginal: source,
      preRotationRestored: source, alignedOriginal: source, uncroppedOriginal: source,
      uncroppedRestored: source,
      restored: RestorationPreview(image: source, mask: nil), settings: settings)
    precondition(preview.estimatedBytes == source.bytesPerRow * source.height)
    var cache = PreviewCache()
    cache.countLimit = 3
    cache.byteLimit = preview.estimatedBytes * 3
    cache.insert(preview, at: 0, keeping: [0])
    cache.insert(preview, at: 1, keeping: [0])
    cache.insert(preview, at: 2, keeping: [0])
    _ = cache.access(1)
    cache.insert(preview, at: 3, keeping: [0])
    precondition(
      cache.peek(2) == nil && cache.peek(0) != nil && cache.peek(1) != nil && cache.peek(3) != nil)
    precondition(cache.count == 3 && cache.estimatedBytes <= cache.byteLimit)
    cache.removeAll()
    precondition(cache.count == 0 && cache.estimatedBytes == 0)
    precondition(PageLayout.spreads.neighborIndices(containing: 2, count: 7) == [4, 5, 0, 1])
    precondition(PageLayout.cover.neighborIndices(containing: 0, count: 7) == [1, 2])
    var crop = settings
    crop.geometry.left = 0.15
    crop.geometry.top = 0.1
    let cropped = try PagePreview.render(
      url: URL(fileURLWithPath: "/unused.pdf"), index: 0, settings: crop, cached: preview)
    precondition(
      cropped.uncroppedRestored === source && cropped.restored.image.width == 85
        && cropped.restored.image.height == 126)
    var rotate = settings
    rotate.geometry.angle = 3
    precondition(preview.canLiveRotate(to: rotate))
    let rotated = try PagePreview.render(
      url: URL(fileURLWithPath: "/unused.pdf"), index: 0, settings: rotate, cached: preview)
    precondition(
      rotated.rawRestored === preview.rawRestored
        && rotated.preRotationRestored === preview.preRotationRestored)
    precondition(
      rotated.uncroppedRestored !== preview.uncroppedRestored && rotated.settings == rotate)
    var bent = rotate
    bent.geometry.bendLeft = 0.02
    precondition(!rotated.canLiveRotate(to: bent))
    let warped = try PagePreview.render(
      url: URL(fileURLWithPath: "/unused.pdf"), index: 0, settings: bent, cached: rotated)
    precondition(
      warped.rawRestored === preview.rawRestored
        && warped.preRotationRestored !== preview.preRotationRestored)
    var nextAngle = bent
    nextAngle.geometry.angle = -2
    precondition(warped.canLiveRotate(to: nextAngle))
    let nextRotation = try PagePreview.render(
      url: URL(fileURLWithPath: "/unused.pdf"), index: 0, settings: nextAngle, cached: warped)
    precondition(nextRotation.preRotationRestored === warped.preRotationRestored)
    let expected = try nextAngle.geometry.apply(source)
    precondition(
      nextRotation.restored.image.dataProvider?.data as Data? == expected.dataProvider?.data
        as Data?)
    var tone = rotate
    tone.paper = 0.91
    precondition(!rotated.canLiveRotate(to: tone))
    print("Geometry-only restoration reuse and pre-rotation cache verified.")
    print(
      "Preview cache: LRU, budget, pinning, spread prefetch and crop-only image reuse verified.")

    guard CommandLine.arguments.count > 1 else { return }
    let model = Studio()
    model.load(URL(fileURLWithPath: CommandLine.arguments[1]))
    try await waitUntil("first page") { !model.loading && model.previews[0] != nil }
    guard model.pages.count >= 3 else { return }
    let cachedBefore = model.previews[0]!
    let dragStart = Date()
    model.beginSlider("Straighten", path: \.geometry.angle)
    for step in 1...60 {
      model.updateSlider(\.geometry.angle, value: Double(step) / 20, name: "Straighten")
      precondition(model.previews[0]?.uncroppedRestored === cachedBefore.uncroppedRestored)
    }
    let dragTime = Date().timeIntervalSince(dragStart)
    precondition(model.straighteningPage == 0 && model.adjustment.geometry.angle == 3)
    model.finishSlider()
    precondition(model.straighteningPage == nil)
    try await waitUntil("final alignment") { model.previews[0]?.settings == model.adjustment }
    precondition(model.previews[0]?.rawRestored === cachedBefore.rawRestored)
    print(
      String(
        format: "60 live straightening model updates: %.2f ms total (excluding UI composition).",
        dragTime * 1000))
    model.undo()
    try await waitUntil("undo alignment") { model.previews[0]?.settings == model.adjustment }
    try await waitUntil("next page prefetch") { model.hasCachedPreview(1) }
    let start = Date()
    model.select(1)
    precondition(model.previews[1]?.settings == model.pages[1].current && !model.processing)
    let cachedTime = Date().timeIntervalSince(start)
    try await waitUntil("next neighbor prefetch") { model.hasCachedPreview(2) }
    model.select(0)
    precondition(model.previews[0]?.settings == model.pages[0].current && !model.processing)
    model.select(2)
    precondition(model.previews[2]?.settings == model.pages[2].current && !model.processing)
    let uncached = model.pages.count - 1
    let coldStart = Date()
    model.select(uncached)
    try await waitUntil("jump to uncached page") {
      model.previews[uncached]?.settings == model.pages[uncached].current
    }
    let coldTime = Date().timeIntervalSince(coldStart)
    model.select(1)
    let previous = model.adjustment.contrast
    model.set(\.contrast, previous == 0.5 ? 0.4 : 0.5, name: "Contrast")
    let edited = model.adjustment
    model.select(0)
    model.select(1)
    try await waitUntil("edited page re-render") {
      model.previews[1]?.settings == edited && !model.processing
    }
    precondition(model.hasCachedPreview(1))
    // A new document invalidates all previews, even if its page indices match.
    model.undo()
    precondition(!model.isDirty)
    model.load(URL(fileURLWithPath: CommandLine.arguments[1]))
    precondition(model.previews.isEmpty && !model.hasCachedPreview(1))
    try await waitUntil("new document preview") { !model.loading && model.previews[0] != nil }
    print(
      String(
        format: "Cached select: %.2f ms; uncached page restored: %.0f ms", cachedTime * 1000,
        coldTime * 1000))
  }
}
