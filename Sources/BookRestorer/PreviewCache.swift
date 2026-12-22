import CoreGraphics
import Foundation

/// A bounded LRU of finished previews, separate from the observable canvas.
/// Cache entries are keyed by page, with their exact adjustment snapshot.
struct PreviewCache {
  private var values: [Int: PagePreview] = [:]
  private var recency: [Int] = []
  private var bytes = 0
  var byteLimit = 192 * 1024 * 1024
  var countLimit = 16
  var count: Int { values.count }
  var estimatedBytes: Int { bytes }

  func peek(_ index: Int) -> PagePreview? { values[index] }
  mutating func access(_ index: Int) -> PagePreview? {
    guard let value = values[index] else { return nil }
    recency.removeAll { $0 == index }
    recency.append(index)
    return value
  }
  mutating func insert(_ value: PagePreview, at index: Int, keeping pinned: Set<Int>) {
    if let old = values[index] { bytes -= old.estimatedBytes }
    values[index] = value
    bytes += value.estimatedBytes
    recency.removeAll { $0 == index }
    recency.append(index)
    while bytes > byteLimit || values.count > countLimit {
      guard let victim = recency.first(where: { !pinned.contains($0) }) else { break }
      recency.removeAll { $0 == victim }
      if let old = values.removeValue(forKey: victim) { bytes -= old.estimatedBytes }
    }
  }
  mutating func removeAll() {
    values.removeAll()
    recency.removeAll()
    bytes = 0
  }
}

extension PagePreview {
  /// Multiple fields often refer to exactly the same CGImage. Count each
  /// unique image only once; cropped images are conservatively counted too.
  var estimatedBytes: Int {
    let images =
      [
        original, rawRestored, preRotationOriginal, preRotationRestored, alignedOriginal,
        uncroppedOriginal, uncroppedRestored, restored.image,
      ] + (restored.mask.map { [$0] } ?? [])
    var seen = Set<ObjectIdentifier>()
    return images.reduce(0) { total, image in
      seen.insert(ObjectIdentifier(image)).inserted
        ? total + image.bytesPerRow * image.height : total
    }
  }

  /// The live compositor only rotates an image with matching restoration
  /// and bend settings. Crop and angle are handled by the canvas itself.
  func canLiveRotate(to target: Adjustments) -> Bool {
    var prior = settings
    prior.geometry = target.geometry
    return prior == target && settings.geometry.bendLeft == target.geometry.bendLeft
      && settings.geometry.bendRight == target.geometry.bendRight
  }

  static func render(
    url: URL, index: Int, settings: Adjustments, cached: PagePreview?,
    document: CGPDFDocument? = nil
  ) throws -> PagePreview {
    try Task.checkCancellation()
    let original =
      try cached?.original
      ?? {
        guard let pdf = document ?? CGPDFDocument(url as CFURL) else { throw RestoreError.page }
        return try Restorer.render(pdf, index: index, maxDimension: 1500).image
      }()
    let alignment = settings.geometry.withoutCrop

    // Reuse tonal restoration (including regions and automatic masks)
    // whenever only geometry changes. Never reprocess texture, paper or
    // photographs just because the page is rotated, bent, or cropped.
    var sameRestoration = false
    if let cached {
      var prior = cached.settings
      prior.geometry = settings.geometry
      sameRestoration = prior == settings
      if sameRestoration && cached.settings.geometry.withoutCrop == alignment {
        return try assemble(
          original: original, rawRestored: cached.rawRestored,
          preOriginal: cached.preRotationOriginal, preRestored: cached.preRotationRestored,
          fullOriginal: cached.uncroppedOriginal, fullRestored: cached.uncroppedRestored,
          mask: cached.restored.mask, settings: settings)
      }
    }
    let raw: RestorationPreview
    if sameRestoration, let cached {
      raw = RestorationPreview(image: cached.rawRestored, mask: cached.restored.mask)
    } else {
      raw = try Restorer.process(original, settings, showMask: true)
    }
    try Task.checkCancellation()

    // Apply bend separately, then cache the images before rotation. This
    // matches ScanGeometry.apply's operation order and lets both live
    // rotation and the final raster reuse the exact same source pixels.
    var bend = alignment
    bend.angle = 0
    let sameBend =
      cached.map {
        $0.settings.geometry.bendLeft == bend.bendLeft
          && $0.settings.geometry.bendRight == bend.bendRight
      } ?? false
    let preOriginal: CGImage
    let preRestored: CGImage
    if sameBend, let cached {
      preOriginal = cached.preRotationOriginal
    } else {
      preOriginal = try bend.apply(original)
    }
    if sameBend && sameRestoration, let cached {
      preRestored = cached.preRotationRestored
    } else {
      preRestored = try bend.apply(raw.image)
    }
    try Task.checkCancellation()
    let rotation = ScanGeometry(angle: alignment.angle)
    return try assemble(
      original: original, rawRestored: raw.image,
      preOriginal: preOriginal, preRestored: preRestored,
      fullOriginal: rotation.apply(preOriginal), fullRestored: rotation.apply(preRestored),
      mask: raw.mask, settings: settings)
  }

  private static func assemble(
    original: CGImage, rawRestored: CGImage, preOriginal: CGImage, preRestored: CGImage,
    fullOriginal: CGImage, fullRestored: CGImage, mask: CGImage?, settings: Adjustments
  ) throws -> PagePreview {
    try Task.checkCancellation()
    return PagePreview(
      original: original, rawRestored: rawRestored,
      preRotationOriginal: preOriginal, preRotationRestored: preRestored,
      alignedOriginal: try settings.geometry.cropImage(fullOriginal),
      uncroppedOriginal: fullOriginal, uncroppedRestored: fullRestored,
      restored: RestorationPreview(
        image: try settings.geometry.cropImage(fullRestored), mask: mask), settings: settings)
  }
}

extension PageLayout {
  /// The next spread/page is preferred for sequential review, then the
  /// previous one. Include both members of a spread without duplicates.
  func neighborIndices(containing selected: Int, count: Int) -> [Int] {
    var result: [Int] = []
    for direction in [1, -1] {
      if let next = adjacent(to: selected, count: count, direction: direction) {
        result += indices(containing: next, count: count)
      }
    }
    return result
  }
}
