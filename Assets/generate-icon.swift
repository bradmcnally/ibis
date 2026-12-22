// Regenerate the macOS icon from a rendered Icon Composer PNG or SVG:
// swift Assets/generate-icon.swift input.png output.icns --preserve-shape
import AppKit
import SwiftUI

guard (3...4).contains(CommandLine.arguments.count),
      CommandLine.arguments.count == 3 || CommandLine.arguments[3] == "--preserve-shape",
      let artwork = NSImage(contentsOfFile: CommandLine.arguments[1]) else {
    fatalError("Usage: generate-icon.swift input.svg-or-png output.icns [--preserve-shape]")
}
let preserveShape = CommandLine.arguments.count == 4

func render(size: Int) throws -> Data {
    guard let space = CGColorSpace(name:CGColorSpace.displayP3),
          let context = CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:size*4,
                                  space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw CocoaError(.fileWriteUnknown)
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext:context,flipped:false)
    let side = CGFloat(size)
    let padding = side * 100 / 1024
    let tile = CGRect(x: padding, y: padding, width: side - 2 * padding, height: side - 2 * padding)
    context.clear(CGRect(x: 0, y: 0, width: side, height: side))
    context.saveGState()
    // Icon Composer exports already have transparent rounded corners and
    // edge lighting. Preserve those pixels; only mask unshaped source artwork.
    if !preserveShape {
        let shape = RoundedRectangle(cornerRadius: tile.width * 0.20, style: .continuous)
        context.addPath(shape.path(in: tile).cgPath)
        context.clip()
    }
    context.interpolationQuality = .high
    artwork.draw(in: tile, from: .zero, operation: .sourceOver, fraction: 1)
    context.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    guard let image=context.makeImage(),
          let png=NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    return png
}

func bigEndian(_ number: Int) -> Data {
    var value = UInt32(number).bigEndian
    return withUnsafeBytes(of: &value) { Data($0) }
}

let formats: [(String, Int)] = [
    ("icp4", 16), ("icp5", 32), ("icp6", 64), ("ic07", 128),
    ("ic08", 256), ("ic09", 512), ("ic10", 1024), ("ic11", 32),
    ("ic12", 64), ("ic13", 256), ("ic14", 512)
]
var cache: [Int: Data] = [:]
var chunks = Data()
for (type, size) in formats {
    let png: Data
    if let existing = cache[size] { png = existing }
    else { png = try render(size: size); cache[size] = png }
    chunks.append(Data(type.utf8))
    chunks.append(bigEndian(png.count + 8))
    chunks.append(png)
}
var icon = Data("icns".utf8)
icon.append(bigEndian(chunks.count + 8))
icon.append(chunks)
try icon.write(to: URL(fileURLWithPath: CommandLine.arguments[2]), options: .atomic)
