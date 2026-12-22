import AppKit

@main struct LifecycleRegression {
  @MainActor static func main() async throws {
    let url = URL(fileURLWithPath: CommandLine.arguments[1])
    let dir = url.deletingLastPathComponent()
    let file = dir.appendingPathComponent("saved.ibis")
    let recovery = dir.appendingPathComponent("recovery.ibis")
    let m = Studio()
    m.load(url)
    try await PreviewCacheRegression.waitUntil("analysis") { !m.loading && m.sourceDigest != nil }
    m.recoveryURL = recovery
    m.set(\.contrast, 0.32)
    try await PreviewCacheRegression.waitUntil("recovery") {
      FileManager.default.fileExists(atPath: recovery.path)
    }
    let draft = try IbisProject.read(recovery)
    precondition(draft.pages == m.records && m.isDirty && m.projectURL == nil)
    let restored = Studio()
    restored.openFile(recovery, recovery: true)
    try await PreviewCacheRegression.waitUntil("recover") { !restored.verifying }
    precondition(restored.isDirty && restored.records == m.records && restored.projectURL == nil)
    try restored.writeProject(to: file)
    precondition(!FileManager.default.fileExists(atPath: recovery.path))
    let before = try Data(contentsOf: file)
    restored.set(\.paper, 0.28)
    let corrupt = dir.appendingPathComponent("bad.pdf")
    try Data("invalid".utf8).write(to: corrupt)
    restored.load(corrupt)
    precondition(restored.url == url && restored.isDirty && restored.adjustment.paper == 0.28)
    precondition(!restored.prepareClose { .cancel })
    precondition(restored.prepareClose { .discard })
    restored.endSession()
    restored.flushProjectSave()
    try await Task.sleep(for: .milliseconds(900))
    let after = try Data(contentsOf: file)
    precondition(before == after)
    m.endSession()
    let test = dir.appendingPathComponent("check.ibis")
    var old = draft
    old.version = 1
    old.totalPages = nil
    try old.write(to: test)
    let migrated = try IbisProject.read(test)
    precondition(migrated.version == 2 && migrated.totalPages == 7)
    for n in 0..<5 {
      var bad = draft
      switch n {
      case 0: bad.pages[0].current.geometry.left = 1
      case 1: bad.pages[0].recommended.paper = 2
      case 2: bad.exportSize = 65536
      case 3: bad.version = 99
      default:
        bad.pages[0].current.regions = [
          ProtectionRegion(rect: CGRect(x: 0.7, y: 0.2, width: 0.6, height: 0.6), protected: true)
        ]
      }
      try bad.write(to: test)
      precondition((try? IbisProject.read(test)) == nil)
    }
    var partial = draft
    partial.pages = Array(partial.pages.prefix(1))
    try partial.write(to: test)
    let resumed = Studio()
    resumed.openFile(test)
    try await PreviewCacheRegression.waitUntil("resumed project") {
      !resumed.verifying && !resumed.loading
    }
    precondition(resumed.pages.count == 7 && resumed.pages[0].current.contrast == 0.32)
    resumed.endSession()
    print(
      "Recovery, save, cancel, discard, invalid replacement, migration, validation and resume passed."
    )
  }
}
