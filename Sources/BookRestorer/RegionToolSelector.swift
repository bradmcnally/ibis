import AppKit
import SwiftUI

/// SwiftUI's macOS segmented Picker discards the image of a Label when
/// it also has a title. Configure the native AppKit control explicitly.
struct RegionToolSelector: NSViewRepresentable {
  @Binding var selection: RegionTreatment
  private let treatments = RegionTreatment.allCases

  func makeNSView(context: Context) -> NSSegmentedControl {
    let control = NSSegmentedControl()
    control.segmentCount = treatments.count
    control.trackingMode = .selectOne
    control.segmentStyle = .rounded
    control.segmentDistribution = .fillEqually
    for (index, treatment) in treatments.enumerated() {
      control.setLabel(treatment.rawValue, forSegment: index)
      control.setImage(
        NSImage(systemSymbolName: treatment.symbolName, accessibilityDescription: nil),
        forSegment: index)
      control.setImageScaling(.scaleProportionallyDown, forSegment: index)
      control.setToolTip(treatment.rawValue, forSegment: index)
    }
    control.setAccessibilityLabel("Region Tool")
    control.target = context.coordinator
    control.action = #selector(Coordinator.changed(_:))
    return control
  }

  func updateNSView(_ control: NSSegmentedControl, context: Context) {
    context.coordinator.selection = $selection
    if let index = treatments.firstIndex(of: selection), control.selectedSegment != index {
      control.selectedSegment = index
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

  final class Coordinator: NSObject {
    var selection: Binding<RegionTreatment>
    init(selection: Binding<RegionTreatment>) { self.selection = selection }
    @objc func changed(_ sender: NSSegmentedControl) {
      let cases = RegionTreatment.allCases
      guard cases.indices.contains(sender.selectedSegment) else { return }
      selection.wrappedValue = cases[sender.selectedSegment]
    }
  }
}
