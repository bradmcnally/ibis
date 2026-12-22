import AppKit

@main struct WindowRegression {
  @MainActor static func main() async throws {
    _ = NSApplication.shared
    let window = NSWindow(
      contentRect: CGRect(x: 0, y: 0, width: 320, height: 240), styleMask: [.titled, .closable],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let studio = Studio()
    let lifecycle = WindowLifecycle(studio)
    lifecycle.attach(window)
    studio.exporting = true
    window.performClose(nil)
    precondition(!studio.closed && WindowLifecycle.terminate() == .terminateCancel)
    studio.exporting = false
    window.performClose(nil)
    precondition(studio.closed)
    let other = Studio()
    let second = WindowLifecycle(other)
    second.attach(window)
    precondition(WindowLifecycle.terminate() == .terminateNow && other.closed)
    print("AppKit close and termination routes verified.")
  }
}
