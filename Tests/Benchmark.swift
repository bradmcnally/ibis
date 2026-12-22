import AppKit

@main struct Benchmark {
  @MainActor static func main() async throws {
    let file = URL(fileURLWithPath: CommandLine.arguments[1])
    let studio = Studio()
    let start = Date()
    studio.load(file)
    try await PreviewCacheRegression.waitUntil("editable page") { !studio.pages.isEmpty }
    let first = Date().timeIntervalSince(start)
    studio.set(\.paper, 0.33)
    studio.cancelAnalysis()
    precondition(!studio.canExport && studio.incomplete)
    studio.resumeAnalysis()
    try await PreviewCacheRegression.waitUntil("book", seconds: 300) { !studio.loading }
    precondition(
      studio.pages.count == studio.totalPages && studio.pages[0].current.paper == 0.33
        && studio.isDirty)
    print(
      "Pages", studio.totalPages, "first editable (s)", first,
      "analysis including cancel/resume (s)", Date().timeIntervalSince(start))
    let cache = studio.thumbnails!
    for i in studio.pages.indices {
      let image = await cache.image(i)
      precondition(image != nil)
    }
    let retained = await cache.count
    precondition(retained <= 48)
    print(
      "Thumbnail sweep retained", retained, "total elapsed (s)", Date().timeIntervalSince(start))
    var usage = rusage()
    precondition(getrusage(RUSAGE_SELF, &usage) == 0)
    print("Peak RSS (MiB)", Double(usage.ru_maxrss) / 1_048_576)
    studio.endSession()
  }
}
