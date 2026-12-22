import AppKit
import SwiftUI

/// A genuine AppKit pull-down control. Unlike a SwiftUI Menu's intrinsic
/// button label, it accepts the inspector's entire proposed width.
struct NativePresetDropdown: NSViewRepresentable {
  @ObservedObject var model: Studio

  func makeCoordinator() -> Coordinator { Coordinator(model: model) }

  func makeNSView(context: Context) -> NSPopUpButton {
    let button = NSPopUpButton(frame: .zero, pullsDown: true)
    button.font = NSFont.systemFont(ofSize: 12)
    button.controlSize = .regular
    button.cell?.lineBreakMode = .byTruncatingTail
    button.setContentHuggingPriority(.defaultLow, for: .horizontal)
    button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    button.setAccessibilityLabel("Restoration preset")
    return button
  }

  func updateNSView(_ button: NSPopUpButton, context: Context) {
    context.coordinator.model = model
    button.isEnabled = context.environment.isEnabled && !model.pages.isEmpty
    context.coordinator.update(button)
  }

  func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context)
    -> CGSize?
  {
    CGSize(width: proposal.width ?? max(100, nsView.intrinsicContentSize.width), height: 24)
  }

  @MainActor final class Coordinator: NSObject {
    var model: Studio
    private struct State: Equatable {
      let title: String
      let recommendation: PageKind
      let recommendedActive: Bool
      let matchingBuiltIn: PageKind?
      let matchingSaved: UUID?
      let presets: [NamedPreset]
    }
    private var previous: State?
    init(model: Studio) { self.model = model }

    private final class Action: NSObject {
      let perform: () -> Void
      init(_ perform: @escaping () -> Void) { self.perform = perform }
    }

    @objc private func invoke(_ item: NSMenuItem) {
      (item.representedObject as? Action)?.perform()
    }

    func update(_ button: NSPopUpButton) {
      let state = State(
        title: model.presetTitle, recommendation: model.recommended.kind,
        recommendedActive: model.matchesRecommendation,
        matchingBuiltIn: !model.matchesRecommendation && model.matchingSavedPreset == nil
          && model.matchesBuiltInPreset ? model.adjustment.kind : nil,
        matchingSaved: !model.matchesRecommendation ? model.matchingSavedPreset?.id : nil,
        presets: model.presets)
      guard state != previous else { return }
      previous = state
      let menu = NSMenu()
      menu.autoenablesItems = false
      // AppKit uses the first item for the pull-down's closed title;
      // it's hidden automatically when the menu opens.
      menu.addItem(withTitle: state.title, action: nil, keyEquivalent: "")

      func append(
        _ title: String, to targetMenu: NSMenu? = nil, selected: Bool = false,
        action: @escaping () -> Void
      ) {
        let item = NSMenuItem(title: title, action: #selector(invoke(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = Action(action)
        item.state = selected ? .on : .off
        (targetMenu ?? menu).addItem(item)
      }
      append("Recommended · " + state.recommendation.rawValue, selected: state.recommendedActive) {
        [weak model] in
        model?.applyRecommendedPreset()
      }
      menu.addItem(.separator())
      menu.addItem(.sectionHeader(title: "Built-in"))
      for kind in PageKind.allCases {
        append(kind.rawValue, selected: state.matchingBuiltIn == kind) { [weak model] in
          model?.applyBuiltInPreset(kind)
        }
      }
      if !state.presets.isEmpty {
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Saved"))
        for preset in state.presets {
          append(preset.name, selected: state.matchingSaved == preset.id) { [weak model] in
            model?.usePreset(preset)
          }
        }
      }
      menu.addItem(.separator())
      append("Save Current Preset…") { [weak model] in model?.savePreset() }
      if !state.presets.isEmpty {
        let submenu = NSMenu(title: "Delete Preset")
        submenu.autoenablesItems = false
        for preset in state.presets {
          append(preset.name, to: submenu) { [weak model] in model?.deletePreset(preset.id) }
        }
        let item = NSMenuItem(title: "Delete Preset", action: nil, keyEquivalent: "")
        item.submenu = submenu
        menu.addItem(item)
      }
      button.menu = menu
      button.setAccessibilityValue(state.title)
    }
  }
}
