import AppKit

@main struct ExportCancellation {
  static func main() async throws {
    let url = URL(fileURLWithPath: CommandLine.arguments[1])
    let output = url.deletingLastPathComponent().appendingPathComponent("cancelled.pdf")
    let worker = Task.detached {
      try Restorer.exportPDF(
        input: url, output: output, settings: Array(repeating: .original, count: 7),
        maxDimension: 360, ocr: false
      ) { page in
        precondition(page == 1)
        withUnsafeCurrentTask { $0?.cancel() }
      }
    }
    do {
      _ = try await worker.value
      preconditionFailure("Export completed after cancellation")
    } catch is CancellationError { print("Export stopped after first page.") }
  }
}
