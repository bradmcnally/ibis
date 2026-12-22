import AppKit

@main struct ReferenceRegression {
  static func main() throws {
    for name in ["text", "mixed"] {
      func read(_ kind: String) -> CGImage {
        let data = try! Data(
          contentsOf: URL(fileURLWithPath: "Tests/References/\(name)-\(kind).png"))
        return NSBitmapImageRep(data: data)!.cgImage!
      }
      func pixels(_ image: CGImage) -> [UInt8] {
        precondition(image.width == 320 && image.height == 420)
        let context = CGContext(
          data: nil, width: 320, height: 420, bitsPerComponent: 8, bytesPerRow: 1280,
          space: Restorer.colorSpace, bitmapInfo: Restorer.bitmap)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: 320, height: 420))
        return Array(
          UnsafeBufferPointer(
            start: context.data!.assumingMemoryBound(to: UInt8.self), count: 420 * 1280))
      }
      let actual = pixels(try Restorer.restore(read("scan"), .standard))
      let expected = pixels(read("expected"))
      var delta = 0
      for i in actual.indices where i % 4 != 3 { delta += abs(Int(actual[i]) - Int(expected[i])) }
      let mean = Double(delta) / (320 * 420 * 3)
      print(name, "mean channel error", mean)
      precondition(mean < 1)
    }
  }
}
