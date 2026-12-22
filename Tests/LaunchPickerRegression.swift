import Foundation

@main struct LaunchPickerRegression {
  static func main() {
    precondition(LaunchPickerOutcome.resolve(hasDocument: false, accepted: false) == .close)
    precondition(LaunchPickerOutcome.resolve(hasDocument: true, accepted: true) == .reveal)
    precondition(LaunchPickerOutcome.resolve(hasDocument: false, accepted: true) == .retry)
    precondition(LaunchPickerOutcome.resolve(hasDocument: true, accepted: false) == .reveal)
    print("Launch picker: cancel, selection, retry and external document open outcomes verified.")
  }
}
