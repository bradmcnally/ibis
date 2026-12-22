import AppKit
import SwiftUI

/// The native AppKit linear slider, with no discrete step tick marks.
struct NativeAdjustmentSlider: NSViewRepresentable {
  @Binding var value: Double
  let range: ClosedRange<Double>
  let label: String
  var onBegin: () -> Void = {}
  var onEnd: () -> Void = {}

  final class TrackingSlider: NSSlider {
    var begin: () -> Void = {}
    var end: () -> Void = {}
    override func mouseDown(with event: NSEvent) {
      let finish = end
      begin()
      defer { finish() }
      super.mouseDown(with: event)
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(value: $value) }

  func makeNSView(context: Context) -> NSSlider {
    let slider = TrackingSlider(
      value: value, minValue: range.lowerBound, maxValue: range.upperBound,
      target: context.coordinator, action: #selector(Coordinator.changed(_:)))
    slider.begin = onBegin
    slider.end = onEnd
    slider.sliderType = .linear
    slider.numberOfTickMarks = 0
    slider.allowsTickMarkValuesOnly = false
    slider.isContinuous = true
    slider.controlSize = .small
    slider.setAccessibilityLabel(label)
    slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
    slider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return slider
  }

  func updateNSView(_ slider: NSSlider, context: Context) {
    context.coordinator.value = $value
    if let slider = slider as? TrackingSlider {
      slider.begin = onBegin
      slider.end = onEnd
    }
    slider.minValue = range.lowerBound
    slider.maxValue = range.upperBound
    if abs(slider.doubleValue - value) > 0.00001 {
      slider.doubleValue = value
    }
  }

  func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSlider, context: Context) -> CGSize? {
    CGSize(width: proposal.width ?? 120, height: proposal.height ?? 19)
  }

  final class Coordinator: NSObject {
    var value: Binding<Double>
    init(value: Binding<Double>) { self.value = value }
    @objc func changed(_ slider: NSSlider) {
      value.wrappedValue = slider.doubleValue
    }
  }
}
