import CryptoKit
import Foundation

struct ProjectPage: Codable, Equatable {
  var recommended: Adjustments
  var current: Adjustments
  var reviewed: Bool
}
struct IbisProject: Codable {
  var version = 2
  var totalPages: Int?
  var sourcePath: String
  var sourceDigest: String
  var pages: [ProjectPage]
  var selected: Int
  var layout: String
  var previewMode: String
  var exportSize: Int
  var searchable: Bool
  var compression: ExportCompression
  static func digest(_ url: URL) throws -> String {
    let f = try FileHandle(forReadingFrom: url)
    defer { try? f.close() }
    var sha = SHA256()
    while let data = try f.read(upToCount: 1024 * 1024), !data.isEmpty {
      try Task.checkCancellation()
      sha.update(data: data)
    }
    return sha.finalize().map { String(format: "%02x", $0) }.joined()
  }
  func write(to url: URL) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(self).write(to: url, options: .atomic)
  }
  static func read(_ url: URL) throws -> IbisProject {
    var project = try JSONDecoder().decode(IbisProject.self, from: Data(contentsOf: url))
    switch project.version {
    case 1:
      project.totalPages = project.pages.count
      project.version = 2
    case 2: break
    default: throw ProjectError.invalid
    }
    guard !project.pages.isEmpty, let total = project.totalPages, total >= project.pages.count,
      project.pages.indices.contains(project.selected), PageLayout(rawValue: project.layout) != nil,
      ["Original", "Compare", "Restored", "Mask"].contains(project.previewMode),
      [0, 2400, 3200, 4800].contains(project.exportSize), project.sourcePath.hasPrefix("/"),
      project.sourceDigest.count == 64, project.sourceDigest.allSatisfy({ $0.isHexDigit }),
      project.pages.allSatisfy({ $0.current.valid && $0.recommended.valid })
    else { throw ProjectError.invalid }
    return project
  }
  func matches(_ url: URL) -> Bool { (try? Self.digest(url)) == sourceDigest }
}
enum ProjectError: LocalizedError {
  case invalid, sourceMismatch, pending
  var errorDescription: String? {
    switch self {
    case .pending:
      return "The source PDF is still being checked. Please save again when verification finishes."
    case .invalid: return "This Ibis project is invalid or uses an unsupported version."
    case .sourceMismatch: return "The selected PDF is not the original PDF used for this project."
    }
  }
}
struct NamedPreset: Codable, Identifiable, Equatable {
  let id: UUID
  var name: String
  var adjustments: Adjustments
  init(name: String, adjustments: Adjustments) {
    self.id = UUID()
    self.name = name
    var a = adjustments
    a.regions = []
    a.geometry = ScanGeometry()
    self.adjustments = a
  }
}

extension Adjustments {
  var valid: Bool {
    let g = geometry
    return [
      balance, paper, texture, illumination, contrast, ink, protect, protectDrawings, descreen,
      specks, bindingShadow, bleedThrough, photoSharpness,
    ].allSatisfy { (0...1).contains($0) }
      && [photoContrast, photoSaturation, saturation].allSatisfy { abs($0) <= 0.5 }
      && abs(photoWarmth) <= 1 && abs(photoExposure) <= 1
      && abs(g.angle) <= 5 && abs(g.bendLeft) <= 0.04 && abs(g.bendRight) <= 0.04
      && [g.left, g.top, g.bottom, g.right].allSatisfy { (0...0.30).contains($0) }
      && Set(regions.map(\.id)).count == regions.count
      && regions.allSatisfy { r in
        let b = r.rect
        return b.size.width > 0 && b.size.height > 0 && b.minX >= 0 && b.minY >= 0
          && b.maxX <= 1.0000001 && b.maxY <= 1.0000001
      }
  }
}
