import AppKit
import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Vision

extension Restorer {
  @discardableResult static func exportPDF(
    input: URL, output: URL, settings: [Adjustments], maxDimension: Int, ocr: Bool,
    quality: ExportCompression = .high, progress: (Int) -> Void
  ) throws -> [Int] {
    var failures = [Int]()
    let originalDocument = ocr ? PDFDocument(url: input) : nil
    guard let metadata = CGPDFDocument(input as CFURL),
      let pdf = CGContext(output as CFURL, mediaBox: nil, nil)
    else { throw RestoreError.export }
    guard settings.count == metadata.numberOfPages else { throw RestoreError.export }
    for index in 0..<metadata.numberOfPages {
      try Task.checkCancellation()
      try autoreleasepool {
        let resolution =
          maxDimension == 0 ? sourceDimension(metadata.page(at: index + 1)) : maxDimension
        let source = try render(metadata, index: index, maxDimension: resolution)
        try Task.checkCancellation()
        let processed = try restore(source.image, settings[index])
        try Task.checkCancellation()
        let geometry = settings[index].geometry
        let originalW = source.image.width
        let originalH = source.image.height
        let outputSize = geometry.croppedPageSize(source.size, width: originalW, height: originalH)
        var box = CGRect(origin: .zero, size: outputSize)
        let data = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
        pdf.beginPDFPage([kCGPDFContextMediaBox as String: data] as CFDictionary)
        // JPEG encodes photographic material efficiently; high quality preserves fine strokes.
        let rep = NSBitmapImageRep(cgImage: processed)
        let JPEG = quality.factor.flatMap {
          rep.representation(using: .jpeg, properties: [.compressionFactor: $0])
        }
        if let JPEG, let provider = CGDataProvider(data: JPEG as CFData),
          let image = CGImage(
            jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true,
            intent: .defaultIntent)
        {
          pdf.draw(image, in: box)
        } else {
          pdf.draw(processed, in: box)
        }
        if ocr {
          var lines = [(String, CGRect)]()
          var isOriginalText = false
          if let originalPage = originalDocument?.page(at: index),
            let sel = originalPage.selection(for: originalPage.bounds(for: .cropBox))
          {
            let crop = originalPage.bounds(for: .cropBox)
            for line in sel.selectionsByLine() {
              if let text = line.string, !text.isEmpty {
                let r = line.bounds(for: originalPage)
                lines.append(
                  (
                    text,
                    CGRect(
                      x: (r.minX - crop.minX) / crop.width, y: (r.minY - crop.minY) / crop.height,
                      width: r.width / crop.width, height: r.height / crop.height)
                  ))
              }
            }
          }
          isOriginalText = !lines.isEmpty
          if lines.isEmpty {
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = true
            do {
              try VNImageRequestHandler(cgImage: processed).perform([req])
              for result in req.results ?? [] {
                if let candidate = result.topCandidates(1).first {
                  lines.append((candidate.string, result.boundingBox))
                }
              }
            } catch {
              failures.append(index + 1)
              NSLog(
                "Text recognition unavailable on page %d: %@", index + 1, error.localizedDescription
              )
            }
          }
          pdf.saveGState()
          pdf.clip(to: box)
          pdf.setTextDrawingMode(.invisible)
          let textSize = isOriginalText ? source.size : outputSize
          if isOriginalText {
            pdf.concatenate(
              geometry.pageTransform(size: source.size, width: originalW, height: originalH))
          }
          for (text, rect) in lines {
            if isOriginalText {
              let shift = geometry.dewarpShift(x: rect.midX) * textSize.height
              let originalRect = CGRect(
                x: rect.minX * textSize.width, y: rect.minY * textSize.height - shift,
                width: rect.width * textSize.width, height: rect.height * textSize.height)
              if !originalRect.applying(
                geometry.pageTransform(size: source.size, width: originalW, height: originalH)
              ).intersects(box) {
                continue
              }
            }
            let font = CTFontCreateWithName(
              "Helvetica" as CFString, max(2, rect.height * textSize.height * 0.85), nil)
            let attrib = NSAttributedString(
              string: text,
              attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            let line = CTLineCreateWithAttributedString(attrib)
            let width = CTLineGetTypographicBounds(line, nil, nil, nil)
            guard width > 0 else { continue }
            pdf.saveGState()
            pdf.translateBy(
              x: rect.minX * textSize.width,
              y: rect.minY * textSize.height
                - (isOriginalText ? geometry.dewarpShift(x: rect.midX) * textSize.height : 0))
            pdf.scaleBy(x: rect.width * textSize.width / width, y: 1)
            pdf.textPosition = .zero
            CTLineDraw(line, pdf)
            pdf.restoreGState()
          }
          pdf.restoreGState()
        }
        pdf.endPDFPage()
      }
      progress(index + 1)
    }
    pdf.closePDF()
    try Task.checkCancellation()
    guard let check = CGPDFDocument(output as CFURL), check.numberOfPages == settings.count,
      (1...check.numberOfPages).allSatisfy({ check.page(at: $0) != nil })
    else { throw RestoreError.export }
    return failures
  }
}

extension Studio {
  func export() {
    guard let url, canExport else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.pdf]
    panel.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + "-restored.pdf"
    guard panel.runModal() == .OK, let destination = panel.url else { return }
    guard destination.standardizedFileURL != url.standardizedFileURL else {
      error = "Choose a different filename to preserve the original."
      return
    }
    let settings = pages.map { $0.current }
    let resolution = exportSize
    let ocr = searchable
    let quality = compression
    exporting = true
    progress = 0
    exportMessage = nil
    estimate = ""
    let worker = Task.detached(priority: .userInitiated) {
      let start = Date()
      let temp = destination.deletingLastPathComponent().appendingPathComponent(
        ".restoration-\(UUID().uuidString).pdf")
      defer { try? FileManager.default.removeItem(at: temp) }
      let failures = try Restorer.exportPDF(
        input: url, output: temp, settings: settings, maxDimension: resolution, ocr: ocr,
        quality: quality
      ) { n in
        let bytes =
          (try? FileManager.default.attributesOfItem(atPath: temp.path)[.size] as? Int) ?? 0
        let size = ByteCountFormatter.string(
          fromByteCount: Int64(bytes) * Int64(settings.count) / Int64(n), countStyle: .file)
        let seconds = Int(
          ceil(Date().timeIntervalSince(start) * Double(settings.count - n) / Double(n)))
        DispatchQueue.main.async {
          self.progress = n
          self.estimate = "≈ \(seconds)s left" + (bytes > 0 ? " · ≈ \(size) total" : "")
        }
      }
      try Task.checkCancellation()
      if FileManager.default.fileExists(atPath: destination.path) {
        _ = try FileManager.default.replaceItemAt(destination, withItemAt: temp)
      } else {
        try FileManager.default.moveItem(at: temp, to: destination)
      }
      return failures
    }
    exportTask = Task {
      defer {
        exporting = false
        exportTask = nil
      }
      do {
        let failed = try await withTaskCancellationHandler(
          operation: { try await worker.value }, onCancel: { worker.cancel() })
        if !failed.isEmpty {
          error =
            "PDF exported. Text recognition failed on pages "
            + failed.map(String.init).joined(separator: ", ")
        }
        exporting = false
        exportMessage = destination.lastPathComponent
        NSWorkspace.shared.activateFileViewerSelecting([destination])
      } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
  }
}
