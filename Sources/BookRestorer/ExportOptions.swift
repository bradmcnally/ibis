import CoreGraphics
import Foundation

enum ExportCompression: String, CaseIterable, Identifiable, Codable {
  case compact = "Compact JPEG"
  case balanced = "Balanced JPEG"
  case high = "High-quality JPEG"
  case lossless = "Lossless"
  var id: String { rawValue }
  var factor: CGFloat? {
    switch self {
    case .compact: return 0.72
    case .balanced: return 0.86
    case .high: return 0.96
    case .lossless: return nil
    }
  }
}
private final class ImageScanState {
  var maxPixels = 0
  let depth: Int
  init(_ depth: Int) { self.depth = depth }
}
extension Restorer {
  /// Estimate source raster size from the largest image XObject on the page.
  /// Vector-only or inaccessible objects fall back to a 300 dpi raster.
  static func sourceDimension(_ page: CGPDFPage?) -> Int {
    guard let page else { return 3200 }
    var maxPixels = 0
    if let dictionary = page.dictionary {
      var resources: CGPDFDictionaryRef?
      if CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources), let resources {
        maxPixels = largestImage(resources, depth: 0)
      }
    }
    let box = page.getBoxRect(.cropBox)
    let fallback = Int((max(box.width, box.height) * 300 / 72).rounded())
    return min(6000, max(256, maxPixels > 0 ? maxPixels : fallback))
  }
  private static func largestImage(_ resources: CGPDFDictionaryRef, depth: Int) -> Int {
    guard depth < 5 else { return 0 }
    var objects: CGPDFDictionaryRef?
    guard CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects else {
      return 0
    }
    let state = ImageScanState(depth)
    CGPDFDictionaryApplyFunction(
      objects,
      { _, object, info in
        guard let info else { return }
        let state = Unmanaged<ImageScanState>.fromOpaque(info).takeUnretainedValue()
        var stream: CGPDFStreamRef?
        guard CGPDFObjectGetValue(object, .stream, &stream), let stream,
          let d = CGPDFStreamGetDictionary(stream)
        else { return }
        var subtype: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(d, "Subtype", &subtype), let subtype else { return }
        if String(cString: subtype) == "Image" {
          var w: CGPDFInteger = 0
          var h: CGPDFInteger = 0
          if CGPDFDictionaryGetInteger(d, "Width", &w) && CGPDFDictionaryGetInteger(d, "Height", &h)
          {
            state.maxPixels = max(state.maxPixels, w, h)
          }
        } else if String(cString: subtype) == "Form" {
          var nested: CGPDFDictionaryRef?
          if CGPDFDictionaryGetDictionary(d, "Resources", &nested), let nested {
            state.maxPixels = max(
              state.maxPixels, Restorer.largestImage(nested, depth: state.depth + 1))
          }
        }
      }, Unmanaged.passUnretained(state).toOpaque())
    return state.maxPixels
  }
}
